import Foundation

/// Atomic writes for the small files a vault cannot be read without (keys, configuration, folder IDs).
/// The bytes reach the disk before the rename, so after a power cut the file is the old one or the new
/// one, never an empty one.
enum DurableFile {
    /// `flushDisk` also empties the drive's own cache: slower, for files that are written rarely.
    static func write(_ data: Data, to url: URL, flushDisk: Bool = false) throws {
        let folder = url.deletingLastPathComponent()
        let temp = folder.appendingPathComponent(EncryptedVault.tempPrefix + UUID().uuidString + ".tmp")
        guard FileManager.default.createFile(atPath: temp.path, contents: nil) else {
            throw VaultError.io("Could not write to the vault.")
        }
        do {
            let handle = try FileHandle(forWritingTo: temp)
            defer { try? handle.close() }
            try handle.write(contentsOf: data)
            // Not every file system supports F_FULLFSYNC (network disks); fsync is the fallback.
            if !flushDisk || fcntl(handle.fileDescriptor, F_FULLFSYNC) != 0 { try handle.synchronize() }
            if rename(temp.path, url.path) != 0 { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
    }
}
