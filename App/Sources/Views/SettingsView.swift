import MaclovingOnboarding
import SwiftUI

/// Settings, in Strongroom's look: locking, adding files, text size, and the selected vault.
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var settings = model.settings
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                section("Locking") {
                    VStack(alignment: .leading, spacing: Space.m) {
                        FieldLabel(text: "Lock every vault after this long without activity on the Mac")
                        SRSegmented(label: "Lock after inactivity",
                                    options: [(0, "Never", nil), (5, "5 min", nil), (15, "15 min", nil), (30, "30 min", nil), (60, "1 hour", nil)],
                                    selection: $settings.autoLockMinutes)
                        Toggle("Lock when the Mac goes to sleep", isOn: $settings.lockOnSleep).toggleStyle(SRSwitchStyle())
                        Toggle("Lock when the screen locks or the screen saver starts", isOn: $settings.lockOnScreenLock).toggleStyle(SRSwitchStyle())
                        Text("Locking saves files open in other apps back into the vault, then removes every decrypted copy.")
                            .textStyle(.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                section("After adding files") {
                    VStack(alignment: .leading, spacing: Space.s) {
                        SRChoiceList(options: [(AppSettings.AfterImport.ask, "Ask what to do with the originals"),
                                               (.trash, "Move the originals to the Trash"),
                                               (.keep, "Keep the originals")],
                                     selection: $settings.afterImport)
                        Text("Moving to the Trash is not a secure delete. On a solid-state disk no app can promise the old data is overwritten.")
                            .textStyle(.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                    }
                }
                section("Text size") {
                    SRSegmented(label: "Text size", options: AppSettings.TextSize.allCases.map { ($0, $0.title, nil) }, selection: $settings.textSize)
                }
                if let record = model.selectedRecord {
                    section("“\(record.name)”") { VaultSettings(record: record) }
                }
                section("Help") {
                    HStack(spacing: Space.s) {
                        Button("Show Welcome Again") { StrongroomOnboarding.show() }.buttonStyle(SRButtonStyle())
                    }
                }
            }
            .padding(Space.xl)
        }
        .frame(width: 520, height: 600)
        .groundBackground()
        .environment(\.textScale, model.settings.textSize.scale)
        .onChange(of: model.settings.autoLockMinutes) { model.settingsChanged() }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            SectionHeading(text: title)
            content()
            Hairline().padding(.top, Space.s)
        }
    }
}

/// Settings of one vault: Touch ID, password, recovery key, integrity.
struct VaultSettings: View {
    let record: VaultRecord
    @Environment(AppModel.self) private var model

    var body: some View {
        let unlocked = model.session(record.id) != nil
        let bio = BiometricStore.availability
        VStack(alignment: .leading, spacing: Space.m) {
            Toggle("Unlock with Touch ID on this Mac", isOn: Binding(
                get: { record.touchID },
                set: { on in Task { await model.setTouchID(record.id, on: on) } }))
                .toggleStyle(SRSwitchStyle())
                .disabled(!unlocked || !bio.ok)
            if !bio.ok, let why = bio.reason {
                Text(why).textStyle(.caption).foregroundStyle(Palette.ink2)
            } else if !unlocked {
                Text("Unlock the vault to change its Touch ID setting.").textStyle(.caption).foregroundStyle(Palette.ink2)
            } else {
                Text("The vault key is kept in this Mac’s Keychain behind Touch ID. Adding a fingerprint turns it off until you use the password again.")
                    .textStyle(.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Space.s) {
                Button("Change Password…") { model.sheet = .changePassword(record.id) }.disabled(!unlocked)
                Button("Show Recovery Key…") { model.sheet = .showRecoveryKey(record.id) }.disabled(!unlocked)
                Button("Check Integrity…") { model.session(record.id)?.checkIntegrity() }.disabled(!unlocked)
            }
            .buttonStyle(SRButtonStyle())
        }
    }
}
