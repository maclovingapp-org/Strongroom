import AppKit
import Foundation
import Observation
import StrongroomVault

/// Files opened in their own apps. Each is decrypted to a private folder in Strongroom's container
/// (excluded from backups and Spotlight), watched, and re-encrypted into the vault every time the
/// other app saves. The copy is removed when the person says they are done, when the app that opened
/// it quits, and always when the vault locks.
@MainActor @Observable
final class WorkingCopies {
    struct Copy: Identifiable, Equatable {
        let id: UUID
        var vaultPath: VaultPath
        let folder: URL
        let file: URL
        var appName: String?
        var pid: pid_t?
        /// How many saves have been encrypted back into the vault.
        var saves = 0
        var lastSync: Date?
        var syncedStamp: Stamp
        var error: String?
    }

    struct Stamp: Equatable, Codable {
        let modified: Date
        let size: Int64
        static func of(_ url: URL) -> Stamp? {
            // A new URL each time: a URL caches what it was told about its file, and would miss a later save.
            guard let v = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                  let m = v.contentModificationDate else { return nil }
            return Stamp(modified: m, size: Int64(v.fileSize ?? 0))
        }
    }

    /// Written beside each copy, so a copy left by a crash can be put back in its vault next time.
    struct Manifest: Codable {
        let vaultID: String
        let path: [String]
        var synced: Stamp
    }

    private(set) var copies: [Copy] = []
    private let vault: EncryptedVault
    private let vaultID: String
    private var watchers: [UUID: [DispatchSourceFileSystemObject]] = [:]
    private var pending: [UUID: Task<Void, Never>] = [:]
    private var terminationObserver: NSObjectProtocol?
    /// Set when the vault locks: a file still being decrypted then is removed instead of opened.
    private let closed = ClosedFlag()
    private let saver = Saver()

    /// Saves into the vault one at a time, whichever thread asks. Two overlapping saves of the same file could
    /// otherwise finish in the wrong order and leave the older version in the vault.
    private final class Saver: @unchecked Sendable {
        private let lock = NSLock()
        private var saved: [UUID: Stamp] = [:]

        /// Returns what was saved, or nil if the copy has no file. Reads the file only once it is its turn.
        func save(_ copy: Copy, into vault: EncryptedVault) throws -> Stamp? {
            lock.lock()
            defer { lock.unlock() }
            guard let stamp = Stamp.of(copy.file) else { return nil }
            if saved[copy.id] == stamp { return stamp }
            if !vault.exists(copy.vaultPath.parent) { try vault.createFolders(copy.vaultPath.parent) }
            try vault.importFile(from: copy.file, to: copy.vaultPath, replace: true)
            saved[copy.id] = stamp
            return stamp
        }
    }
    /// Opens the decrypted copy in its app. Tests replace it so no other app launches.
    var launcher: @MainActor (URL, URL?) async -> NSRunningApplication? = { file, app in
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        if let app { return try? await NSWorkspace.shared.open([file], withApplicationAt: app, configuration: configuration) }
        if let appURL = NSWorkspace.shared.urlForApplication(toOpen: file) {
            return try? await NSWorkspace.shared.open([file], withApplicationAt: appURL, configuration: configuration)
        }
        NSWorkspace.shared.open(file)
        return nil
    }

