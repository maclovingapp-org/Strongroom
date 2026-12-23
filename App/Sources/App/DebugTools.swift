import AppKit
import MaclovingOnboarding
import StrongroomVault
import SwiftUI

/// Debug-only fixture mode: `-StrongroomFixtures YES` uses a separate vault list and sample vaults
/// inside the app's own container, so it never touches real data.
enum FixtureMode {
    static var isOn: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-StrongroomFixtures")
        #else
        false
        #endif
    }
}

enum DebugTools {
    /// True when a debug launch argument drives the app (no onboarding pop-up then).
    static var isAutomated: Bool {
        if isUnitTesting { return true }
        #if DEBUG
        let a = ProcessInfo.processInfo.arguments
        return a.contains("-StrongroomFixtures") || a.contains("-StrongroomSnapshots") || a.contains("-StrongroomOnboardingSnapshots")
        #else
        return false
        #endif
    }

    /// Hosted unit tests run inside the app: no onboarding, no window on screen.
    static var isUnitTesting: Bool { ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil }

    #if DEBUG
    static let fixturePassword = "fixture-password"

    @MainActor
    static func runIfRequested(model: AppModel) {
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-StrongroomOnboardingSnapshots"), i + 1 < args.count {
            // Offscreen only: the app is not brought to the front and no window shows on screen. Strongroom's
            // own button styles do not depend on the app being active. Writes <n>-light.png and <n>-dark.png.
            let dir = URL(fileURLWithPath: args[i + 1])
            for w in NSApp.windows { w.alphaValue = 0; w.setFrameOrigin(NSPoint(x: -30000, y: -30000)) }
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let pages = StrongroomOnboarding.pages()
                for index in pages.indices {
                    for (label, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                        let flow = OnboardingFlow(pages: pages, startAt: index)
                        Snapshots.render(MaclovingOnboardingView(flow: flow, style: StrongroomOnboarding.style),
                                         size: CGSize(width: 600, height: 500), appearance: appearance, titled: true,
                                         settle: 1.6, to: dir.appendingPathComponent("\(index + 1)-\(label).png"))
                    }
                }
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
            return
        }
        guard FixtureMode.isOn else { return }
        let snapshotting = ProcessInfo.processInfo.arguments.contains("-StrongroomSnapshots")
        if snapshotting {
            // Snapshot runs draw offscreen only: keep the real window off the screen.
            for w in NSApp.windows { w.alphaValue = 0; w.setFrameOrigin(NSPoint(x: -30000, y: -30000)) }
        }
        Task {
            if snapshotting {
                // Always start screenshots from fresh sample vaults.
                for r in model.library.records { await model.remove(r.id) }
            }
            if model.library.records.isEmpty { await makeFixtures(model: model) }
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-StrongroomSnapshots"), i + 1 < args.count {
                await Snapshots.write(model: model, to: URL(fileURLWithPath: args[i + 1]))
                // Not from inside this main-actor task: quitting waits for the vaults to lock on the main actor.
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
        }
    }

    /// Three sample vaults: one to browse, one locked, one whose disk is "not connected".
    @MainActor
    static func makeFixtures(model: AppModel) async {
        let root = AppPaths.ensure(AppPaths.support.appendingPathComponent("Sample Vaults", isDirectory: true))
        try? FileManager.default.removeItem(at: root)
        AppPaths.ensure(root)
        do {
            _ = try await model.createVault(name: "Household", in: root, password: fixturePassword)
            if let session = model.sessions.values.first(where: { $0.record.name == "Household" }) {
                try await fillHousehold(session.vault)
                await session.load()
            }
            _ = try await model.createVault(name: "Photo Archive", in: root, password: fixturePassword)
            if let id = model.library.records.first(where: { $0.name == "Photo Archive" })?.id { await model.lock(id) }
            _ = try await model.createVault(name: "Client Work", in: root, password: fixturePassword)
            if let id = model.library.records.first(where: { $0.name == "Client Work" })?.id {
                await model.lock(id)
                try? FileManager.default.removeItem(at: root.appendingPathComponent("Client Work"))
            }
            model.refreshAvailability()
            model.selectedID = model.library.records.first?.id
        } catch {
            NSLog("Strongroom fixtures failed: %@", String(describing: error))
        }
    }

    private static func fillHousehold(_ vault: EncryptedVault) async throws {
        try await Task.detached {
            for f in ["Taxes 2025", "Taxes 2025/Receipts", "Passports and IDs", "Medical", "House", "Letters"] {
                try vault.createFolders(VaultPath("/" + f))
            }
            func text(_ path: String, _ body: String) throws { try vault.write(Data(body.utf8), to: VaultPath(path)) }
            try text("/Wi-Fi and alarm codes.txt", "Sample note created by Strongroom's fixture mode.\n")
            try text("/Letters/Letter to the landlord.txt", "Sample letter.\n")
            try text("/Medical/Vaccination record.txt", "Sample record.\n")
            try vault.write(samplePDF(title: "Tax return 2025", pages: 3), to: VaultPath("/Taxes 2025/Tax return 2025.pdf"))
            try vault.write(samplePDF(title: "Home insurance policy", pages: 2), to: VaultPath("/House/Home insurance policy.pdf"))
            try vault.write(samplePDF(title: "Mortgage statement", pages: 1), to: VaultPath("/House/Mortgage statement.pdf"))
            try vault.write(samplePNG(seed: 1), to: VaultPath("/Passports and IDs/Passport scan.png"))
            try vault.write(samplePNG(seed: 2), to: VaultPath("/Passports and IDs/Driving licence.png"))
            for i in 1...6 { try vault.write(Data(repeating: UInt8(i), count: 40_000 * i), to: VaultPath("/Taxes 2025/Receipts/Receipt \(i).pdf")) }
            try vault.write(samplePDF(title: "Will", pages: 4), to: VaultPath("/Will (signed copy).pdf"))
            try vault.write(Data(repeating: 7, count: 2_400_000), to: VaultPath("/Family budget.numbers"))
        }.value
    }

    nonisolated static func samplePDF(title: String, pages: Int) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let consumer = CGDataConsumer(data: data), let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
        for p in 1...pages {
            ctx.beginPDFPage(nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: "\(title) · sample page \(p)",
                attributes: [.font: NSFont.systemFont(ofSize: 18)]))
            ctx.textPosition = CGPoint(x: 60, y: 760)
            CTLineDraw(line, ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }

    nonisolated static func samplePNG(seed: Int) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 600, pixelsHigh: 400, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(calibratedHue: CGFloat(seed) * 0.17, saturation: 0.2, brightness: 0.92, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 600, height: 400).fill()
        NSColor(white: 0.3, alpha: 1).setFill()
        NSRect(x: 40, y: 220, width: 140, height: 140).fill()
        for i in 0..<5 { NSRect(x: 220, y: 330 - i * 30, width: 300 - i * 30, height: 12).fill() }
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:]) ?? Data()
    }
    #endif
}

