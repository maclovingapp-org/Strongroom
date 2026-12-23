import SwiftUI
import StrongroomVault

/// The door: the ring, its two bolts and the keyhole from the app icon. Bolts are thrown when locked
/// and slide back into the ring when it opens.
struct DoorGraphic: View {
    var locked: Bool
    var size: CGFloat = 132
    var ring: Color = Palette.plateBrass

    var body: some View {
        let s = size / 132
        ZStack {
            Circle().strokeBorder(ring, lineWidth: 8 * s).frame(width: 82 * s, height: 82 * s)
            // Bolts
            HStack(spacing: 0) {
                Rectangle().fill(ring).frame(width: 14 * s, height: 10 * s)
                    .offset(x: locked ? 0 : 12 * s)
                Spacer(minLength: 0)
                Rectangle().fill(ring).frame(width: 14 * s, height: 10 * s)
                    .offset(x: locked ? 0 : -12 * s)
            }
            .frame(width: 110 * s)
            // Keyhole
            VStack(spacing: -3 * s) {
                Circle().fill(ring).frame(width: 18 * s, height: 18 * s)
                Trapezoid().fill(ring).frame(width: 16 * s, height: 24 * s)
            }
            .offset(y: 2 * s)
        }
        .frame(width: size, height: 90 * s)
        .accessibilityHidden(true)
    }
}

private struct Trapezoid: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.midX - r.width * 0.26, y: r.minY))
        p.addLine(to: CGPoint(x: r.midX + r.width * 0.26, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// A locked vault: the dark door plate, in both Light and Dark. It always looks closed.
struct LockedPlateView: View {
    let record: VaultRecord
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var password = ""
    @FocusState private var passwordFocused: Bool

    private var availability: VaultAvailability { model.availability(of: record.id) }
    private var busy: Bool { model.unlocking.contains(record.id) }

    var body: some View {
        ZStack {
            Palette.plate.ignoresSafeArea()
            VStack(spacing: 0) {
                Spacer(minLength: Space.xxl)
                DoorGraphic(locked: !busy)
                    .animation(Motion.respecting(reduceMotion, Motion.bolts), value: busy)
                    .padding(.bottom, Space.xl)
                Text(record.name)
                    .textStyle(.display)
                    .foregroundStyle(Palette.plateInk)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: Space.xs) {
                    GlyphView(glyph: .lock, size: 12, color: Palette.plateBrassText)
                    Text("Locked").textStyle(.label).foregroundStyle(Palette.plateBrassText)
                    Text("·").textStyle(.label).foregroundStyle(Palette.plateInk2)
                    Text(record.displayPath).textStyle(.label).foregroundStyle(Palette.plateInk2).lineLimit(1).truncationMode(.middle)
                }
                .frame(maxWidth: 520)
                .padding(.top, Space.s)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Locked, in \(record.displayPath)")
                if let note = model.lockNotes[record.id] {
                    Text(note).textStyle(.caption).foregroundStyle(Palette.plateInk2).padding(.top, Space.xs)
                }
                content
                    .frame(maxWidth: 360)
                    .padding(.top, Space.xxl)
                Spacer(minLength: Space.xxl)
            }
            .padding(.horizontal, Space.xxl)
        }
        .onAppear { focusSoon() }
        .onChange(of: record.id) { password = ""; focusSoon() }
    }

    private func focusSoon() {
        Task { try? await Task.sleep(for: .milliseconds(80)); passwordFocused = true }
    }

    @ViewBuilder private var content: some View {
        switch availability {
        case .available:
            unlockForm
        case .missing:
            unavailable(text: "The disk or folder that holds this vault isn’t connected. Connect the disk, or show Strongroom where the vault is now.",
                        action: "Locate Vault…") { locate() }
        case .needsAccess:
            unavailable(text: "Strongroom needs your permission to open this folder again.", action: "Choose Folder…") { locate() }
        case .notAVault:
            unavailable(text: "This folder no longer has a vault.cryptomator file, so it can’t be opened as a vault. If the vault moved, show Strongroom where it is now.",
                        action: "Locate Vault…") { locate() }
        }
    }

    private var unlockForm: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            FieldLabel(text: "Password", onPlate: true)
            HStack(spacing: Space.s) {
                SRField(label: "Password for \(record.name)", text: $password, secure: true, prompt: "Vault password", onPlate: true) { unlock() }
                    .focused($passwordFocused)
                Button(busy ? "Unlocking…" : "Unlock") { unlock() }
                    .buttonStyle(SRButtonStyle(kind: .platePrimary))
                    .disabled(password.isEmpty || busy)
                    .keyboardShortcut(.defaultAction)
            }
            if let error = model.unlockErrors[record.id] {
                Notice(tone: .error, text: error, onPlate: true)
            }
            if record.touchID {
                Button { Task { await model.unlockWithTouchID(record.id) } } label: {
                    HStack(spacing: Space.s) {
                        GlyphView(glyph: .fingerprint, size: 16, color: Palette.plateInk)
                        Text("Unlock with Touch ID")
                    }
                }
                .buttonStyle(SRButtonStyle(kind: .plate))
                .disabled(busy)
            }
            Hairline(onPlate: true).padding(.vertical, Space.xs)
            HStack {
                Button("Forgot the password? Use the recovery key") { model.sheet = .resetWithRecoveryKey(record.id) }
                    .buttonStyle(LinkButtonStyle(onPlate: true))
                Spacer()
            }
        }
    }

    private func unavailable(text: String, action: String, perform: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Notice(tone: .warning, text: text, onPlate: true)
            HStack(spacing: Space.s) {
                Button(action, action: perform).buttonStyle(SRButtonStyle(kind: .platePrimary))
                Button("Remove from List…") { model.sheet = .removeVault(record.id) }.buttonStyle(SRButtonStyle(kind: .plate))
                Button("Try Again") { model.refreshAvailability() }.buttonStyle(SRButtonStyle(kind: .plate))
            }
        }
    }

    private func unlock() {
        guard !password.isEmpty, !busy else { return }
        let pw = password
        Task {
            await model.unlock(record.id, password: pw)
            if model.session(record.id) != nil { password = "" }
            else { passwordFocused = true }
        }
    }

    private func locate() {
        model.chooseFolder(prompt: "Use This Folder", message: "Choose the folder of the vault “\(record.name)”.") { url in
            model.relocate(record.id, to: url)
        }
    }
}
