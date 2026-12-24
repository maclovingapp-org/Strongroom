import AppKit
import Foundation
import Observation
import StrongroomCrypto
import StrongroomVault
import UniformTypeIdentifiers

/// One unlocked vault and its browser. Holds the keys (inside `vault`) until `close()`.
@MainActor @Observable
final class VaultSession: Identifiable {
    enum LoadState: Equatable { case loading, loaded, failed(String) }
    enum SortKey: String, CaseIterable { case name, kind, size, modified }

    let id: UUID
    var record: VaultRecord
    let folderURL: URL
    let vault: EncryptedVault
    let workingCopies: WorkingCopies
    let settings: AppSettings

    // Browser
    private(set) var folder: VaultPath = .root
    private(set) var items: [VaultItem] = [] { didSet { sortItems() } }
    private(set) var unreadableCount = 0
    private(set) var loadState: LoadState = .loading
    var selection: Set<VaultPath> = []
    var sortKey: SortKey = .name { didSet { sortItems() } }
    var sortAscending = true { didSet { sortItems() } }
    private var back: [VaultPath] = []
    private var forward: [VaultPath] = []
    var renaming: VaultPath?
    /// The window's undo manager: renames and moves can be undone (deleting is permanent and confirmed).
    @ObservationIgnored weak var undoManager: UndoManager?

    // Search
    var searchText = "" { didSet { scheduleSearch() } }
    private(set) var searchResults: [VaultItem]? { didSet { sortItems() } }
    private(set) var isSearching = false
    private var searchTask: Task<Void, Never>?

    // Jobs and messages
    private(set) var job: Job?
    var message: String?
    var errorMessage: String?
    var previewURL: URL? { didSet { if previewURL == nil { cleanPreviews() } } }
    var trashPrompt: [URL]?
    private(set) var resumable: (journal: ImportJournal, sources: [URL])?
    private var accessing: Bool
    private var watcher: DispatchSourceFileSystemObject?
    private var reloadTask: Task<Void, Never>?
    /// Set at lock. Work still running then must not leave a decrypted copy behind.
    private let closed = ClosedFlag()

    init(record: VaultRecord, folderURL: URL, accessing: Bool, vault: EncryptedVault, settings: AppSettings) {
        id = record.id
        self.record = record
        self.folderURL = folderURL
        self.accessing = accessing
        self.vault = vault
        self.settings = settings
        workingCopies = WorkingCopies(vault: vault, vaultID: vault.header.vaultID)
    }

    var canGoBack: Bool { !back.isEmpty }
    var canGoForward: Bool { !forward.isEmpty }
    var isBusy: Bool { job != nil }

    /// What the browser shows: search results while searching, else the folder, sorted. Kept sorted here because
    /// the views read it many times for every redraw.
    private(set) var displayedItems: [VaultItem] = []

    private func sortItems() {
        displayedItems = Self.sorted(searchResults ?? items, by: sortKey, ascending: sortAscending)
    }

