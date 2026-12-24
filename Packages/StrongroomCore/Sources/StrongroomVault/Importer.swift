import Foundation

/// What an import will copy, measured before it starts so progress is real.
public struct ImportPlan: Sendable {
    public struct Entry: Sendable {
        public let source: URL
        /// Path below the import's destination, starting with the dropped item's own name.
        public let relative: [String]
        public let isFolder: Bool
        public let size: Int64
    }

    public let roots: [URL]
    public let entries: [Entry]
    public let totalBytes: Int64
    public let fileCount: Int
    /// Items that cannot go into a vault (sockets, devices, unreadable files), skipped.
    public let skipped: Int
}

public struct ImportProgress: Sendable, Equatable {
    public var bytesDone: Int64 = 0
    public var totalBytes: Int64 = 0
    public var filesDone = 0
    public var fileCount = 0
    public var currentName = ""
    public var fraction: Double { totalBytes > 0 ? min(1, Double(bytesDone) / Double(totalBytes)) : (fileCount > 0 ? Double(filesDone) / Double(fileCount) : 0) }
}

/// The record of one import, saved as it goes so a cancelled or interrupted import can resume
/// without copying finished files again. Holds paths only, never file contents.
public struct ImportJournal: Codable, Sendable, Identifiable {
    public let id: UUID
    public let vaultID: String
    public let destination: [String]
    public let sourcePaths: [String]
    /// Top-level items and the name each got in the vault (a free name when the original was taken).
    public var rootNames: [String: String] = [:]
    /// Relative paths (joined with "/") of files that are fully in the vault.
    public var completed: Set<String> = []
    public var startedAt = Date()
    public var bytesDone: Int64 = 0
    public var totalBytes: Int64 = 0
    public var finished = false

    public init(vaultID: String, destination: VaultPath, sources: [URL]) {
        id = UUID()
        self.vaultID = vaultID
        self.destination = destination.components
        sourcePaths = sources.map(\.path)
    }

    public var destinationPath: VaultPath { VaultPath(components: destination) }

    public func save(to url: URL) throws {
        let data = try JSONEncoder().encode(self)
        try data.write(to: url, options: .atomic)
    }

    public static func load(from url: URL) throws -> ImportJournal {
        try JSONDecoder().decode(ImportJournal.self, from: Data(contentsOf: url))
    }
}

public struct ImportResult: Sendable {
    public let filesImported: Int
    public let filesSkippedAsDone: Int
    public let bytes: Int64
    /// The top-level items as they are now named in the vault.
    public let importedRoots: [VaultPath]
}

public enum VaultImporter {
    private static let ignoredNames: Set<String> = [".DS_Store", ".localized"]

    /// Walks the dropped files and folders. Symbolic links are skipped (the target is not copied).
    public static func plan(sources: [URL], isCancelled: () -> Bool = { false }) throws -> ImportPlan {
        var entries: [ImportPlan.Entry] = []
        var total: Int64 = 0
        var files = 0
        var skipped = 0
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        // Resolve /var -> /private/var style links so child paths share the root's prefix.
        let resolved = sources.map { $0.resolvingSymlinksInPath() }
        let rootNames = uniqueRootNames(resolved)
        for source in resolved {
            let values = try? source.resourceValues(forKeys: Set(keys))
            let rootName = rootNames[source] ?? source.lastPathComponent
            if values?.isDirectory == true {
                entries.append(.init(source: source, relative: [rootName], isFolder: true, size: 0))
                guard let e = FileManager.default.enumerator(at: source, includingPropertiesForKeys: keys, options: [],
                                                             errorHandler: { _, _ in skipped += 1; return true })
                else { skipped += 1; continue }
                for case let url as URL in e {
                    if isCancelled() { throw VaultError.cancelled }
                    if ignoredNames.contains(url.lastPathComponent) { continue }
                    let v = try? url.resourceValues(forKeys: Set(keys))
                    let childComponents = url.resolvingSymlinksInPath().pathComponents
                    guard childComponents.starts(with: source.pathComponents) else { skipped += 1; continue }
                    let rel = [rootName] + childComponents.dropFirst(source.pathComponents.count)
                    if v?.isSymbolicLink == true { skipped += 1; continue }
                    if v?.isDirectory == true {
                        entries.append(.init(source: url, relative: rel, isFolder: true, size: 0))
                    } else if v?.isRegularFile == true {
                        let size = Int64(v?.fileSize ?? 0)
                        entries.append(.init(source: url, relative: rel, isFolder: false, size: size))
                        total += size
                        files += 1
                    } else {
                        skipped += 1
                    }
                }
            } else if values?.isRegularFile == true {
                let size = Int64(values?.fileSize ?? 0)
                entries.append(.init(source: source, relative: [rootName], isFolder: false, size: size))
                total += size
                files += 1
            } else {
                skipped += 1
            }
        }
        return ImportPlan(roots: sources, entries: entries, totalBytes: total, fileCount: files, skipped: skipped)
    }

