import AppKit
import StrongroomVault
import SwiftUI

// MARK: - Password strength

/// A rough strength estimate from length and variety. Shown, never enforced beyond 8 characters.
enum PasswordStrength: Int {
    case tooShort, weak, fair, strong

    init(_ password: String) {
        guard password.count >= 8 else { self = .tooShort; return }
        var pool = 0
        if password.contains(where: \.isLowercase) { pool += 26 }
        if password.contains(where: \.isUppercase) { pool += 26 }
        if password.contains(where: \.isNumber) { pool += 10 }
        if password.contains(where: { !$0.isLetter && !$0.isNumber }) { pool += 32 }
        let bits = Double(password.count) * log2(Double(max(pool, 10)))
        self = bits >= 80 ? .strong : (bits >= 55 ? .fair : .weak)
    }

    var text: String {
        switch self {
        case .tooShort: "Use at least 8 characters"
        case .weak: "Weak: add length, a short sentence works well"
        case .fair: "Fair"
        case .strong: "Strong"
        }
    }
}

private struct StrengthMeter: View {
    let password: String
    var body: some View {
        let s = PasswordStrength(password)
        HStack(spacing: Space.s) {
            HStack(spacing: 3) {
                ForEach(1...3, id: \.self) { i in
                    Rectangle().fill(s.rawValue >= i ? (s == .weak ? Palette.danger : Palette.brass) : Palette.rule).frame(width: 28, height: 4)
                }
            }
            Text(password.isEmpty ? "At least 8 characters" : s.text).textStyle(.caption).foregroundStyle(s == .weak ? Palette.danger : Palette.ink2)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Password strength: \(password.isEmpty ? "empty" : s.text)")
    }
}

/// New password + confirmation, with strength.
private struct NewPasswordFields: View {
    @Binding var password: String
    @Binding var confirm: String
    var label = "Password"

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            FieldLabel(text: label)
            SRField(label: label, text: $password, secure: true, prompt: "At least 8 characters")
            StrengthMeter(password: password)
            FieldLabel(text: "Type it again").padding(.top, Space.xs)
            SRField(label: "Confirm password", text: $confirm, secure: true, prompt: "Same password")
            if !confirm.isEmpty, confirm != password {
                Notice(tone: .error, text: "The two passwords are different.")
            }
        }
    }

    static func valid(_ p: String, _ c: String) -> Bool { p.count >= 8 && p == c }
}

// MARK: - New vault

