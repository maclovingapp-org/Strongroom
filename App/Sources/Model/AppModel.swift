import AppKit
import Foundation
import Observation
import StrongroomCrypto
import StrongroomVault

/// The app's state: the vault list, which vaults are unlocked, and the sheets on screen.
@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    enum Sheet: Identifiable, Equatable {
        case newVault
        case changePassword(UUID)
        case resetWithRecoveryKey(UUID)
        case showRecoveryKey(UUID)
        case moveTo(UUID, [VaultPath])
        case removeVault(UUID)
        var id: String {
            switch self {
            case .newVault: "new"
            case .changePassword(let id): "pw-\(id)"
            case .resetWithRecoveryKey(let id): "reset-\(id)"
            case .showRecoveryKey(let id): "key-\(id)"
            case .moveTo(let id, _): "move-\(id)"
            case .removeVault(let id): "remove-\(id)"
            }
        }
    }

    let settings: AppSettings
    let library: VaultLibrary
    private(set) var sessions: [UUID: VaultSession] = [:]
    var selectedID: UUID?
    var sheet: Sheet?
    var unlockErrors: [UUID: String] = [:]
    private(set) var unlocking: Set<UUID> = []
    /// Shown on the door plate after an automatic lock ("Locked when your Mac went to sleep").
    var lockNotes: [UUID: String] = [:]
    private(set) var availability: [UUID: VaultAvailability] = [:]
    private var autoLock: AutoLockMonitor?
    /// Counts "lock everything" requests, so an unlock still under way when one arrives does not open the vault.
    private var lockRequests = 0

    init(settings: AppSettings = AppSettings(), library: VaultLibrary? = nil) {
        self.settings = settings
        self.library = library ?? VaultLibrary()
        autoLock = AutoLockMonitor(settings: settings) { [weak self] reason in
            self?.lockAll(reason: reason)
        }
        refreshAvailability()
        selectedID = self.library.records.first?.id
        Self.removeStalePreviews()
    }

    var selectedRecord: VaultRecord? { selectedID.flatMap { library.record($0) } }
    var selectedSession: VaultSession? { selectedID.flatMap { sessions[$0] } }
    var hasUnlockedVaults: Bool { !sessions.isEmpty }

    func session(_ id: UUID) -> VaultSession? { sessions[id] }

    func refreshAvailability() {
        for r in library.records where sessions[r.id] == nil { availability[r.id] = library.availability(of: r) }
    }

    func availability(of id: UUID) -> VaultAvailability {
        if let s = sessions[id] { return .available(s.folderURL) }
        return availability[id] ?? .missing
    }

    func settingsChanged() { autoLock?.reschedule() }

    // MARK: Adding vaults

    /// Creates a vault folder named `name` inside `parent` and unlocks it. Returns the recovery key, shown once.
    func createVault(name: String, in parent: URL, password: String) async throws -> String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !clean.contains("/"), !clean.hasPrefix(".") else { throw VaultError.invalidName(name) }
        let accessing = parent.startAccessingSecurityScopedResource()
        defer { if accessing { parent.stopAccessingSecurityScopedResource() } }
        let folder = parent.appendingPathComponent(clean, isDirectory: true)
        if FileManager.default.fileExists(atPath: folder.path),
           !((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).allSatisfy({ $0.hasPrefix(".") }) {
            throw VaultError.alreadyExists(clean)
        }
        let (key, header) = try await Task.detached(priority: .userInitiated) {
            try VaultConfiguration.createVault(in: folder, password: password)
        }.value
        let record = try library.add(folder: folder, header: header)
        let recovery = RecoveryKey.encode(key)
        try await open(record, key: key, header: header)
        selectedID = record.id
        return recovery
    }

    /// Adds an existing vault (one Strongroom or Cryptomator made).
    func addExisting(_ folder: URL) {
        let accessing = folder.startAccessingSecurityScopedResource()
        defer { if accessing { folder.stopAccessingSecurityScopedResource() } }
        var target = folder
        if folder.lastPathComponent == VaultConfiguration.configFileName { target = folder.deletingLastPathComponent() }
        do {
            let header = try VaultConfiguration.readHeader(in: target)
            let record = try library.add(folder: target, header: header)
            availability[record.id] = library.availability(of: record)
            selectedID = record.id
        } catch {
            presentError(VaultSession.describe(error), title: "Strongroom can’t open this folder")
        }
    }

    /// Points a known vault at its folder again (after it moved, or access was lost).
    func relocate(_ id: UUID, to folder: URL) {
        guard var record = library.record(id) else { return }
        let accessing = folder.startAccessingSecurityScopedResource()
        defer { if accessing { folder.stopAccessingSecurityScopedResource() } }
        do {
            let header = try VaultConfiguration.readHeader(in: folder)
            if !record.vaultID.isEmpty, header.vaultID != record.vaultID {
                presentError("That folder holds a different vault. Choose the folder of “\(record.name)”.", title: "Not the same vault")
                return
            }
            record.bookmark = try folder.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
            record.displayPath = VaultLibrary.displayPath(folder)
            library.update(record)
            availability[id] = library.availability(of: record)
        } catch {
            presentError(VaultSession.describe(error), title: "Strongroom can’t open this folder")
        }
    }

    func remove(_ id: UUID) async {
        if let r = library.record(id) {
            await lock(id)
            BiometricStore.remove(for: r)
        }
        library.remove(id)
        availability[id] = nil
        if selectedID == id { selectedID = library.records.first?.id }
    }

    func rename(_ id: UUID, to name: String) {
        guard var r = library.record(id) else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        r.name = clean
        library.update(r)
        sessions[id]?.record = r
    }

    // MARK: Unlocking

    func unlock(_ id: UUID, password: String) async {
        guard let record = library.record(id), !unlocking.contains(id) else { return }
        guard case .available(let url) = library.availability(of: record) else {
            availability[id] = library.availability(of: record)
            return
        }
        unlocking.insert(id)
        defer { unlocking.remove(id) }
        unlockErrors[id] = nil
        let accessing = url.startAccessingSecurityScopedResource()
        let requests = lockRequests
        do {
            let (key, header) = try await Task.detached(priority: .userInitiated) {
                try VaultConfiguration.unlock(url, password: password)
            }.value
            guard requests == lockRequests else {
                if accessing { url.stopAccessingSecurityScopedResource() }
                return
            }
            try await open(record, key: key, header: header, url: url, accessing: accessing)
        } catch {
            if accessing { url.stopAccessingSecurityScopedResource() }
            unlockErrors[id] = VaultSession.describe(error)
        }
    }

    func unlockWithTouchID(_ id: UUID) async {
        guard let record = library.record(id), record.touchID, !unlocking.contains(id) else { return }
        guard case .available(let url) = library.availability(of: record) else { return }
        unlocking.insert(id)
        defer { unlocking.remove(id) }
        unlockErrors[id] = nil
        let accessing = url.startAccessingSecurityScopedResource()
        let requests = lockRequests
        do {
            let reason = "unlock the vault “\(record.name)”"
            let key = try await Task.detached(priority: .userInitiated) { try BiometricStore.load(for: record, reason: reason) }.value
            let header = try await Task.detached { try VaultConfiguration.unlock(url, masterkey: key) }.value
            guard requests == lockRequests else {
                if accessing { url.stopAccessingSecurityScopedResource() }
                return
            }
            try await open(record, key: key, header: header, url: url, accessing: accessing)
        } catch BiometricStore.Failure.cancelled {
            if accessing { url.stopAccessingSecurityScopedResource() }
        } catch BiometricStore.Failure.notFound {
            if accessing { url.stopAccessingSecurityScopedResource() }
            var r = record
            r.touchID = false
            library.update(r)
            unlockErrors[id] = "Touch ID was reset for this vault (fingerprints changed). Unlock with the password, then turn Touch ID on again."
        } catch {
            if accessing { url.stopAccessingSecurityScopedResource() }
            if case BiometricStore.Failure.unavailable(let why) = error { unlockErrors[id] = why }
            else { unlockErrors[id] = VaultSession.describe(error) }
        }
    }

    private func open(_ record: VaultRecord, key: Masterkey, header: VaultConfiguration.Header,
                      url: URL? = nil, accessing: Bool? = nil) async throws {
        let folder: URL
        let isAccessing: Bool
        if let url, let accessing {
            folder = url
            isAccessing = accessing
        } else {
            guard case .available(let u) = library.availability(of: record) else { throw VaultError.notAVault }
            folder = u
            isAccessing = u.startAccessingSecurityScopedResource()
        }
        var r = record
        r.lastOpened = Date()
        if r.vaultID.isEmpty { r.vaultID = header.vaultID }
        library.update(r)
        let vault = EncryptedVault(root: folder, masterkey: key, header: header)
        let session = VaultSession(record: r, folderURL: folder, accessing: isAccessing, vault: vault, settings: settings)
        sessions[record.id] = session
        lockNotes[record.id] = nil
        autoLock?.isArmed = true
        await session.start()
    }

    // MARK: Locking

    func lock(_ id: UUID) async {
        guard let session = sessions[id] else { return }
        didClose(id, unsaved: await session.close())
    }

    private func didClose(_ id: UUID, unsaved: [String]) {
        sessions[id] = nil
        if !unsaved.isEmpty {
            let names = unsaved.map { "“\($0)”" }.joined(separator: ", ")
            lockNotes[id] = "Changes to \(names) couldn't be saved into the vault. They are kept on this Mac, not encrypted, until you unlock this vault again."
        }
        if let r = library.record(id) { availability[id] = library.availability(of: r) }
        autoLock?.isArmed = !sessions.isEmpty
    }

    func lockAll(reason: AutoLockMonitor.Reason? = nil) {
        let ids = Array(sessions.keys)
        lockRequests += 1
        let note: String? = switch reason {
        case .sleep: "Locked when your Mac went to sleep."
        case .screenLocked: "Locked when the screen locked."
        case .inactivity: "Locked after \(settings.autoLockMinutes) minutes without activity."
        case nil: nil
        }
        for id in ids {
            if let note { lockNotes[id] = note }
            // The Mac sleeps once this notification has been handled: work left in a task would only run after
            // it wakes, with the keys and decrypted copies still there meanwhile.
            if reason == .sleep, let session = sessions[id] { didClose(id, unsaved: session.closeNow()) }
            else { Task { await lock(id) } }
        }
    }

    /// Locks everything as the app quits, saving working copies first. Synchronous on purpose: quitting can be
    /// started from places where the main actor cannot run more work (a main-queue block, an updater).
    func lockAllNow() {
        for session in sessions.values { session.closeNow() }
        sessions.removeAll()
        autoLock?.isArmed = false
    }

    // MARK: Keys and passwords

    func setTouchID(_ id: UUID, on: Bool) async {
        guard var record = library.record(id) else { return }
        if !on {
            BiometricStore.remove(for: record)
            record.touchID = false
            library.update(record)
            sessions[id]?.record = record
            return
        }
        guard let session = sessions[id] else { return }
        let key = session.vault.masterkey
        let r = record
        do {
            try await Task.detached { try BiometricStore.store(key, for: r) }.value
            record.touchID = true
            library.update(record)
            session.record = record
            session.message = "Touch ID can now unlock “\(record.name)” on this Mac."
        } catch BiometricStore.Failure.unavailable(let why) {
            session.errorMessage = why
        } catch {
            session.errorMessage = "Touch ID could not be turned on (\((error as NSError).code))."
        }
    }

    func changePassword(_ id: UUID, current: String, new: String) async throws {
        guard let session = sessions[id] else { return }
        let url = session.folderURL
        let key = session.vault.masterkey
        _ = try await Task.detached { try VaultConfiguration.unlock(url, password: current) }.value
        try await Task.detached { try VaultConfiguration.changePassword(url, masterkey: key, newPassword: new) }.value
    }

    func resetPassword(_ id: UUID, recoveryKey: String, new: String) async throws {
        guard let record = library.record(id), case .available(let url) = library.availability(of: record) else { throw VaultError.notAVault }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let key: Masterkey
        do { key = try RecoveryKey.decode(recoveryKey) } catch { throw VaultError.wrongRecoveryKey }
        guard VaultConfiguration.matches(key, folder: url) else { throw VaultError.wrongRecoveryKey }
        try await Task.detached { try VaultConfiguration.changePassword(url, masterkey: key, newPassword: new) }.value
        unlockErrors[id] = nil
    }

    func recoveryKey(_ id: UUID, password: String) async throws -> String {
        guard let session = sessions[id] else { throw VaultError.notAVault }
        let url = session.folderURL
        let (key, _) = try await Task.detached { try VaultConfiguration.unlock(url, password: password) }.value
        return RecoveryKey.encode(key)
    }

    // MARK: Panels and alerts

    func chooseFolderToOpen() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.folder, .data]
        panel.message = "Choose a vault folder (it contains vault.cryptomator)."
        panel.prompt = "Open Vault"
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated {
                if url.lastPathComponent == VaultConfiguration.configFileName {
                    // A file selection only grants that file: ask for the folder too.
                    self?.chooseFolder(startingAt: url.deletingLastPathComponent()) { self?.addExisting($0) }
                } else {
                    self?.addExisting(url)
                }
            }
        }
    }

    func chooseFolder(startingAt: URL? = nil, prompt: String = "Choose", message: String? = nil, _ done: @escaping @MainActor (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = startingAt
        panel.prompt = prompt
        if let message { panel.message = message }
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            MainActor.assumeIsolated { done(url) }
        }
    }

    func presentError(_ text: String, title: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.alertStyle = .warning
        alert.runModal()
    }

    /// Removes preview copies left by a crash (working copies with changes are kept until their vault opens).
    static func removeStalePreviews() {
        let folders = (try? FileManager.default.contentsOfDirectory(at: AppPaths.working, includingPropertiesForKeys: nil)) ?? []
        for f in folders where f.lastPathComponent.hasPrefix("Preview-") || f.lastPathComponent.hasPrefix("Drag-") {
            try? FileManager.default.removeItem(at: f)
        }
    }
}