    init(vault: EncryptedVault, vaultID: String) {
        self.vault = vault
        self.vaultID = vaultID
        terminationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                guard let self, let pid else { return }
                for copy in self.copies where copy.pid == pid {
                    Task { await self.finish(copy.id) }
                }
            }
        }
    }

    // MARK: Opening

    /// Decrypts the file and opens it in its default app (or `app`).
    func open(_ path: VaultPath, with app: URL? = nil) async throws {
        if let existing = copies.first(where: { $0.vaultPath == path }) {
            NSWorkspace.shared.open(existing.file)
            return
        }
        let id = UUID()
        let folder = AppPaths.working.appendingPathComponent(id.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(path.name)
        let vault = self.vault
        let closed = self.closed
        do {
            try await Task.detached(priority: .userInitiated) {
                try vault.exportFile(path, to: file, isCancelled: { closed.isSet })
            }.value
            if closed.isSet { throw VaultError.cancelled }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        guard let stamp = Stamp.of(file) else { throw VaultError.io("The decrypted copy could not be read.") }
        writeManifest(Manifest(vaultID: vaultID, path: path.components, synced: stamp), in: folder)
        var copy = Copy(id: id, vaultPath: path, folder: folder, file: file, syncedStamp: stamp)
        copies.append(copy)
        watch(copy)

        let running = await launcher(file, app)
        if let i = copies.firstIndex(where: { $0.id == id }) {
            copy = copies[i]
            copy.pid = running?.processIdentifier
            copy.appName = running?.localizedName
            copies[i] = copy
        }
    }

    // MARK: Watching

    private func watch(_ copy: Copy) {
        stopWatching(copy.id)
        var sources: [DispatchSourceFileSystemObject] = []
        for (url, mask) in [(copy.folder, DispatchSource.FileSystemEvent.write),
                            (copy.file, [.write, .extend, .delete, .rename, .attrib] as DispatchSource.FileSystemEvent)] {
            let fd = Darwin.open(url.path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: mask, queue: .main)
            let id = copy.id
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.changed(id) }
            }
            source.setCancelHandler { Darwin.close(fd) }
            source.resume()
            sources.append(source)
        }
        watchers[copy.id] = sources
    }

    private func stopWatching(_ id: UUID) {
        watchers[id]?.forEach { $0.cancel() }
        watchers[id] = nil
    }

    /// Waits for the save to settle (apps often write, rename and set attributes in quick succession).
    private func changed(_ id: UUID) {
        pending[id]?.cancel()
        pending[id] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, let self else { return }
            // Atomic saves replace the file: watch the new one.
            if let copy = self.copies.first(where: { $0.id == id }) { self.watch(copy) }
            await self.sync(id)
        }
    }

    /// Encrypts the working copy back into the vault if it changed since the last sync.
    @discardableResult
    func sync(_ id: UUID) async -> Bool {
        guard let i = copies.firstIndex(where: { $0.id == id }) else { return false }
        let copy = copies[i]
        guard let current = Stamp.of(copy.file), current != copy.syncedStamp else { return false }
        let vault = self.vault
        let saver = self.saver
        do {
            guard let stamp = try await Task.detached(priority: .userInitiated, operation: { try saver.save(copy, into: vault) }).value
            else { return false }
            guard let j = copies.firstIndex(where: { $0.id == id }) else { return true }
            copies[j].syncedStamp = stamp
            copies[j].saves += 1
            copies[j].lastSync = Date()
            copies[j].error = nil
            writeManifest(Manifest(vaultID: vaultID, path: copy.vaultPath.components, synced: stamp), in: copy.folder)
            return true
        } catch {
            if let j = copies.firstIndex(where: { $0.id == id }) {
                copies[j].error = (error as? LocalizedError)?.errorDescription ?? "The change could not be saved into the vault."
            }
            return false
        }
    }

    /// Saves any last change and removes the working copy. If the change can't be saved (the vault's disk is gone
    /// or full), the copy stays: it holds the only version of that work, and the next unlock recovers it.
    func finish(_ id: UUID) async {
        pending[id]?.cancel()
        pending[id] = nil
        _ = await sync(id)
        guard let i = copies.firstIndex(where: { $0.id == id }) else { return }
        if let stamp = Stamp.of(copies[i].file), stamp != copies[i].syncedStamp { return }
        stopWatching(id)
        let copy = copies.remove(at: i)
        try? FileManager.default.removeItem(at: copy.folder)
    }

    /// At lock: every change is saved, then every copy is removed. Returns the names of files that could not be
    /// saved into the vault; their copies stay on this Mac until the vault is unlocked again.
    @discardableResult
    func finishAll() async -> [String] {
        stop()
        for copy in copies { await finish(copy.id) }
        for copy in copies { stopWatching(copy.id) }
        return copies.map(\.vaultPath.name)
    }

    /// At quit: the same as `finishAll`, done synchronously so quitting can never wait on the main actor.
    /// Returns the names that could not be saved, as `finishAll` does.
    @discardableResult
    func finishAllNow() -> [String] {
        stop()
        var unsaved: [String] = []
        for copy in copies {
            pending[copy.id]?.cancel()
            stopWatching(copy.id)
            if let stamp = Stamp.of(copy.file), stamp != copy.syncedStamp {
                if (try? saver.save(copy, into: vault)) == nil { // keep it for recovery
                    unsaved.append(copy.vaultPath.name)
                    continue
                }
            }
            try? FileManager.default.removeItem(at: copy.folder)
        }
        copies.removeAll()
        return unsaved
    }

    private func stop() {
        closed.set()
        if let terminationObserver { NSWorkspace.shared.notificationCenter.removeObserver(terminationObserver) }
        terminationObserver = nil
    }

    /// Keeps paths right when the person renames or moves an open file in Strongroom.
    func pathMoved(from: VaultPath, to: VaultPath) {
        for i in copies.indices where copies[i].vaultPath.isInside(from) {
            copies[i].vaultPath = copies[i].vaultPath.replacingPrefix(from, with: to)
            writeManifest(Manifest(vaultID: vaultID, path: copies[i].vaultPath.components, synced: copies[i].syncedStamp), in: copies[i].folder)
        }
    }

    private func writeManifest(_ m: Manifest, in folder: URL) {
        try? JSONEncoder().encode(m).write(to: folder.appendingPathComponent(".strongroom-copy.json"), options: .atomic)
    }

    // MARK: Leftovers from a crash

    /// Copies left behind by a crash or force quit for this vault: changed ones go back into the vault
    /// as "Name (recovered).ext" next to the original; then every leftover is removed.
    /// Returns the names of recovered files.
    static func recoverLeftovers(vaultID: String, vault: EncryptedVault) async -> [String] {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: AppPaths.working, includingPropertiesForKeys: nil)) ?? []
        var recovered: [String] = []
        for folder in folders where UUID(uuidString: folder.lastPathComponent) != nil {
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(".strongroom-copy.json")),
                  let m = try? JSONDecoder().decode(Manifest.self, from: data), m.vaultID == vaultID
            else { continue }
            let path = VaultPath(components: m.path)
            let file = folder.appendingPathComponent(path.name)
            if let stamp = Stamp.of(file), stamp != m.synced {
                let ext = (path.name as NSString).pathExtension
                let base = (path.name as NSString).deletingPathExtension
                let wanted = ext.isEmpty ? "\(base) (recovered)" : "\(base) (recovered).\(ext)"
                let ok = await Task.detached { () -> String? in
                    let parent = vault.exists(path.parent) ? path.parent : .root
                    let name = VaultImporter.freeName(for: wanted, in: parent, vault: vault)
                    return (try? vault.importFile(from: file, to: parent.appending(name))) != nil ? name : nil
                }.value
                if let ok { recovered.append(ok) } else { continue } // keep it if it could not be saved
            }
            try? fm.removeItem(at: folder)
        }
        return recovered
    }
}