struct NewVaultSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name = "Private"
    /// Chosen in an open panel: the sandbox only lets Strongroom write where the person points it.
    @State private var location: URL?
    @State private var password = ""
    @State private var confirm = ""
    @State private var understood = false
    @State private var working = false
    @State private var error: String?
    @State private var recoveryKey: String?
    @State private var stored = false

    var body: some View {
        if let key = recoveryKey {
            RecoveryKeyView(vaultName: name, key: key, confirmTitle: "I have stored the recovery key", confirmed: $stored) {
                Button("Done") { dismiss() }
                    .buttonStyle(SRButtonStyle(kind: .primary))
                    .disabled(!stored)
                    .keyboardShortcut(.defaultAction)
            }
        } else {
            form
        }
    }

    private var form: some View {
        SheetFrame(title: "New Vault", subtitle: "A vault is a folder of encrypted files. Put it anywhere: this Mac, an external disk or a cloud folder.") {
            VStack(alignment: .leading, spacing: Space.m) {
                FieldLabel(text: "Name")
                SRField(label: "Vault name", text: $name, prompt: "Vault name")
                FieldLabel(text: "Location").padding(.top, Space.xs)
                HStack(spacing: Space.s) {
                    HStack(spacing: Space.s) {
                        GlyphView(glyph: .folder, size: 14, color: Palette.ink2)
                        Text(location.map { VaultLibrary.displayPath($0) } ?? "Choose a folder for the vault")
                            .textStyle(.body).foregroundStyle(location == nil ? Palette.ink3 : Palette.ink)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Choose…") {
                        model.chooseFolder(prompt: "Put Vault Here", message: "The vault folder “\(name)” will be created inside the folder you choose.") { location = $0 }
                    }
                    .buttonStyle(SRButtonStyle())
                }
                Hairline().padding(.vertical, Space.xs)
                NewPasswordFields(password: $password, confirm: $confirm)
                Toggle(isOn: $understood) {
                    Text("I understand there is no back door: if I lose both the password and the recovery key, the files in this vault are gone for good.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .toggleStyle(SRCheckboxStyle())
                .padding(.top, Space.s)
                if let error { Notice(tone: .error, text: error) }
            }
        } footer: {
            Button("Cancel") { dismiss() }.buttonStyle(SRButtonStyle()).keyboardShortcut(.cancelAction)
            Button(working ? "Creating…" : "Create Vault") { create() }
                .buttonStyle(SRButtonStyle(kind: .primary))
                .disabled(!canCreate)
                .keyboardShortcut(.defaultAction)
        }
    }

    private var canCreate: Bool {
        !working && location != nil && !name.trimmingCharacters(in: .whitespaces).isEmpty
            && NewPasswordFields.valid(password, confirm) && understood
    }

    private func create() {
        guard let location, canCreate else { return }
        working = true
        error = nil
        Task {
            do {
                recoveryKey = try await model.createVault(name: name, in: location, password: password)
                password = ""
                confirm = ""
            } catch {
                self.error = VaultSession.describe(error)
            }
            working = false
        }
    }
}

/// A check box: a square that fills with brass and a check.
struct SRCheckboxStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(alignment: .top, spacing: Space.s) {
                ZStack {
                    RoundedRectangle(cornerRadius: 3).fill(configuration.isOn ? Palette.brass : Palette.field)
                    RoundedRectangle(cornerRadius: 3).strokeBorder(configuration.isOn ? Palette.brass : Palette.control, lineWidth: Metrics.hairline)
                    if configuration.isOn { GlyphView(glyph: .check, size: 12, color: Palette.onBrass) }
                }
                .frame(width: 16, height: 16)
                .padding(.top, 1)
                configuration.label.textStyle(.body).foregroundStyle(Palette.ink)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

// MARK: - Recovery key

/// The recovery key, shown once: grouped for reading aloud and copying, with Print and Save.
struct RecoveryKeyView<Actions: View>: View {
    let vaultName: String
    let key: String
    let confirmTitle: String
    @Binding var confirmed: Bool
    @ViewBuilder let actions: Actions

    var body: some View {
        SheetFrame(title: "Recovery key for “\(vaultName)”",
                   subtitle: "This key opens the vault if you forget the password. Strongroom does not keep a copy and will not show it again without the password. Print it or save it somewhere safe, away from this Mac.",
                   width: 540) {
            VStack(alignment: .leading, spacing: Space.m) {
                Text(lines)
                    .textStyle(.key)
                    .foregroundStyle(Palette.ink)
                    .lineSpacing(6)
                    .textSelection(.enabled)
                    .padding(Space.l)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: Radius.panel).fill(Palette.field))
                    .overlay(RoundedRectangle(cornerRadius: Radius.panel).strokeBorder(Palette.control, lineWidth: Metrics.hairline))
                    .accessibilityLabel("Recovery key")
                    .accessibilityValue(key)
                HStack(spacing: Space.s) {
                    Button { RecoveryKeyOutput.print(key: key, vault: vaultName) } label: {
                        HStack(spacing: Space.xs) { GlyphView(glyph: .print, size: 14); Text("Print…") }
                    }.buttonStyle(SRButtonStyle())
                    Button { RecoveryKeyOutput.save(key: key, vault: vaultName) } label: {
                        HStack(spacing: Space.xs) { GlyphView(glyph: .export, size: 14); Text("Save as Text…") }
                    }.buttonStyle(SRButtonStyle())
                    Button { RecoveryKeyOutput.copy(key) } label: {
                        HStack(spacing: Space.xs) { GlyphView(glyph: .copy, size: 14); Text("Copy") }
                    }.buttonStyle(SRButtonStyle())
                }
                Toggle(confirmTitle, isOn: $confirmed).toggleStyle(SRCheckboxStyle()).padding(.top, Space.s)
            }
        } footer: {
            actions
        }
    }

    /// Five groups of four per line.
    private var lines: String {
        let groups = key.split(separator: "-").map(String.init)
        return stride(from: 0, to: groups.count, by: 5).map { groups[$0..<min($0 + 5, groups.count)].joined(separator: "  ") }
            .joined(separator: "\n")
    }
}

@MainActor
enum RecoveryKeyOutput {
    static func text(key: String, vault: String) -> String {
        """
        Strongroom recovery key
        Vault: \(vault)
        Created: \(Format.date.string(from: Date()))

        \(key)

        Anyone with this key can open the vault. Keep it somewhere safe and private.
        To use it: select the vault in Strongroom, then "Forgot the password? Use the recovery key".
        """
    }

