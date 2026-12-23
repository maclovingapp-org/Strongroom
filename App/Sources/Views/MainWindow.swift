import SwiftUI
import StrongroomVault

/// The main window: the vault list on the left, the selected vault (door plate or browser) on the right.
struct MainWindow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 0) {
            Sidebar()
                .frame(width: Metrics.sidebarWidth)
            Rectangle().fill(Palette.rule).frame(width: Metrics.hairline)
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .groundBackground()
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: Metrics.minWindow.width, minHeight: Metrics.minWindow.height)
        .environment(\.textScale, model.settings.textSize.scale)
        .sheet(item: $model.sheet) { sheet in
            SheetHost(sheet: sheet).environment(model)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshAvailability()
        }
    }

    @ViewBuilder private var detail: some View {
        if model.library.records.isEmpty {
            EmptyLibraryView()
        } else if let session = model.selectedSession {
            BrowserView(session: session)
                .id(session.id)
        } else if let record = model.selectedRecord {
            LockedPlateView(record: record)
        } else {
            EmptyLibraryView()
        }
    }
}

/// Routes the model's sheet to its view.
private struct SheetHost: View {
    let sheet: AppModel.Sheet
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            switch sheet {
            case .newVault: NewVaultSheet()
            case .changePassword(let id): ChangePasswordSheet(vaultID: id)
            case .resetWithRecoveryKey(let id): ResetPasswordSheet(vaultID: id)
            case .showRecoveryKey(let id): ShowRecoveryKeySheet(vaultID: id)
            case .moveTo(let id, let paths): MoveToSheet(vaultID: id, paths: paths)
            case .removeVault(let id): RemoveVaultSheet(vaultID: id)
            }
        }
        .environment(\.textScale, model.settings.textSize.scale)
    }
}

/// No vaults yet: what a vault is and the two ways to start.
struct EmptyLibraryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            DoorGraphic(locked: true, size: 96, ring: Palette.brass)
                .padding(.bottom, Space.s)
            Text("A locked room for files, wherever you keep it.")
                .textStyle(.title).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("A vault is an ordinary folder of encrypted files. Keep it on this Mac, an external disk or a cloud folder. Only your password opens it, here or in any app that reads Cryptomator vaults.")
                .textStyle(.body).foregroundStyle(Palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Space.s) {
                Button("New Vault…") { model.sheet = .newVault }.buttonStyle(SRButtonStyle(kind: .primary))
                Button("Open Existing Vault…") { model.chooseFolderToOpen() }.buttonStyle(SRButtonStyle(kind: .secondary))
            }
            .padding(.top, Space.s)
            if let error = model.library.loadError { Notice(tone: .warning, text: error) }
        }
        .frame(maxWidth: 440, alignment: .leading)
        .padding(Space.xxxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The vault list.
struct Sidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Room for the window buttons.
            Color.clear.frame(height: Metrics.stripHeight)
            Text("Vaults")
                .textStyle(.heading)
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, Space.l)
                .padding(.bottom, Space.s)
                .accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(model.library.records) { record in
                        SidebarRow(record: record)
                    }
                }
                .padding(.horizontal, Space.s)
            }
            .scrollIndicators(.automatic)
            Spacer(minLength: 0)
            Hairline()
            VStack(alignment: .leading, spacing: Space.s) {
                Button { model.sheet = .newVault } label: {
                    HStack(spacing: Space.s) { GlyphView(glyph: .plus, size: 12, color: Palette.onBrass); Text("New Vault…") }
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SRButtonStyle(kind: .primary))
                Button { model.chooseFolderToOpen() } label: {
                    Text("Open Existing Vault…").frame(maxWidth: .infinity)
                }
                .buttonStyle(SRButtonStyle(kind: .secondary))
            }
            .padding(Space.l)
        }
        .background(Palette.panel)
    }
}

private struct SidebarRow: View {
    let record: VaultRecord
    @Environment(AppModel.self) private var model
    @State private var hovering = false

    private var isOpen: Bool { model.session(record.id) != nil }
    private var selected: Bool { model.selectedID == record.id }

    var body: some View {
        Button { model.selectedID = record.id } label: {
            HStack(alignment: .top, spacing: Space.s) {
                GlyphView(glyph: isOpen ? .lockOpen : .lock, size: 16, color: isOpen ? Palette.brassText : Palette.ink2)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.name).textStyle(.bodyStrong).foregroundStyle(Palette.ink).lineLimit(1)
                    Text(subtitle).textStyle(.caption).foregroundStyle(Palette.ink3).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, Space.s)
            .padding(.leading, Space.s + Metrics.selectionBar)
            .padding(.trailing, Space.s)
            .background(
                RoundedRectangle(cornerRadius: Radius.control)
                    .fill(selected ? Palette.selection : (hovering ? Palette.raised : .clear))
            )
            .overlay(alignment: .leading) {
                if selected { Rectangle().fill(Palette.brass).frame(width: Metrics.selectionBar).padding(.vertical, Space.s) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("\(record.name), \(isOpen ? "unlocked" : "locked")")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            if isOpen {
                Button("Lock") { Task { await model.lock(record.id) } }
            } else {
                Button("Unlock…") { model.selectedID = record.id }
            }
            Button("Show in Finder") { showInFinder() }
            Divider()
            Button("Remove from List…") { model.sheet = .removeVault(record.id) }
        }
    }

    private var subtitle: String {
        switch model.availability(of: record.id) {
        case .available(let url): (isOpen ? "Unlocked · " : "") + "in " + VaultLibrary.placeName(url)
        case .missing: "Not connected"
        case .needsAccess: "Needs permission"
        case .notAVault: "Vault not found"
        }
    }

    private func showInFinder() {
        if case .available(let url) = model.availability(of: record.id) {
            let a = url.startAccessingSecurityScopedResource()
            NSWorkspace.shared.activateFileViewerSelecting([url])
            if a { url.stopAccessingSecurityScopedResource() }
        }
    }
}
