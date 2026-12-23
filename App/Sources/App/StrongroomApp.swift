import AppKit
import MaclovingKit
import MaclovingOnboarding
import SwiftUI

@main
struct StrongroomApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel.shared
    @StateObject private var macloving = Macloving(appSlug: "strongroom")

    init() {
        Typeface.register()
        #if DEBUG
        // Scripted fixture and snapshot runs must never put Sparkle's first-run question on screen.
        if DebugTools.isAutomated {
            UserDefaults.standard.set(false, forKey: "SUEnableAutomaticChecks")
            UserDefaults.standard.set(true, forKey: "SUHasLaunchedBefore")
        }
        #endif
    }

    var body: some Scene {
        Window("Strongroom", id: "main") {
            MainWindow()
                .environment(model)
                .environmentObject(macloving)
                .onAppear {
                    if DebugTools.isUnitTesting { for w in NSApp.windows { w.alphaValue = 0 } }
                    #if DEBUG
                    DebugTools.runIfRequested(model: model)
                    #endif
                    if !DebugTools.isAutomated { StrongroomOnboarding.showIfNeeded() }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowBackgroundDragBehavior(.enabled)
        .defaultSize(width: 1040, height: 680)
        .commands { StrongroomCommands(model: model) }
        .commands { MaclovingCommands(macloving: macloving) }
        .commands { MaclovingOnboardingCommand(style: StrongroomOnboarding.style) { StrongroomOnboarding.pages() } }

        Settings {
            SettingsView().environment(model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Quitting locks every vault first: open files are saved back and decrypted copies removed.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated { AppModel.shared.lockAllNow() }
        return .terminateNow
    }
}

/// The menu bar: every command with its shortcut.
struct StrongroomCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Vault…") { model.sheet = .newVault }
                .keyboardShortcut("n", modifiers: [.command, .option])
            Button("Open Existing Vault…") { model.chooseFolderToOpen() }
                .keyboardShortcut("o")
            Divider()
            Button("New Folder") { sendBrowserCommand(.newFolder) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(model.selectedSession == nil)
            Button("Add Files…") { sendBrowserCommand(.addFiles) }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .disabled(model.selectedSession == nil)
        }
        CommandGroup(after: .newItem) {
            Divider()
            Button("Open") { sendBrowserCommand(.open) }
                .keyboardShortcut(.downArrow)
                .disabled(!hasSelection)
            Button("Quick Look") { sendBrowserCommand(.quickLook) }
                .keyboardShortcut("y")
                .disabled(!hasSelection)
            Button("Rename") { sendBrowserCommand(.rename) }
                .keyboardShortcut("r")
                .disabled(model.selectedSession?.selection.count != 1)
            Button("Move To…") { sendBrowserCommand(.moveTo) }
                .keyboardShortcut("m", modifiers: [.command, .shift])
                .disabled(!hasSelection)
            Button("Save Decrypted Copy…") { sendBrowserCommand(.export) }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(!hasSelection)
            Divider()
            Button("Delete…") { sendBrowserCommand(.delete) }
                .keyboardShortcut(.delete)
                .disabled(!hasSelection)
        }
        CommandGroup(after: .textEditing) {
            Button("Find") { sendBrowserCommand(.find) }
                .keyboardShortcut("f")
                .disabled(model.selectedSession == nil)
        }
        CommandGroup(replacing: .toolbar) {
            Button("As List") { model.settings.viewMode = .list }.keyboardShortcut("1")
            Button("As Icons") { model.settings.viewMode = .icons }.keyboardShortcut("2")
            Divider()
            Button("Back") { sendBrowserCommand(.back) }
                .keyboardShortcut("[")
                .disabled(model.selectedSession?.canGoBack != true)
            Button("Forward") { sendBrowserCommand(.forward) }
                .keyboardShortcut("]")
                .disabled(model.selectedSession?.canGoForward != true)
            Button("Enclosing Folder") { sendBrowserCommand(.up) }
                .keyboardShortcut(.upArrow)
                .disabled(model.selectedSession?.folder.isRoot != false)
        }
        CommandMenu("Vault") {
            Button("Lock") { if let id = model.selectedID { Task { await model.lock(id) } } }
                .keyboardShortcut("l")
                .disabled(model.selectedSession == nil)
            Button("Lock All Vaults") { model.lockAll() }
                .keyboardShortcut("l", modifiers: [.command, .option])
                .disabled(!model.hasUnlockedVaults)
            Divider()
            Button("Change Password…") { if let id = model.selectedID { model.sheet = .changePassword(id) } }
                .disabled(model.selectedSession == nil)
            Button("Use Recovery Key…") { if let id = model.selectedID { model.sheet = .resetWithRecoveryKey(id) } }
                .disabled(model.selectedRecord == nil || model.selectedSession != nil)
            Button("Show Recovery Key…") { if let id = model.selectedID { model.sheet = .showRecoveryKey(id) } }
                .disabled(model.selectedSession == nil)
            Button("Check Integrity…") { model.selectedSession?.checkIntegrity() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(model.selectedSession == nil || model.selectedSession?.isBusy == true)
            Divider()
            Button("Show Vault in Finder") {
                if let id = model.selectedID, case .available(let url) = model.availability(of: id) {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            }
            .disabled(model.selectedRecord == nil)
            Button("Remove from List…") { if let id = model.selectedID { model.sheet = .removeVault(id) } }
                .disabled(model.selectedRecord == nil)
        }
    }

    private var hasSelection: Bool { !(model.selectedSession?.selection.isEmpty ?? true) }
}
