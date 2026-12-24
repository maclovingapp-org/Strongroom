import CryptoKit
import Foundation
import StrongroomCrypto

/// An unlocked vault, with a file-system-like interface over its cleartext view:
/// list, stat, read (whole or by range), write, create folder, move and delete.
///
/// Layout (vault format 8): every folder has a random ID; its children live in
/// `d/<first 2>/<next 30>` of `Base32(SHA1(AES-SIV(dirID)))`. Each child is named
/// `Base64url(AES-SIV(name, parentDirID)).c9r`; folders are `.c9r` directories holding `dir.c9r`
/// (their ID), and names over the threshold are stored as `Base64url(SHA1(name)).c9s` directories
/// with `name.c9s` plus `contents.c9r`, `dir.c9r` or `symlink.c9r`.
///
/// Thread-safe: the file system is the only state, apart from a locked cache of folder IDs.
/// Writes go to a temporary file in the same folder and are renamed into place.
public final class EncryptedVault: @unchecked Sendable {
    public let root: URL
    public let header: VaultConfiguration.Header
    /// The unlocked key (for Touch ID and password changes). Never logged.
    public let masterkey: Masterkey

    private let lock = NSLock()
    private var folderCache: [VaultPath: String] = [:]
    private let fm = FileManager.default

    static let dirFile = "dir.c9r"
    static let symlinkFile = "symlink.c9r"
    static let contentsFile = "contents.c9r"
    static let nameFile = "name.c9s"
    static let dirIDBackupFile = "dirid.c9r"
    static let tempPrefix = ".strongroom-"

    public init(root: URL, masterkey: Masterkey, header: VaultConfiguration.Header) {
        self.root = root
        self.masterkey = masterkey
        self.header = header
    }

    // MARK: Names and folder IDs

    /// `d/XX/YYYYYYYYYYYYYYYYYYYYYYYYYYYYYY` for a folder ID.
    public func contentFolder(forDirID dirID: String) throws -> URL {
        let sealed = try masterkey.siv().seal(Array(dirID.utf8))
        let hash = Base32.encode(Array(Insecure.SHA1.hash(data: sealed)))
        let a = String(hash.prefix(2)), b = String(hash.dropFirst(2).prefix(30))
        return root.appendingPathComponent(VaultConfiguration.dataFolderName, isDirectory: true)
            .appendingPathComponent(a, isDirectory: true).appendingPathComponent(b, isDirectory: true)
    }

    /// The encrypted name with its `.c9r` extension.
    func encryptName(_ name: String, parentDirID: String, siv: AESSIV? = nil) throws -> String {
        let s = try siv ?? masterkey.siv()
        let sealed = try s.seal(Array(name.precomposedStringWithCanonicalMapping.utf8), associatedData: [Array(parentDirID.utf8)])
        return Base64.urlEncoded(sealed) + ".c9r"
    }

    /// Decrypts a name given with or without `.c9r`.
    func decryptName(_ encrypted: String, parentDirID: String, siv: AESSIV? = nil) throws -> String {
        let core = encrypted.hasSuffix(".c9r") ? String(encrypted.dropLast(4)) : encrypted
        guard let bytes = Base64.urlDecodedStrict(core) else { throw VaultError.damagedName }
        let s = try siv ?? masterkey.siv()
        guard let clear = try? s.open(bytes, associatedData: [Array(parentDirID.utf8)]),
              let name = String(bytes: clear, encoding: .utf8)
        else { throw VaultError.damagedName }
        return name
    }

    /// Where a child with this encrypted name is stored: the `.c9r` entry, or a `.c9s` folder when long.
    func entryLocation(for encryptedName: String, in folder: URL) -> (url: URL, shortened: Bool) {
        if encryptedName.count > header.shorteningThreshold {
            let hash = Insecure.SHA1.hash(data: Data(encryptedName.utf8))
            return (folder.appendingPathComponent(Base64.urlEncoded(Array(hash)) + ".c9s"), true)
        }
        return (folder.appendingPathComponent(encryptedName), false)
    }

