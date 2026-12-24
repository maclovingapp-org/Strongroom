import Foundation
import StrongroomCrypto

/// One problem found by an integrity check.
public struct IntegrityIssue: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable, Hashable {
        /// A file's header or a chunk fails authentication (damaged, truncated or tampered with).
        case damagedFile
        /// An entry whose encrypted name cannot be read.
        case unreadableName
        /// A folder whose ID file is missing or unreadable.
        case unreadableFolder
        /// A folder whose contents directory is missing.
        case missingFolderContents
        /// A temporary file left by an interrupted write.
        case leftoverTemporaryFile
    }

    public let id = UUID()
    public let kind: Kind
    /// The cleartext path where known; for unreadable names, the folder that holds the entry.
    public let path: VaultPath
    /// For unreadable names: the stored (encrypted) entry name, so it can be found on disk.
    public let storedName: String?

    public var summary: String {
        switch kind {
        case .damagedFile: "Damaged file"
        case .unreadableName: "Unreadable name"
        case .unreadableFolder: "Unreadable folder"
        case .missingFolderContents: "Folder contents missing"
        case .leftoverTemporaryFile: "Leftover temporary file"
        }
    }
}

public struct IntegrityProgress: Sendable {
    public var filesChecked = 0
    public var foldersChecked = 0
    public var bytesChecked: Int64 = 0
    public var totalBytes: Int64 = 0
    public var fraction: Double { totalBytes > 0 ? min(1, Double(bytesChecked) / Double(totalBytes)) : 0 }
}

public struct IntegrityReport: Sendable {
    public let progress: IntegrityProgress
    public let issues: [IntegrityIssue]
    public let duration: TimeInterval
    public var isClean: Bool { issues.isEmpty }
}

extension EncryptedVault {
    /// Reads every folder and authenticates every byte of every file. Damage is reported, never repaired,
    /// and one damaged file does not stop the check.
    public func checkIntegrity(progress report: (IntegrityProgress) -> Void = { _ in },
                               isCancelled: () -> Bool = { false }) throws -> IntegrityReport {
        let started = Date()
        let fm = FileManager.default
        var progress = IntegrityProgress()
        var issues: [IntegrityIssue] = []

        // Total ciphertext bytes, for a measured progress bar.
        let data = root.appendingPathComponent(VaultConfiguration.dataFolderName)
        if let e = fm.enumerator(at: data, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) {
            for case let url as URL in e {
                if url.lastPathComponent.hasPrefix(Self.tempPrefix) {
                    issues.append(IntegrityIssue(kind: .leftoverTemporaryFile, path: .root, storedName: url.lastPathComponent))
                    continue
                }
                if let v = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), v.isRegularFile == true {
                    progress.totalBytes += Int64(v.fileSize ?? 0)
                }
            }
        }
        report(progress)

        var queue: [(VaultPath, String)] = [(.root, "")]
        let siv = try masterkey.siv()
        var lastReport = Date()
        var seen: Set<String> = [""]
        while let (path, dirID) = queue.popLast() {
            if isCancelled() { throw VaultError.cancelled }
            let folder = try contentFolder(forDirID: dirID)
            guard let entries = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else {
                issues.append(IntegrityIssue(kind: .missingFolderContents, path: path, storedName: nil))
                continue
            }
            progress.foldersChecked += 1
            for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                if isCancelled() { throw VaultError.cancelled }
                let fileName = entry.lastPathComponent
                if fileName == Self.dirIDBackupFile {
                    progress.bytesChecked += Int64((try? entry.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                    continue
                }
                let shortened = fileName.hasSuffix(".c9s")
                guard shortened || fileName.hasSuffix(".c9r") else { continue }
                var encryptedName = fileName
                if shortened {
                    guard let n = try? String(contentsOf: entry.appendingPathComponent(Self.nameFile), encoding: .utf8) else {
                        issues.append(IntegrityIssue(kind: .unreadableName, path: path, storedName: fileName))
                        continue
                    }
                    encryptedName = n.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                guard let name = try? decryptName(encryptedName, parentDirID: dirID, siv: siv),
                      let kind = kindOf(entry: entry, shortened: shortened)
                else {
                    issues.append(IntegrityIssue(kind: .unreadableName, path: path, storedName: fileName))
                    continue
                }
                let childPath = path.appending(name)
                let node = Node(entry: entry, shortened: shortened, encryptedName: encryptedName, kind: kind)
                switch kind {
                case .folder:
                    // An ID seen before means a damaged or copied ID file: following it could go round for ever.
                    guard let childID = try? readDirID(at: node.payload), seen.insert(childID).inserted else {
                        issues.append(IntegrityIssue(kind: .unreadableFolder, path: childPath, storedName: fileName))
                        continue
                    }
                    queue.append((childPath, childID))
                case .file, .symlink:
                    let size = Int64((try? node.payload.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                    let before = progress.bytesChecked
                    do {
                        let handle = try FileHandle(forReadingFrom: node.payload)
                        defer { try? handle.close() }
                        guard ContentCryptor.cleartextSize(ciphertextSize: size) != nil else { throw VaultError.damagedFile(name) }
                        try ContentCryptor.decrypt(source: handle, destination: nil, masterkey: masterkey, name: name,
                                                   progress: { done in
                                                       progress.bytesChecked = before + done
                                                       if Date().timeIntervalSince(lastReport) > 0.1 {
                                                           lastReport = Date()
                                                           report(progress)
                                                       }
                                                   },
                                                   isCancelled: isCancelled)
                    } catch VaultError.cancelled {
                        throw VaultError.cancelled
                    } catch {
                        issues.append(IntegrityIssue(kind: .damagedFile, path: childPath, storedName: fileName))
                    }
                    progress.bytesChecked = before + size
                    progress.filesChecked += 1
                }
            }
            report(progress)
        }
        progress.bytesChecked = progress.totalBytes
        report(progress)
        return IntegrityReport(progress: progress, issues: issues.sorted { $0.path < $1.path }, duration: Date().timeIntervalSince(started))
    }
}