    static func sorted(_ items: [VaultItem], by key: SortKey, ascending: Bool) -> [VaultItem] {
        // Looking up a kind's name asks the system: once per file extension, not once per comparison.
        var kinds: [String: String] = [:]
        if key == .kind {
            for item in items where item.kind == .file {
                let ext = (item.name as NSString).pathExtension
                if kinds[ext] == nil { kinds[ext] = kindName(item) }
            }
        }
        func kind(_ item: VaultItem) -> String {
            item.kind == .file ? kinds[(item.name as NSString).pathExtension] ?? "" : kindName(item)
        }
        func precedes(_ a: VaultItem, _ b: VaultItem) -> Bool {
            switch key {
            case .name: break
            case .kind:
                let ka = kind(a), kb = kind(b)
                if ka != kb { return ka < kb }
            case .size: if a.size != b.size { return a.size < b.size }
            case .modified:
                let ma = a.modified ?? .distantPast, mb = b.modified ?? .distantPast
                if ma != mb { return ma < mb }
            }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        return items.sorted { a, b in
            if a.isFolder != b.isFolder { return a.isFolder }
            return ascending ? precedes(a, b) : precedes(b, a)
        }
    }

    static func kindName(_ item: VaultItem) -> String {
        switch item.kind {
        case .folder: return "Folder"
        case .symlink: return "Link"
        case .file:
            let ext = (item.name as NSString).pathExtension
            if let type = UTType(filenameExtension: ext), let d = type.localizedDescription { return d.capitalizedFirst }
            return ext.isEmpty ? "Document" : "\(ext.uppercased()) file"
        }
    }

    var selectedItems: [VaultItem] { displayedItems.filter { selection.contains($0.path) } }

    // MARK: Loading and navigation

    func start() async {
        let recovered = await WorkingCopies.recoverLeftovers(vaultID: vault.header.vaultID, vault: vault)
        if !recovered.isEmpty {
            message = "Strongroom found unsaved changes from last time and saved them as \(recovered.map { "“\($0)”" }.joined(separator: ", "))."
        }
        await load()
        // After the vault is on screen: this walks every folder. Only old files, because another Mac may be
        // writing to a shared vault, and files may already be being added here.
        let vault = self.vault
        Task.detached(priority: .utility) { vault.removeLeftoverTemporaryFiles(olderThan: 24 * 60 * 60) }
    }

    func load() async {
        guard !closed.isSet else { return }
        let path = folder
        if items.isEmpty { loadState = .loading }
        let vault = self.vault
        do {
            let listing = try await Task.detached(priority: .userInitiated) { try vault.list(path) }.value
            guard path == folder, !closed.isSet else { return }
            items = listing.items
            unreadableCount = listing.unreadableCount
            loadState = .loaded
            selection = selection.filter { p in items.contains { $0.path == p } }
            watchCurrentFolder()
        } catch {
            guard path == folder else { return }
            items = []
            loadState = .failed(Self.describe(error))
        }
    }

    func navigate(to path: VaultPath, recordHistory: Bool = true) {
        guard path != folder || searchResults != nil else { return }
        if recordHistory { back.append(folder); forward.removeAll() }
        folder = path
        selection = []
        renaming = nil
        searchText = ""
        searchResults = nil
        items = []
        Task { await load() }
    }

    func goBack() {
        guard let p = back.popLast() else { return }
        forward.append(folder)
        navigate(to: p, recordHistory: false)
    }

    func goForward() {
        guard let p = forward.popLast() else { return }
        back.append(folder)
        navigate(to: p, recordHistory: false)
    }

    func goUp() { if !folder.isRoot { navigate(to: folder.parent) } }

    /// Reloads when something else changes the vault folder (a sync service, Cryptomator on another Mac).
    private func watchCurrentFolder() {
        watcher?.cancel()
        watcher = nil
        guard let dirID = try? vault.folderID(for: folder), let url = try? vault.contentFolder(forDirID: dirID) else { return }
        let fd = Darwin.open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleReload() }
        }
        source.setCancelHandler { Darwin.close(fd) }
        source.resume()
        watcher = source
    }

    private func scheduleReload() {
        reloadTask?.cancel()
        reloadTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, self.job?.kind != .importing else { return }
            await self.load()
        }
    }

    // MARK: Opening

    /// Folders open in the browser; files open in their own app as a watched working copy.
    func open(_ item: VaultItem) {
        switch item.kind {
        case .folder: navigate(to: item.path)
        case .file:
            Task {
                do { try await workingCopies.open(item.path) }
                catch { if (error as? VaultError) != .cancelled { errorMessage = Self.describe(error) } }
            }
        case .symlink:
            let target = (try? vault.symlinkTarget(item.path)) ?? "?"
            message = "“\(item.name)” is a link to \(target). Strongroom shows links but does not follow them."
        }
    }

    func openSelection() {
        let chosen = selectedItems
        if chosen.count == 1, let only = chosen.first { open(only) }
        else { for item in chosen where item.kind == .file { open(item) } }
    }

    /// Quick Look: decrypts a temporary preview copy, removed when the preview closes or the vault locks.
    func quickLook() {
        if previewURL != nil { previewURL = nil; return }
        guard let item = selectedItems.first(where: { $0.kind == .file }) else { return }
        let folder = AppPaths.working.appendingPathComponent("Preview-\(UUID().uuidString)", isDirectory: true)
        let target = folder.appendingPathComponent(item.name)
        let vault = self.vault
        let closed = self.closed
        Task {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try await Task.detached { try vault.exportFile(item.path, to: target, isCancelled: { closed.isSet }) }.value
                if closed.isSet { throw VaultError.cancelled }
                previewURL = target
            } catch {
                try? FileManager.default.removeItem(at: folder)
                if (error as? VaultError) != .cancelled { errorMessage = Self.describe(error) }
            }
        }
    }

    /// Removes Quick Look copies; at lock (`includingDrags`) also the copies made for dragging out.
    private func cleanPreviews(includingDrags: Bool = false) {
        let folders = (try? FileManager.default.contentsOfDirectory(at: AppPaths.working, includingPropertiesForKeys: nil)) ?? []
        for f in folders where f.lastPathComponent.hasPrefix("Preview-") || (includingDrags && f.lastPathComponent.hasPrefix("Drag-")) {
            try? FileManager.default.removeItem(at: f)
        }
    }

    // MARK: Changes

    func newFolder() {
        let vault = self.vault
        let parent = folder
        Task {
            do {
                let name = VaultImporter.freeName(for: "untitled folder", in: parent, vault: vault)
                let item = try await Task.detached { try vault.createFolder(parent.appending(name)) }.value
                await load()
                selection = [item.path]
                renaming = item.path
            } catch { errorMessage = Self.describe(error) }
        }
    }

    func rename(_ path: VaultPath, to newName: String) {
        renaming = nil
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != path.name else { return }
        let vault = self.vault
        let target = path.parent.appending(trimmed)
        Task {
            do {
                let item = try await Task.detached { try vault.move(path, to: target) }.value
                workingCopies.pathMoved(from: path, to: item.path)
                await load()
                selection = [item.path]
                registerUndo(name: "Rename", moves: [(item.path, path)])
            } catch { errorMessage = Self.describe(error) }
        }
    }

    func move(_ paths: [VaultPath], to destination: VaultPath) {
        let movable = paths.filter { $0.parent != destination && !destination.isInside($0) }
        guard !movable.isEmpty else { return }
        let vault = self.vault
        Task {
            var failures: [String] = []
            var done: [(VaultPath, VaultPath)] = []
            for p in movable {
                do {
                    let item = try await Task.detached { try vault.move(p, to: destination.appending(p.name)) }.value
                    workingCopies.pathMoved(from: p, to: item.path)
                    done.append((item.path, p))
                } catch { failures.append(Self.describe(error)) }
            }
            registerUndo(name: "Move", moves: done)
            await load()
            if let first = failures.first { errorMessage = failures.count == 1 ? first : "\(failures.count) items could not be moved. \(first)" }
            else { message = "Moved \(Format.count(movable.count, "item")) to “\(destination.isRoot ? record.name : destination.name)”." }
        }
    }

    /// Registers moving each item back (`from` is where it is now, `to` where it was). Redo works the same way.
    private func registerUndo(name: String, moves: [(VaultPath, VaultPath)]) {
        guard !moves.isEmpty, let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { session in
            MainActor.assumeIsolated { session.applyMoves(moves, name: name) }
        }
        undoManager.setActionName(name)
    }

    private func applyMoves(_ moves: [(VaultPath, VaultPath)], name: String) {
        let vault = self.vault
        Task {
            var reverse: [(VaultPath, VaultPath)] = []
            for (from, to) in moves {
                do {
                    let item = try await Task.detached { try vault.move(from, to: to) }.value
                    workingCopies.pathMoved(from: from, to: item.path)
                    reverse.append((item.path, from))
                } catch { errorMessage = Self.describe(error) }
            }
            await load()
            selection = Set(reverse.map(\.0).filter { $0.parent == folder })
            registerUndo(name: name, moves: reverse)
        }
    }

    func delete(_ paths: [VaultPath]) {
        guard !paths.isEmpty, job == nil else { return }
        let vault = self.vault
        let job = Job(kind: .deleting, title: "Deleting \(Format.count(paths.count, "item"))")
        self.job = job
        job.task = Task { [weak self] in
            var failures = 0
            for (i, p) in paths.enumerated() {
                if Task.isCancelled { break }
                do { try await offMain { try vault.delete(p, isCancelled: { Task.isCancelled }) } }
                catch VaultError.cancelled { break }
                catch { failures += 1 }
                job.fraction = Double(i + 1) / Double(paths.count)
            }
            guard let self else { return }
            self.job = nil
            self.selection = []
            await self.load()
            if failures > 0 { self.errorMessage = "\(Format.count(failures, "item")) could not be deleted." }
        }
    }

    // MARK: Adding files

    /// Encrypts dropped or chosen files and folders into `destination` with measured progress.
    func importItems(_ urls: [URL], into destination: VaultPath? = nil) {
        guard !urls.isEmpty else { return }
        guard job == nil else { errorMessage = "Wait for the current task to finish, or cancel it."; return }
        let destination = destination ?? folder
        let vault = self.vault
        // Dropping the same items again into the same place resumes an unfinished import.
        var journal = Self.unfinishedJournal(vaultID: vault.header.vaultID, destination: destination, sources: urls)
            ?? ImportJournal(vaultID: vault.header.vaultID, destination: destination, sources: urls)
        let resuming = !journal.completed.isEmpty
        let job = Job(kind: .preparing, title: resuming ? "Resuming" : "Preparing to add files")
        self.job = job
        resumable = nil
        let journalURL = AppPaths.imports.appendingPathComponent("\(journal.id.uuidString).json")
        let relay = ProgressRelay<ImportProgress> { p in
            job.fraction = p.fraction
            job.bytesDone = p.bytesDone
            job.totalBytes = p.totalBytes
            job.detail = "\(p.filesDone.formatted()) of \(Format.count(p.fileCount, "file")) · \(Format.bytes(p.bytesDone)) of \(Format.bytes(p.totalBytes))"
        }
        job.task = Task { [weak self] in
            let accessing = urls.map { $0.startAccessingSecurityScopedResource() }
            defer { for (u, a) in zip(urls, accessing) where a { u.stopAccessingSecurityScopedResource() } }
            do {
                let plan = try await offMain { try VaultImporter.plan(sources: urls, isCancelled: { Task.isCancelled }) }
                job.title = (resuming ? "Resuming: adding " : "Adding ") + Format.count(plan.fileCount, "file")
                job.startedAt = Date()
                job.totalBytes = plan.totalBytes
                let snapshot = journal
                let result = try await offMain { () -> (ImportResult, ImportJournal) in
                    var j = snapshot
                    let r = try VaultImporter.run(plan, into: vault, journal: &j,
                                                  saveJournal: { try? $0.save(to: journalURL) },
                                                  progress: { relay.send($0) },
                                                  isCancelled: { Task.isCancelled })
                    return (r, j)
                }
                journal = result.1
                try? FileManager.default.removeItem(at: journalURL)
                guard let self else { return }
                self.job = nil
                await self.load()
                self.selection = Set(result.0.importedRoots.filter { $0.parent == self.folder })
                let skipped = plan.skipped > 0 ? " \(Format.count(plan.skipped, "item")) could not be added (links or special files)." : ""
                self.message = "Added \(Format.count(result.0.filesImported + result.0.filesSkippedAsDone, "file")) (\(Format.bytes(plan.totalBytes))).\(skipped)"
                self.afterImport(urls, everythingAdded: plan.skipped == 0)
            } catch {
                guard let self else { return }
                self.job = nil
                await self.load()
                if let saved = try? ImportJournal.load(from: journalURL), !saved.completed.isEmpty, !saved.finished {
                    self.resumable = (saved, urls)
                    self.message = "Adding stopped after \(Format.count(saved.completed.count, "file")). Resume to add the rest."
                } else {
                    try? FileManager.default.removeItem(at: journalURL)
                    if (error as? VaultError) != .cancelled { self.errorMessage = Self.describe(error) }
                }
            }
        }
    }

    func resumeImport() {
        guard let r = resumable else { return }
        importItems(r.sources, into: r.journal.destinationPath)
    }

    func discardResumable() {
        guard let r = resumable else { return }
        try? FileManager.default.removeItem(at: AppPaths.imports.appendingPathComponent("\(r.journal.id.uuidString).json"))
        resumable = nil
        message = nil
    }

    static func unfinishedJournal(vaultID: String, destination: VaultPath, sources: [URL]) -> ImportJournal? {
        let files = (try? FileManager.default.contentsOfDirectory(at: AppPaths.imports, includingPropertiesForKeys: nil)) ?? []
        let wanted = Set(sources.map(\.path))
        for f in files where f.pathExtension == "json" {
            guard let j = try? ImportJournal.load(from: f) else { continue }
            if j.vaultID == vaultID, !j.finished, j.destinationPath == destination, Set(j.sourcePaths) == wanted { return j }
        }
        return nil
    }

    private func afterImport(_ urls: [URL], everythingAdded: Bool) {
        // Never offer to remove originals when part of them is not in the vault.
        guard everythingAdded else { return }
        switch settings.afterImport {
        case .keep: break
        case .ask: trashPrompt = urls
        case .trash: moveOriginalsToTrash(urls)
        }
    }

    /// Moves the originals to the Trash (not a "secure delete": on an SSD that cannot be promised).
    func moveOriginalsToTrash(_ urls: [URL]) {
        trashPrompt = nil
        var failed: [String] = []
        for url in urls {
            let a = url.startAccessingSecurityScopedResource()
            defer { if a { url.stopAccessingSecurityScopedResource() } }
            do { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
            catch { failed.append(url.lastPathComponent) }
        }
        if failed.isEmpty {
            message = "Moved the originals to the Trash. Empty the Trash when you are ready."
        } else {
            errorMessage = "Strongroom could not move \(failed.map { "“\($0)”" }.joined(separator: ", ")) to the Trash. Move them yourself in Finder."
        }
    }

    // MARK: Saving decrypted copies

    /// Decrypts the selection (folders included) into a folder the person chose.
    func export(_ chosen: [VaultItem], to destination: URL) {
        guard job == nil, !chosen.isEmpty else { return }
        let vault = self.vault
        let job = Job(kind: .exporting, title: "Saving decrypted copies")
        self.job = job
        let relay = ProgressRelay<(Int64, Int64)> { done, total in
            job.bytesDone = done
            job.totalBytes = total
            job.fraction = total > 0 ? Double(done) / Double(total) : 0
            job.detail = "\(Format.bytes(done)) of \(Format.bytes(total))"
        }
        job.task = Task { [weak self] in
            let a = destination.startAccessingSecurityScopedResource()
            defer { if a { destination.stopAccessingSecurityScopedResource() } }
            do {
                try await offMain {
                    try Self.exportTree(chosen, vault: vault, to: destination, relay: relay)
                }
                self?.job = nil
                self?.message = "Saved decrypted \(chosen.count == 1 ? "copy of “\(chosen[0].name)”" : "copies of \(chosen.count) items") outside the vault."
            } catch {
                self?.job = nil
                if (error as? VaultError) != .cancelled { self?.errorMessage = Self.describe(error) }
            }
        }
    }

    nonisolated private static func exportTree(_ roots: [VaultItem], vault: EncryptedVault, to destination: URL,
                                               relay: ProgressRelay<(Int64, Int64)>,
                                               isCancelled: @escaping () -> Bool = { Task.isCancelled }) throws {
        var files: [(VaultPath, URL, Int64)] = []
        var folders: [URL] = []
        var used: Set<String> = []
        func walk(_ item: VaultItem, into dir: URL) throws {
            if isCancelled() { throw VaultError.cancelled }
            let target = uniqueURL(dir.appendingPathComponent(item.name), used: &used)
            switch item.kind {
            case .folder:
                folders.append(target)
                for child in try vault.list(item.path).items { try walk(child, into: target) }
            case .file: files.append((item.path, target, item.size))
            case .symlink: break
            }
        }
        for r in roots { try walk(r, into: destination) }
        let total = files.reduce(0) { $0 + $1.2 }
        for f in folders { try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true) }
        var done: Int64 = 0
        for (path, url, size) in files {
            let before = done
            try vault.exportFile(path, to: url, progress: { relay.send((before + $0, total)) }, isCancelled: isCancelled)
            done = before + size
        }
        relay.send((total, total), force: true)
    }

    /// A path that is free on disk and not already chosen for another item (search results can hold the same name
    /// twice, and a vault can hold "a" and "A", which most disks treat as one).
    nonisolated private static func uniqueURL(_ url: URL, used: inout Set<String>) -> URL {
        func take(_ candidate: URL) -> Bool {
            !FileManager.default.fileExists(atPath: candidate.path) && used.insert(candidate.path.lowercased()).inserted
        }
        if take(url) { return url }
        let ext = url.pathExtension, base = url.deletingPathExtension().lastPathComponent
        for n in 2...9999 {
            let candidate = url.deletingLastPathComponent().appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            if take(candidate) { return candidate }
        }
        return url
    }

    /// For dragging items out: decrypts one item to a temporary place and returns it.
    nonisolated func dragCopy(of item: VaultItem) throws -> URL {
        let folder = AppPaths.working.appendingPathComponent("Drag-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let closed = self.closed
        do {
            try Self.exportTree([item], vault: vault, to: folder, relay: ProgressRelay { _ in }, isCancelled: { closed.isSet })
            if closed.isSet { throw VaultError.cancelled }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return folder.appendingPathComponent(item.name)
    }

    // MARK: Integrity

    private(set) var integrityReport: IntegrityReport?
    var showingIntegrity = false

    func checkIntegrity() {
        guard job == nil else { return }
        integrityReport = nil
        showingIntegrity = true
        let vault = self.vault
        let job = Job(kind: .checking, title: "Checking every file in “\(record.name)”")
        self.job = job
        let relay = ProgressRelay<IntegrityProgress> { p in
            job.fraction = p.fraction
            job.bytesDone = p.bytesChecked
            job.totalBytes = p.totalBytes
            job.detail = "\(Format.count(p.filesChecked, "file")) · \(Format.bytes(p.bytesChecked)) of \(Format.bytes(p.totalBytes))"
        }
        job.task = Task { [weak self] in
            do {
                let report = try await offMain {
                    try vault.checkIntegrity(progress: { relay.send($0) }, isCancelled: { Task.isCancelled })
                }
                self?.integrityReport = report
            } catch {
                self?.showingIntegrity = false
            }
            self?.job = nil
        }
    }

    // MARK: Search

    private func scheduleSearch() {
        searchTask?.cancel()
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else {
            searchResults = nil
            isSearching = false
            return
        }
        isSearching = true
        let vault = self.vault
        let scope = folder
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let found = try? await offMain { () -> [VaultItem] in
                var out: [VaultItem] = []
                var queue = [scope]
                while let dir = queue.popLast(), out.count < 2000 {
                    if Task.isCancelled { return out }
                    guard let listing = try? vault.list(dir) else { continue }
                    for item in listing.items {
                        if item.name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil { out.append(item) }
                        if item.isFolder { queue.append(item.path) }
                    }
                }
                return out
            }
            guard !Task.isCancelled, let self, let found else { return }
            self.searchResults = found
            self.isSearching = false
        }
    }

    // MARK: Locking

    /// Saves open working copies, removes every decrypted copy, cancels work and lets go of the keys.
    /// Returns the names of open files whose last changes could not be saved into the vault.
    @discardableResult
    func close() async -> [String] {
        stopWork()
        let unsaved = await workingCopies.finishAll()
        forgetContents()
        return unsaved
    }

    /// At quit and just before sleep: everything `close()` does, synchronously.
    @discardableResult
    func closeNow() -> [String] {
        stopWork()
        let unsaved = workingCopies.finishAllNow()
        forgetContents()
        return unsaved
    }

    private func stopWork() {
        closed.set()
        job?.cancel()
        searchTask?.cancel()
        reloadTask?.cancel()
        watcher?.cancel()
        watcher = nil
    }

    private func forgetContents() {
        previewURL = nil
        cleanPreviews(includingDrags: true)
        items = []
        searchResults = nil
        selection = []
        if accessing { folderURL.stopAccessingSecurityScopedResource(); accessing = false }
    }

    static func describe(_ error: Error) -> String {
        if let v = error as? VaultError { return v.errorDescription ?? "Something went wrong." }
        if let l = error as? LocalizedError, let d = l.errorDescription { return d }
        return "Something went wrong (\((error as NSError).code))."
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