    static func copy(_ key: String) {
        // Marked as confidential (nspasteboard.org), so clipboard managers don't keep the key.
        let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
        NSPasteboard.general.declareTypes([.string, concealed], owner: nil)
        NSPasteboard.general.setString(key, forType: .string)
        NSPasteboard.general.setData(Data(), forType: concealed)
    }

    static func save(key: String, vault: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(vault) recovery key.txt"
        panel.allowedContentTypes = [.plainText]
        panel.message = "Save the recovery key somewhere safe, ideally not on this Mac."
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated {
                do { try Data(text(key: key, vault: vault).utf8).write(to: url, options: .atomic) }
                catch { AppModel.shared.presentError("\(error.localizedDescription) Save it somewhere else, print it or copy it.", title: "The recovery key was not saved") }
            }
        }
    }

    static func print(key: String, vault: String) {
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 468, height: 300))
        view.string = text(key: key, vault: vault)
        view.font = Typeface.nsFont(size: 13, weight: 450, tabular: true)
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        let op = NSPrintOperation(view: view, printInfo: info)
        op.showsPrintPanel = true
        op.run()
    }
}

struct ShowRecoveryKeySheet: View {
    let vaultID: UUID
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var key: String?
    @State private var error: String?
    @State private var stored = false

    var body: some View {
        if let key {
            RecoveryKeyView(vaultName: name, key: key, confirmTitle: "I have stored the recovery key", confirmed: $stored) {
                Button("Done") { dismiss() }.buttonStyle(SRButtonStyle(kind: .primary)).keyboardShortcut(.defaultAction)
            }
        } else {
            SheetFrame(title: "Show Recovery Key", subtitle: "Type the password of “\(name)” to see its recovery key.") {
                VStack(alignment: .leading, spacing: Space.s) {
                    FieldLabel(text: "Password")
                    SRField(label: "Password", text: $password, secure: true, prompt: "Vault password") { reveal() }
                    if let error { Notice(tone: .error, text: error) }
                }
            } footer: {
                Button("Cancel") { dismiss() }.buttonStyle(SRButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Show Key") { reveal() }.buttonStyle(SRButtonStyle(kind: .primary)).disabled(password.isEmpty).keyboardShortcut(.defaultAction)
            }
        }
    }

    private var name: String { model.library.record(vaultID)?.name ?? "Vault" }

    private func reveal() {
        Task {
            do { key = try await model.recoveryKey(vaultID, password: password); password = "" }
            catch { self.error = VaultSession.describe(error) }
        }
    }
}

// MARK: - Passwords

struct ChangePasswordSheet: View {
    let vaultID: UUID
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var password = ""
    @State private var confirm = ""
    @State private var error: String?
    @State private var working = false

    var body: some View {
        SheetFrame(title: "Change Password",
                   subtitle: "The files stay as they are; only the password that opens “\(model.library.record(vaultID)?.name ?? "the vault")” changes. The recovery key keeps working.") {
            VStack(alignment: .leading, spacing: Space.s) {
                FieldLabel(text: "Current password")
                SRField(label: "Current password", text: $current, secure: true, prompt: "Current password")
                Hairline().padding(.vertical, Space.s)
                NewPasswordFields(password: $password, confirm: $confirm, label: "New password")
                if let error { Notice(tone: .error, text: error) }
            }
        } footer: {
            Button("Cancel") { dismiss() }.buttonStyle(SRButtonStyle()).keyboardShortcut(.cancelAction)
            Button(working ? "Changing…" : "Change Password") { change() }
                .buttonStyle(SRButtonStyle(kind: .primary))
                .disabled(working || current.isEmpty || !NewPasswordFields.valid(password, confirm))
                .keyboardShortcut(.defaultAction)
        }
    }

    private func change() {
        working = true
        Task {
            do {
                try await model.changePassword(vaultID, current: current, new: password)
                model.session(vaultID)?.message = "The password has changed. Use the new one from now on."
                dismiss()
            } catch {
                self.error = (error as? VaultError) == .wrongPassword ? "The current password is not right." : VaultSession.describe(error)
            }
            working = false
        }
    }
}

struct ResetPasswordSheet: View {
    let vaultID: UUID
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var password = ""
    @State private var confirm = ""
    @State private var error: String?
    @State private var done = false