    /// Items with the same name dropped together from different folders each get their own name: "Report.pdf",
    /// "Report 2.pdf". Decided by path, so a resumed import gives every item the name it had before.
    private static func uniqueRootNames(_ sources: [URL]) -> [URL: String] {
        var names: [URL: String] = [:]
        var used: Set<String> = []
        for source in sources.sorted(by: { $0.path < $1.path }) where names[source] == nil {
            let original = source.lastPathComponent
            var name = original
            var n = 2
            while used.contains(name.precomposedStringWithCanonicalMapping) {
                name = numbered(original, n)
                n += 1
            }
            used.insert(name.precomposedStringWithCanonicalMapping)
            names[source] = name
        }
        return names
    }

    private static func numbered(_ name: String, _ n: Int) -> String {
        let ext = (name as NSString).pathExtension
        return ext.isEmpty ? "\(name) \(n)" : "\((name as NSString).deletingPathExtension) \(n).\(ext)"
    }

    /// A free name in `folder`: "Report.pdf", then "Report 2.pdf", "Report 3.pdf" and so on.
    /// Names in `taken` are not used either (reserved for other items of the same import).
    public static func freeName(for name: String, in folder: VaultPath, vault: EncryptedVault, taken: Set<String> = []) -> String {
        func isFree(_ candidate: String) -> Bool {
            !taken.contains(candidate.precomposedStringWithCanonicalMapping) && !vault.exists(folder.appending(candidate))
        }
        if isFree(name) { return name }
        for n in 2...10_000 {
            let candidate = numbered(name, n)
            if isFree(candidate) { return candidate }
        }
        return "\(UUID().uuidString.prefix(8)) \(name)"
    }

    /// Copies the plan into the vault. Saves `journal` through `saveJournal` as it goes (at least
    /// every second and on cancel); finished files recorded there are skipped on resume.
    public static func run(_ plan: ImportPlan, into vault: EncryptedVault, journal: inout ImportJournal,
                           saveJournal: (ImportJournal) -> Void,
                           progress: (ImportProgress) -> Void,
                           isCancelled: () -> Bool) throws -> ImportResult {
        let destination = journal.destinationPath
        var p = ImportProgress(bytesDone: 0, totalBytes: plan.totalBytes, filesDone: 0, fileCount: plan.fileCount)
        journal.totalBytes = plan.totalBytes
        var imported = 0, skippedDone = 0
        var bytes: Int64 = 0
        var lastSave = Date()
        var lastReport = Date.distantPast

        // Reserve a name for each top-level item first, and save it, so a resume reuses it.
        var taken = Set(journal.rootNames.values.map(\.precomposedStringWithCanonicalMapping))
        for entry in plan.entries where entry.relative.count == 1 {
            let original = entry.relative[0]
            if journal.rootNames[original] == nil {
                let name = freeName(for: original, in: destination, vault: vault, taken: taken)
                journal.rootNames[original] = name
                taken.insert(name.precomposedStringWithCanonicalMapping)
            }
        }
        saveJournal(journal)

        func target(_ relative: [String]) -> VaultPath {
            var parts = relative
            parts[0] = journal.rootNames[relative[0]] ?? relative[0]
            return VaultPath(components: destination.components + parts)
        }

        do {
            for entry in plan.entries {
                if isCancelled() { throw VaultError.cancelled }
                let key = entry.relative.joined(separator: "/")
                let path = target(entry.relative)
                if entry.isFolder {
                    try vault.createFolders(path)
                    continue
                }
                if journal.completed.contains(key), vault.exists(path) {
                    skippedDone += 1
                    p.filesDone += 1
                    p.bytesDone += entry.size
                    continue
                }
                p.currentName = entry.relative.last ?? ""
                if path.components.count > destination.components.count + 1 { try vault.createFolders(path.parent) }
                let before = p.bytesDone
                // Inside this import's own items an existing file can only be ours from an interrupted run: replace it.
                try vault.importFile(from: entry.source, to: path, replace: true, progress: { done in
                    p.bytesDone = before + done
                    if Date().timeIntervalSince(lastReport) > 0.05 { lastReport = Date(); progress(p) }
                }, isCancelled: isCancelled)
                p.bytesDone = before + entry.size
                p.filesDone += 1
                imported += 1
                bytes += entry.size
                journal.completed.insert(key)
                journal.bytesDone = p.bytesDone
                if Date().timeIntervalSince(lastSave) > 1 { saveJournal(journal); lastSave = Date() }
                // Every finished file is reported; the caller decides how often to redraw.
                progress(p)
            }
        } catch {
            journal.bytesDone = p.bytesDone
            saveJournal(journal)
            throw error
        }
        journal.finished = true
        journal.bytesDone = p.bytesDone
        saveJournal(journal)
        progress(p)
        let roots = plan.entries.filter { $0.relative.count == 1 }.map { target($0.relative) }
        return ImportResult(filesImported: imported, filesSkippedAsDone: skippedDone, bytes: bytes, importedRoots: roots)
    }
}