    func readDirID(at url: URL) throws -> String {
        guard let data = try? Data(contentsOf: url), data.count <= 64,
              // An empty ID is the root's: in a folder's file it means the file was damaged (a power cut, a
              // half-finished sync). Accepting it would show, and delete, the whole vault as this folder.
              let id = String(data: data, encoding: .utf8), !id.isEmpty, id.count <= 36
        else { throw VaultError.damagedName }
        return id
    }

    /// A child's stored entry, kind and (for folders) ID.
    struct Node {
        let entry: URL
        let shortened: Bool
        let encryptedName: String
        let kind: VaultItemKind
        var payload: URL {
            switch kind {
            case .file: shortened ? entry.appendingPathComponent(EncryptedVault.contentsFile) : entry
            case .folder: entry.appendingPathComponent(EncryptedVault.dirFile)
            case .symlink: entry.appendingPathComponent(EncryptedVault.symlinkFile)
            }
        }
    }

    func kindOf(entry: URL, shortened: Bool) -> VaultItemKind? {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: entry.path, isDirectory: &isDir) else { return nil }
        if !isDir.boolValue { return shortened ? nil : .file }
        if fm.fileExists(atPath: entry.appendingPathComponent(Self.dirFile).path) { return .folder }
        if fm.fileExists(atPath: entry.appendingPathComponent(Self.symlinkFile).path) { return .symlink }
        if shortened, fm.fileExists(atPath: entry.appendingPathComponent(Self.contentsFile).path) { return .file }
        return nil
    }

    /// The folder ID for a cleartext folder path, walking from the root and caching what it finds.
    public func folderID(for path: VaultPath) throws -> String {
        if path.isRoot { return "" }
        lock.lock()
        if let cached = folderCache[path] { lock.unlock(); return cached }
        lock.unlock()
        let parentID = try folderID(for: path.parent)
        guard let node = try node(named: path.name, inFolderID: parentID) else { throw VaultError.notFound(path.name) }
        guard node.kind == .folder else { throw VaultError.notAFolder(path.name) }
        let id = try readDirID(at: node.payload)
        // Folder IDs are not authenticated: a copied one can make a folder contain one of its own parents.
        guard try !ancestorIDs(of: path).contains(id) else { throw VaultError.damagedName }
        lock.lock(); folderCache[path] = id; lock.unlock()
        return id
    }

    /// The IDs of every folder above `path`, the root's included.
    private func ancestorIDs(of path: VaultPath) throws -> Set<String> {
        var ids: Set<String> = []
        var folder = path
        while !folder.isRoot {
            folder = folder.parent
            ids.insert(try folderID(for: folder))
        }
        return ids
    }

    func forgetFolders(under path: VaultPath) {
        lock.lock()
        folderCache = folderCache.filter { !$0.key.isInside(path) }
        lock.unlock()
    }

    func node(named name: String, inFolderID parentID: String) throws -> Node? {
        let folder = try contentFolder(forDirID: parentID)
        let encrypted = try encryptName(name, parentDirID: parentID)
        let (entry, shortened) = entryLocation(for: encrypted, in: folder)
        guard let kind = kindOf(entry: entry, shortened: shortened) else { return nil }
        return Node(entry: entry, shortened: shortened, encryptedName: encrypted, kind: kind)
    }

    func node(at path: VaultPath) throws -> Node {
        guard !path.isRoot else { throw VaultError.invalidName("/") }
        let parentID = try folderID(for: path.parent)
        guard let node = try node(named: path.name, inFolderID: parentID) else { throw VaultError.notFound(path.name) }
        return node
    }

    // MARK: Reading

    public func exists(_ path: VaultPath) -> Bool {
        path.isRoot || ((try? node(at: path)) != nil)
    }

    public func list(_ path: VaultPath) throws -> VaultListing {
        let dirID = try folderID(for: path)
        let folder = try contentFolder(forDirID: dirID)
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        let entries: [URL]
        do {
            entries = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [])
        } catch {
            if !fm.fileExists(atPath: folder.path) { throw VaultError.missingFolderData(path.isRoot ? "/" : path.name) }
            throw VaultError.wrap(error)
        }
        // Decrypt names in parallel slices; each slice has its own AES-SIV instance.
        let slices = max(1, min(8, entries.count / 256))
        let per = (entries.count + slices - 1) / max(slices, 1)
        let results = Slots<[VaultItem]>(count: slices, initial: [])
        let unreadable = Slots<Int>(count: slices, initial: 0)
        DispatchQueue.concurrentPerform(iterations: slices) { s in
            guard let siv = try? masterkey.siv() else { return }
            let lower = s * per, upper = min(entries.count, lower + per)
            guard lower < upper else { return }
            var items: [VaultItem] = []
            var bad = 0
            for url in entries[lower..<upper] {
                switch describe(entry: url, parentID: dirID, parentPath: path, siv: siv) {
                case .item(let item): items.append(item)
                case .unreadable: bad += 1
                case .ignored: break
                }
            }
            results[s] = items
            unreadable[s] = bad
        }
        var all: [VaultItem] = []
        var bad = 0
        for s in 0..<slices { all.append(contentsOf: results[s]); bad += unreadable[s] }
        return VaultListing(items: all, unreadableCount: bad)
    }

    enum Described { case item(VaultItem), unreadable, ignored }

    private func describe(entry url: URL, parentID: String, parentPath: VaultPath, siv: AESSIV) -> Described {
        let fileName = url.lastPathComponent
        let shortened: Bool
        let encryptedName: String
        if fileName.hasSuffix(".c9r") {
            if fileName == Self.dirIDBackupFile { return .ignored }
            shortened = false
            encryptedName = fileName
        } else if fileName.hasSuffix(".c9s") {
            shortened = true
            guard let data = try? Data(contentsOf: url.appendingPathComponent(Self.nameFile)),
                  let name = String(data: data, encoding: .utf8) else { return .unreadable }
            encryptedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            return .ignored
        }
        // The listing already fetched what kind of entry this is: plain files need no further look at the disk.
        let isPlainFile = !shortened && (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
        guard let name = try? decryptName(encryptedName, parentDirID: parentID, siv: siv),
              (try? VaultPath.validate(name)) != nil,
              let kind = isPlainFile ? .file : kindOf(entry: url, shortened: shortened)
        else { return .unreadable }
        let payload = Node(entry: url, shortened: shortened, encryptedName: encryptedName, kind: kind).payload
        let values = try? (kind == .file ? payload : url).resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        var size: Int64 = 0
        if kind == .file {
            size = ContentCryptor.cleartextSize(ciphertextSize: Int64(values?.fileSize ?? 0)) ?? 0
        }
        return .item(VaultItem(path: parentPath.appending(name), kind: kind, size: size, modified: values?.contentModificationDate))
    }

    public func item(at path: VaultPath) throws -> VaultItem {
        if path.isRoot { return VaultItem(path: .root, kind: .folder, size: 0, modified: nil) }
        let n = try node(at: path)
        let values = try? (n.kind == .file ? n.payload : n.entry).resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = n.kind == .file ? (ContentCryptor.cleartextSize(ciphertextSize: Int64(values?.fileSize ?? 0)) ?? 0) : 0
        return VaultItem(path: path, kind: n.kind, size: size, modified: values?.contentModificationDate)
    }

    /// The encrypted file behind a cleartext file path (for watching and integrity reports).
    public func ciphertextURL(of path: VaultPath) throws -> URL {
        let n = try node(at: path)
        guard n.kind == .file else { throw VaultError.notAFile(path.name) }
        return n.payload
    }

    public func reader(for path: VaultPath) throws -> VaultFileReader {
        let n = try node(at: path)
        guard n.kind == .file else { throw VaultError.notAFile(path.name) }
        return try VaultFileReader(url: n.payload, masterkey: masterkey, name: path.name)
    }

    /// Decrypts a file to `destination` (written to a temporary name first, then moved into place).
    public func exportFile(_ path: VaultPath, to destination: URL,
                           progress: (Int64) -> Void = { _ in }, isCancelled: () -> Bool = { false }) throws {
        let n = try node(at: path)
        guard n.kind == .file else { throw VaultError.notAFile(path.name) }
        let temp = destination.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).part")
        do {
            let input = try FileHandle(forReadingFrom: n.payload)
            defer { try? input.close() }
            guard fm.createFile(atPath: temp.path, contents: nil) else { throw VaultError.io("Could not write the decrypted copy.") }
            let output = try FileHandle(forWritingTo: temp)
            do {
                try ContentCryptor.decrypt(source: input, destination: output, masterkey: masterkey, name: path.name,
                                           progress: progress, isCancelled: isCancelled)
                try output.synchronize()
                try output.close()
            } catch {
                try? output.close()
                throw error
            }
            if fm.fileExists(atPath: destination.path) {
                _ = try fm.replaceItemAt(destination, withItemAt: temp)
            } else {
                try fm.moveItem(at: temp, to: destination)
            }
        } catch {
            try? fm.removeItem(at: temp)
            throw VaultError.wrap(error)
        }
    }

    /// The decrypted bytes of a small file (link targets, tests). Use streams for anything large.
    public func readData(_ path: VaultPath) throws -> Data {
        let r = try reader(for: path)
        return try r.read(offset: 0, length: Int(r.cleartextSize))
    }

    /// A link's target, as stored.
    public func symlinkTarget(_ path: VaultPath) throws -> String {
        let n = try node(at: path)
        guard n.kind == .symlink else { throw VaultError.notAFile(path.name) }
        let r = try VaultFileReader(url: n.payload, masterkey: masterkey, name: path.name)
        let data = try r.read(offset: 0, length: Int(r.cleartextSize))
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Writing

    /// Sets up the root folder's content directory and ID backup in a new vault.
    func initializeRootDirectory() throws {
        let folder = try contentFolder(forDirID: "")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        try writeEncrypted(Data(), to: folder.appendingPathComponent(Self.dirIDBackupFile))
    }

    /// Encrypts in-memory data to a ciphertext file, atomically.
    func writeEncrypted(_ data: Data, to url: URL) throws {
        let temp = url.deletingLastPathComponent().appendingPathComponent(Self.tempPrefix + UUID().uuidString + ".tmp")
        guard fm.createFile(atPath: temp.path, contents: nil) else { throw VaultError.io("Could not write to the vault.") }
        do {
            let out = try FileHandle(forWritingTo: temp)
            let header = ContentCryptor.newHeader()
            try out.write(contentsOf: ContentCryptor.encryptHeader(header, masterkey: masterkey))
            var index: UInt64 = 0
            var offset = data.startIndex
            while offset < data.endIndex {
                let end = min(offset + ContentCryptor.cleartextChunkSize, data.endIndex)
                try out.write(contentsOf: ContentCryptor.encryptChunk(data[offset..<end], index: index, header: header))
                index += 1
                offset = end
            }
            try out.close()
            try replace(url, with: temp)
        } catch {
            try? fm.removeItem(at: temp)
            throw error
        }
    }

    /// Atomic rename over the destination (POSIX rename replaces files in one step).
    private func replace(_ destination: URL, with temp: URL) throws {
        if rename(temp.path, destination.path) != 0 {
            throw VaultError.wrap(NSError(domain: NSPOSIXErrorDomain, code: Int(errno)))
        }
    }

    private func writeNameFile(_ encryptedName: String, in c9s: URL) throws {
        try DurableFile.write(Data(encryptedName.utf8), to: c9s.appendingPathComponent(Self.nameFile))
    }

    @discardableResult
    public func createFolder(_ path: VaultPath) throws -> VaultItem {
        let name = try VaultPath.validate(path.name)
        let parentID = try folderID(for: path.parent)
        if try node(named: name, inFolderID: parentID) != nil { throw VaultError.alreadyExists(name) }
        let dirID = UUID().uuidString.lowercased()
        let content = try contentFolder(forDirID: dirID)
        do {
            try fm.createDirectory(at: content, withIntermediateDirectories: true)
            try writeEncrypted(Data(dirID.utf8), to: content.appendingPathComponent(Self.dirIDBackupFile))
            let parentFolder = try contentFolder(forDirID: parentID)
            let encrypted = try encryptName(name, parentDirID: parentID)
            let (entry, shortened) = entryLocation(for: encrypted, in: parentFolder)
            let temp = parentFolder.appendingPathComponent(Self.tempPrefix + UUID().uuidString + ".tmp", isDirectory: true)
            try fm.createDirectory(at: temp, withIntermediateDirectories: false)
            try DurableFile.write(Data(dirID.utf8), to: temp.appendingPathComponent(Self.dirFile))
            if shortened { try writeNameFile(encrypted, in: temp) }
            if rename(temp.path, entry.path) != 0 {
                let code = errno
                try? fm.removeItem(at: temp)
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
            }
        } catch {
            throw VaultError.wrap(error)
        }
        lock.lock(); folderCache[path] = dirID; lock.unlock()
        return VaultItem(path: VaultPath(components: path.parent.components + [name]), kind: .folder, size: 0, modified: Date())
    }

    /// Creates every missing folder along `path`.
    public func createFolders(_ path: VaultPath) throws {
        var current = VaultPath.root
        for component in path.components {
            current = current.appending(component)
            if let existing = try? node(at: current) {
                guard existing.kind == .folder else { throw VaultError.notAFolder(component) }
            } else {
                try createFolder(current)
            }
        }
    }

    /// Encrypts a cleartext file into the vault at `path`, streaming, and replaces it atomically.
    /// Fails with `alreadyExists` unless `replace` is set (and then only over a file).
    @discardableResult
    public func importFile(from source: URL, to path: VaultPath, replace: Bool = false,
                           progress: (Int64) -> Void = { _ in }, isCancelled: () -> Bool = { false }) throws -> VaultItem {
        let name = try VaultPath.validate(path.name)
        let parentID = try folderID(for: path.parent)
        let existing = try node(named: name, inFolderID: parentID)
        if let existing {
            guard replace else { throw VaultError.alreadyExists(name) }
            guard existing.kind == .file else { throw VaultError.notAFile(name) }
        }
        let parentFolder = try contentFolder(forDirID: parentID)
        let encrypted = try encryptName(name, parentDirID: parentID)
        let (entry, shortened) = entryLocation(for: encrypted, in: parentFolder)
        let temp = parentFolder.appendingPathComponent(Self.tempPrefix + UUID().uuidString + ".tmp")
        do {
            let input = try FileHandle(forReadingFrom: source)
            defer { try? input.close() }
            guard fm.createFile(atPath: temp.path, contents: nil) else { throw VaultError.io("Could not write to the vault.") }
            let output = try FileHandle(forWritingTo: temp)
            do {
                try ContentCryptor.encrypt(source: input, destination: output, masterkey: masterkey,
                                           progress: progress, isCancelled: isCancelled)
                try output.synchronize()
                try output.close()
            } catch {
                try? output.close()
                throw error
            }
            if shortened {
                if !fm.fileExists(atPath: entry.path) { try fm.createDirectory(at: entry, withIntermediateDirectories: false) }
                try writeNameFile(encrypted, in: entry)
                try self.replace(entry.appendingPathComponent(Self.contentsFile), with: temp)
            } else {
                try self.replace(entry, with: temp)
            }
        } catch {
            try? fm.removeItem(at: temp)
            throw VaultError.wrap(error)
        }
        return try item(at: VaultPath(components: path.parent.components + [name]))
    }

    /// Writes in-memory data as a vault file (small files and tests).
    @discardableResult
    public func write(_ data: Data, to path: VaultPath, replace: Bool = false) throws -> VaultItem {
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: temp)
        defer { try? fm.removeItem(at: temp) }
        return try importFile(from: temp, to: path, replace: replace)
    }

    /// Moves or renames a file, folder or link. Folder contents stay where they are: only the entry moves.
    @discardableResult
    public func move(_ source: VaultPath, to destination: VaultPath) throws -> VaultItem {
        let newName = try VaultPath.validate(destination.name)
        let destination = VaultPath(components: destination.parent.components + [newName])
        guard source != destination else { return try item(at: source) }
        let from = try node(at: source)
        if from.kind == .folder, destination.isInside(source) {
            throw VaultError.io("A folder cannot be moved into itself.")
        }
        let destParentID = try folderID(for: destination.parent)
        if let clash = try node(named: newName, inFolderID: destParentID), clash.entry != from.entry {
            throw VaultError.alreadyExists(newName)
        }
        let destFolder = try contentFolder(forDirID: destParentID)
        let encrypted = try encryptName(newName, parentDirID: destParentID)
        let (to, toShort) = entryLocation(for: encrypted, in: destFolder)
        do {
            switch (from.shortened, toShort, from.kind) {
            case (false, false, _), (true, true, .folder), (true, true, .symlink):
                try posixRename(from.entry, to)
                if toShort { try writeNameFile(encrypted, in: to) }
            case (true, true, .file):
                try posixRename(from.entry, to)
                try writeNameFile(encrypted, in: to)
            case (false, true, .file):
                try fm.createDirectory(at: to, withIntermediateDirectories: false)
                try writeNameFile(encrypted, in: to)
                try posixRename(from.entry, to.appendingPathComponent(Self.contentsFile))
            case (false, true, _):
                try posixRename(from.entry, to)
                try writeNameFile(encrypted, in: to)
            case (true, false, .file):
                try posixRename(from.entry.appendingPathComponent(Self.contentsFile), to)
                try? fm.removeItem(at: from.entry)
            case (true, false, _):
                try posixRename(from.entry, to)
                try? fm.removeItem(at: to.appendingPathComponent(Self.nameFile))
            }
        } catch {
            throw VaultError.wrap(error)
        }
        if from.kind == .folder {
            let id = try? folderID(for: source)
            forgetFolders(under: source)
            if let id { lock.lock(); folderCache[destination] = id; lock.unlock() }
        }
        return try item(at: destination)
    }

    private func posixRename(_ a: URL, _ b: URL) throws {
        if fm.fileExists(atPath: b.path) { throw VaultError.alreadyExists(b.lastPathComponent) }
        if rename(a.path, b.path) != 0 { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    }

    /// Deletes a file or link, or a folder with everything in it. Cancelling leaves a smaller, undamaged folder.
    public func delete(_ path: VaultPath, isCancelled: () -> Bool = { false }) throws {
        let n = try node(at: path)
        do {
            if n.kind == .folder {
                let dirID = try folderID(for: path)
                var seen = try ancestorIDs(of: path)
                try deleteFolderContents(dirID: dirID, seen: &seen, isCancelled: isCancelled)
                forgetFolders(under: path)
            }
            try fm.removeItem(at: n.entry)
        } catch {
            throw VaultError.wrap(error)
        }
    }

    /// `seen` holds the folders above and those already handled, so a damaged folder ID can neither loop nor
    /// reach outside the folder being deleted through one of its parents.
    private func deleteFolderContents(dirID: String, seen: inout Set<String>, isCancelled: () -> Bool) throws {
        guard seen.insert(dirID).inserted else { return }
        if isCancelled() { throw VaultError.cancelled }
        let content = try contentFolder(forDirID: dirID)
        let entries = (try? fm.contentsOfDirectory(at: content, includingPropertiesForKeys: nil)) ?? []
        for entry in entries where entry.lastPathComponent != Self.dirIDBackupFile {
            if isCancelled() { throw VaultError.cancelled }
            let shortened = entry.lastPathComponent.hasSuffix(".c9s")
            if kindOf(entry: entry, shortened: shortened) == .folder,
               let childID = try? readDirID(at: entry.appendingPathComponent(Self.dirFile)) {
                try deleteFolderContents(dirID: childID, seen: &seen, isCancelled: isCancelled)
            }
            // Entry by entry, so that stopping here never leaves a folder whose contents are gone.
            try fm.removeItem(at: entry)
        }
        if fm.fileExists(atPath: content.path) { try fm.removeItem(at: content) }
        let parent = content.deletingLastPathComponent()
        if (try? fm.contentsOfDirectory(atPath: parent.path))?.isEmpty == true { try? fm.removeItem(at: parent) }
    }

    /// Removes temporary files left by an interrupted write (never touches anything else). Pass an age when
    /// another Mac, or an import started since, may be writing to the vault right now.
    @discardableResult
    public func removeLeftoverTemporaryFiles(olderThan age: TimeInterval = 0) -> Int {
        let data = root.appendingPathComponent(VaultConfiguration.dataFolderName)
        guard let e = fm.enumerator(at: data, includingPropertiesForKeys: nil) else { return 0 }
        let limit = Date().addingTimeInterval(-age)
        var removed = 0
        for case let url as URL in e where url.lastPathComponent.hasPrefix(Self.tempPrefix) {
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey])
            if values?.isDirectory == true { e.skipDescendants() }
            if age > 0, (values?.contentModificationDate ?? .distantFuture) > limit { continue }
            if (try? fm.removeItem(at: url)) != nil { removed += 1 }
        }
        return removed
    }
}