    var body: some View {
        SheetFrame(title: "Use the Recovery Key",
                   subtitle: "Type or paste the recovery key of “\(model.library.record(vaultID)?.name ?? "the vault")”, then choose a new password.",
                   width: 520) {
            VStack(alignment: .leading, spacing: Space.s) {
                FieldLabel(text: "Recovery key")
                TextEditor(text: $key)
                    .scrollContentBackground(.hidden)
                    .textStyle(.key)
                    .foregroundStyle(Palette.ink)
                    .frame(height: 96)
                    .padding(Space.xs)
                    .background(RoundedRectangle(cornerRadius: Radius.control).fill(Palette.field))
                    .overlay(RoundedRectangle(cornerRadius: Radius.control).strokeBorder(Palette.control, lineWidth: Metrics.hairline))
                    .accessibilityLabel("Recovery key")
                Hairline().padding(.vertical, Space.s)
                NewPasswordFields(password: $password, confirm: $confirm, label: "New password")
                if let error { Notice(tone: .error, text: error) }
                if done { Notice(tone: .ok, text: "The password has been reset. Unlock the vault with the new password.") }
            }
        } footer: {
            Button(done ? "Close" : "Cancel") { dismiss() }.buttonStyle(SRButtonStyle()).keyboardShortcut(.cancelAction)
            if !done {
                Button("Reset Password") { reset() }
                    .buttonStyle(SRButtonStyle(kind: .primary))
                    .disabled(key.isEmpty || !NewPasswordFields.valid(password, confirm))
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func reset() {
        Task {
            do {
                try await model.resetPassword(vaultID, recoveryKey: key, new: password)
                key = ""
                done = true
                error = nil
            } catch {
                self.error = VaultSession.describe(error)
            }
        }
    }
}

// MARK: - Move to

struct MoveToSheet: View {
    let vaultID: UUID
    let paths: [VaultPath]
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var destination: VaultPath = .root
    @State private var folders: [VaultPath] = []

    var body: some View {
        SheetFrame(title: "Move \(paths.count == 1 ? "“\(paths[0].name)”" : "\(paths.count) items")", subtitle: "Choose a folder in this vault.") {
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach([VaultPath.root] + folders, id: \.self) { f in
                        let blocked = paths.contains { f.isInside($0) }
                        Button { destination = f } label: {
                            HStack(spacing: Space.s) {
                                GlyphView(glyph: f.isRoot ? .vault : .folder, size: 14, color: Palette.brassText)
                                Text(f.isRoot ? (model.library.record(vaultID)?.name ?? "Vault") : f.name)
                                    .textStyle(.body).foregroundStyle(blocked ? Palette.ink3 : Palette.ink)
                                Spacer()
                            }
                            .padding(.leading, CGFloat(f.components.count) * Space.l + Space.s)
                            .frame(height: 28)
                            .background(destination == f ? Palette.selection : .clear)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(blocked)
                        .accessibilityAddTraits(destination == f ? .isSelected : [])
                    }
                }
            }
            .frame(height: 260)
            .background(Palette.field)
            .overlay(Rectangle().strokeBorder(Palette.control, lineWidth: Metrics.hairline))
        } footer: {
            Button("Cancel") { dismiss() }.buttonStyle(SRButtonStyle()).keyboardShortcut(.cancelAction)
            Button("Move") {
                model.session(vaultID)?.move(paths, to: destination)
                dismiss()
            }
            .buttonStyle(SRButtonStyle(kind: .primary)).keyboardShortcut(.defaultAction)
        }
        .task { await loadFolders() }
    }

    private func loadFolders() async {
        guard let vault = model.session(vaultID)?.vault else { return }
        folders = await Task.detached { () -> [VaultPath] in
            var out: [VaultPath] = []
            func walk(_ p: VaultPath, depth: Int) {
                guard depth < 12, out.count < 3000, let items = try? vault.list(p).items else { return }
                for f in items.filter(\.isFolder).sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
                    out.append(f.path)
                    walk(f.path, depth: depth + 1)
                }
            }
            walk(.root, depth: 0)
            return out
        }.value
    }
}

// MARK: - Remove from list

struct RemoveVaultSheet: View {
    let vaultID: UUID
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetFrame(title: "Remove “\(model.library.record(vaultID)?.name ?? "vault")” from the list?",
                   subtitle: "The vault folder and its files stay where they are. You can open it again any time with Open Existing Vault. Touch ID for this vault is turned off.") {
            EmptyView()
        } footer: {
            Button("Cancel") { dismiss() }.buttonStyle(SRButtonStyle()).keyboardShortcut(.cancelAction)
            Button("Remove from List") { Task { await model.remove(vaultID); dismiss() } }
                .buttonStyle(SRButtonStyle(kind: .destructive)).keyboardShortcut(.defaultAction)
        }
    }
}

// MARK: - After adding files

struct TrashOriginalsSheet: View {
    let session: VaultSession
    let urls: [URL]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetFrame(title: "Move the originals to the Trash?",
                   subtitle: "The vault now has encrypted copies. The originals are still readable where they were.") {
            VStack(alignment: .leading, spacing: Space.m) {
                Text(urls.prefix(4).map { "“\($0.lastPathComponent)”" }.joined(separator: ", ") + (urls.count > 4 ? " and \(urls.count - 4) more" : ""))
                    .textStyle(.bodyStrong).foregroundStyle(Palette.ink)
                Text("Strongroom can move them to the Trash. It does not promise a “secure delete”: on the solid-state disks Macs use, no app can guarantee old data is overwritten. If the originals were sensitive, FileVault keeps what remains on the disk encrypted.")
                    .textStyle(.body).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
            }
        } footer: {
            Button("Keep Originals") { session.trashPrompt = nil; dismiss() }.buttonStyle(SRButtonStyle()).keyboardShortcut(.cancelAction)
            Button("Move to Trash") { session.moveOriginalsToTrash(urls); dismiss() }
                .buttonStyle(SRButtonStyle(kind: .primary)).keyboardShortcut(.defaultAction)
        }
    }
}