#if DEBUG
/// Renders Strongroom's windows offscreen to PNG (Light and Dark) for the design review. No window is
/// shown on screen and the app is not brought to the front.
@MainActor
enum Snapshots {
    static func write(model: AppModel, to directory: URL) async {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let household = model.library.records.first { $0.name == "Household" }?.id
        let archive = model.library.records.first { $0.name == "Photo Archive" }?.id
        let client = model.library.records.first { $0.name == "Client Work" }?.id
        let sizes: [(String, CGSize)] = [("normal", CGSize(width: 1040, height: 680)), ("small", Metrics.minWindow)]

        func main(_ name: String, select id: UUID?, size: CGSize, prepare: () -> Void = {}) async {
            model.selectedID = id
            prepare()
            try? await Task.sleep(for: .milliseconds(400))
            for (label, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                render(MainWindow().environment(model), size: size, appearance: appearance, titled: true,
                       to: directory.appendingPathComponent("\(name)-\(label).png"))
            }
        }

        for (sizeName, size) in sizes {
            model.settings.viewMode = .list
            await main("main-list-\(sizeName)", select: household, size: size) {
                model.session(household ?? UUID())?.selection = [VaultPath("/Taxes 2025")]
            }
            await main("locked-\(sizeName)", select: archive, size: size)
        }
        model.settings.viewMode = .icons
        await main("main-icons-normal", select: household, size: sizes[0].1)
        model.settings.viewMode = .list
        if let s = model.session(household ?? UUID()) {
            s.navigate(to: VaultPath("/Taxes 2025"))
            try? await Task.sleep(for: .milliseconds(300))
            s.message = "Added 7 files (1.2 MB)."
            await main("main-folder-message", select: household, size: sizes[0].1)
            s.message = nil
            s.navigate(to: .root)
            try? await Task.sleep(for: .milliseconds(300))
        }
        if let archive { model.unlockErrors[archive] = "That password does not open this vault." }
        await main("locked-wrong-password", select: archive, size: sizes[0].1)
        if let archive { model.unlockErrors[archive] = nil }
        await main("unavailable-disk", select: client, size: sizes[0].1)

        // Secondary surfaces.
        for (label, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            render(SettingsView().environment(model), size: CGSize(width: 520, height: 600), appearance: appearance, titled: false,
                   to: directory.appendingPathComponent("settings-\(label).png"))
            render(NewVaultPreview().environment(model), size: CGSize(width: 460, height: 640), appearance: appearance, titled: false,
                   to: directory.appendingPathComponent("sheet-new-vault-\(label).png"))
            render(RecoveryPreview(), size: CGSize(width: 540, height: 470), appearance: appearance, titled: false,
                   to: directory.appendingPathComponent("sheet-recovery-key-\(label).png"))
            if let s = model.session(household ?? UUID()) {
                render(TrashOriginalsSheet(session: s, urls: [URL(fileURLWithPath: "/tmp/Scans"), URL(fileURLWithPath: "/tmp/Tax return.pdf")]),
                       size: CGSize(width: 460, height: 330), appearance: appearance, titled: false,
                       to: directory.appendingPathComponent("sheet-trash-originals-\(label).png"))
            }
            render(EmptyLibraryView().environment(model).frame(width: 760, height: 480).groundBackground(), size: CGSize(width: 760, height: 480),
                   appearance: appearance, titled: false, to: directory.appendingPathComponent("empty-library-\(label).png"))
            render(GlyphSheet(), size: CGSize(width: 560, height: 200), appearance: appearance, titled: false,
                   to: directory.appendingPathComponent("glyphs-\(label).png"))
        }
        // Integrity report with one damaged file.
        if let s = model.session(household ?? UUID()) {
            if let url = try? s.vault.ciphertextURL(of: VaultPath("/House/Mortgage statement.pdf")),
               let h = try? FileHandle(forUpdating: url) {
                try? h.seek(toOffset: 100)
                try? h.write(contentsOf: Data([0x42, 0x42]))
                try? h.close()
            }
            s.checkIntegrity()
            while s.job != nil { try? await Task.sleep(for: .milliseconds(100)) }
            for (label, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                render(IntegritySheet(session: s), size: CGSize(width: 560, height: 420), appearance: appearance, titled: false,
                       to: directory.appendingPathComponent("sheet-integrity-\(label).png"))
            }
            // checkIntegrity() also opened the sheet on the hidden main window; close it so the app can quit.
            s.showingIntegrity = false
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    static func render<V: View>(_ view: V, size: CGSize, appearance: NSAppearance.Name, titled: Bool, settle: TimeInterval = 0.6, to url: URL) {
        let style: NSWindow.StyleMask = titled ? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView] : [.borderless]
        let window = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: size.width, height: size.height),
                              styleMask: style, backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.appearance = NSAppearance(named: appearance)
        window.isReleasedWhenClosed = false
        var size = size
        if !titled {
            // Sheets and panels: their own height, at the given width.
            let probe = NSHostingView(rootView: view.frame(width: size.width))
            size.height = max(120, probe.fittingSize.height)
        }
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        host.frame = CGRect(origin: .zero, size: size)
        window.contentView = host
        window.setFrame(CGRect(x: -20000, y: -20000, width: size.width, height: size.height), display: false)
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(settle))
        let target = (titled ? window.contentView?.superview : window.contentView) ?? host
        target.layoutSubtreeIfNeeded()
        if let rep = target.bitmapImageRepForCachingDisplay(in: target.bounds) {
            target.cacheDisplay(in: target.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
        }
        window.orderOut(nil)
        window.close()
    }
}

private struct NewVaultPreview: View {
    var body: some View { NewVaultSheet() }
}

private struct RecoveryPreview: View {
    @State private var stored = false
    var body: some View {
        RecoveryKeyView(vaultName: "Household",
                        key: "7KQ2-M4XD-9HJT-0BNR-W3CZ-8E5V-PG1A-6TYM-QR2K-D8FW-3NXH-5BJC-0VZE-7MKP-4GTD-9WQA-2RXN-1HCB-6YVF-8EJM-3TKP-5DRA-0Q",
                        confirmTitle: "I have stored the recovery key", confirmed: $stored) {
            Button("Done") {}.buttonStyle(SRButtonStyle(kind: .primary)).disabled(true)
        }
    }
}

/// Every glyph on one sheet, for review.
private struct GlyphSheet: View {
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(48)), count: 10), spacing: Space.m) {
            ForEach(Glyph.allCases, id: \.self) { g in
                VStack(spacing: 4) {
                    GlyphView(glyph: g, size: 16, color: Palette.ink)
                    GlyphView(glyph: g, size: 32, color: Palette.brassText)
                }
            }
        }
        .padding(Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .groundBackground()
    }
}
#endif