// MARK: - Integrity

struct IntegritySheet: View {
    @Bindable var session: VaultSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetFrame(title: "Check Integrity", subtitle: "Strongroom reads every folder and checks every byte of every file against its authentication tag. Nothing is changed.", width: 560) {
            VStack(alignment: .leading, spacing: Space.m) {
                if let job = session.job, job.kind == .checking {
                    VStack(alignment: .leading, spacing: Space.s) {
                        Text(job.detail.isEmpty ? "Counting files…" : job.detail).textStyle(.label).foregroundStyle(Palette.ink2)
                        SRProgressBar(fraction: job.fraction)
                    }
                } else if let report = session.integrityReport {
                    if report.isClean {
                        Notice(tone: .ok, text: "Every file checks out: \(Format.count(report.progress.filesChecked, "file")) in \(Format.count(report.progress.foldersChecked, "folder")), \(Format.bytes(report.progress.totalBytes)).")
                    } else {
                        Notice(tone: .error, text: "\(Format.count(report.issues.count, "problem")) found. Everything else opens normally.")
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(report.issues) { issue in
                                    IssueRow(issue: issue, session: session) { dismiss() }
                                    Hairline()
                                }
                            }
                        }
                        .frame(maxHeight: 240)
                        Text("Damaged files can’t be repaired by any app. If the vault is in a cloud folder, the service’s version history may have an earlier copy; otherwise restore it from a backup.")
                            .textStyle(.caption).foregroundStyle(Palette.ink2).fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text("Stopped.").textStyle(.label).foregroundStyle(Palette.ink2)
                }
            }
        } footer: {
            if let job = session.job, job.kind == .checking {
                Button("Stop Check") { job.cancel() }.buttonStyle(SRButtonStyle()).keyboardShortcut(.cancelAction)
            } else {
                if let report = session.integrityReport, !report.isClean {
                    Button("Copy Report") { copy(report) }.buttonStyle(SRButtonStyle())
                }
                Button("Done") { dismiss() }.buttonStyle(SRButtonStyle(kind: .primary)).keyboardShortcut(.defaultAction)
            }
        }
    }

    private func copy(_ report: IntegrityReport) {
        let lines = report.issues.map { "\($0.summary): \($0.path)\($0.storedName.map { " (stored as \($0))" } ?? "")" }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString((["Strongroom integrity check of “\(session.record.name)”"] + lines).joined(separator: "\n"), forType: .string)
    }
}

private struct IssueRow: View {
    let issue: IntegrityIssue
    let session: VaultSession
    let close: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Space.s) {
            GlyphView(glyph: .warning, size: 14, color: Palette.danger).padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(issue.summary).textStyle(.bodyStrong).foregroundStyle(Palette.ink)
                Text(issue.kind == .unreadableName ? "In \(issue.path), stored as \(issue.storedName ?? "?")" : issue.path.description)
                    .textStyle(.caption).foregroundStyle(Palette.ink2).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            }
            Spacer()
            if issue.kind != .leftoverTemporaryFile {
                Button("Show") {
                    let folder = issue.kind == .unreadableName ? issue.path : issue.path.parent
                    session.navigate(to: folder)
                    if issue.kind != .unreadableName { session.selection = [issue.path] }
                    close()
                }
                .buttonStyle(SRButtonStyle(kind: .quiet, compact: true))
            }
        }
        .padding(.vertical, Space.s)
    }
}
