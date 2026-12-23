import CryptoKit
import Foundation
import StrongroomCrypto

/// File content encryption of vault format 8: a 68-byte header (nonce, the per-file content key sealed
/// with AES-GCM under the encryption master key) followed by 32 KiB cleartext chunks, each sealed with
/// AES-GCM under the content key and bound to its index and the header nonce.
public enum ContentCryptor {
    public static let cleartextChunkSize = 32 * 1024
    public static let chunkOverhead = 12 + 16
    public static let ciphertextChunkSize = cleartextChunkSize + chunkOverhead
    public static let headerSize = 12 + 40 + 16
    /// Chunks handled per batch while streaming: 4 MiB of cleartext, sealed in parallel.
    static let batchChunks = 128

    public struct Header: Sendable {
        public let nonce: [UInt8]
        let contentKey: SymmetricKey
    }

    public static func newHeader() -> Header {
        Header(nonce: Bytes.random(12), contentKey: SymmetricKey(size: .bits256))
    }

    public static func encryptHeader(_ header: Header, masterkey: Masterkey) throws -> Data {
        var payload = [UInt8](repeating: 0xFF, count: 8)
        header.contentKey.withUnsafeBytes { payload.append(contentsOf: $0) }
        defer { Bytes.wipe(&payload) }
        let box = try AES.GCM.seal(payload, using: masterkey.encryptionKey, nonce: AES.GCM.Nonce(data: header.nonce))
        return box.combined!
    }

    public static func decryptHeader(_ data: Data, masterkey: Masterkey) throws -> Header {
        guard data.count == headerSize else { throw CryptoError.authenticationFailed }
        let box = try AES.GCM.SealedBox(combined: data)
        let payload = try AES.GCM.open(box, using: masterkey.encryptionKey)
        guard payload.count == 40 else { throw CryptoError.authenticationFailed }
        return Header(nonce: Array(data.prefix(12)), contentKey: SymmetricKey(data: payload.suffix(32)))
    }

    static func chunkAAD(_ index: UInt64, _ header: Header) -> [UInt8] {
        Bytes.bigEndian64(index) + header.nonce
    }

    public static func encryptChunk(_ cleartext: some DataProtocol, index: UInt64, header: Header) throws -> Data {
        let box = try AES.GCM.seal(cleartext, using: header.contentKey, nonce: AES.GCM.Nonce(),
                                   authenticating: chunkAAD(index, header))
        return box.combined!
    }

    public static func decryptChunk(_ ciphertext: Data, index: UInt64, header: Header) throws -> Data {
        guard ciphertext.count > chunkOverhead || ciphertext.count == chunkOverhead else { throw CryptoError.authenticationFailed }
        let box = try AES.GCM.SealedBox(combined: ciphertext)
        return try AES.GCM.open(box, using: header.contentKey, authenticating: chunkAAD(index, header))
    }

    /// The cleartext size a ciphertext file of this size holds, or nil when the size cannot be valid.
    public static func cleartextSize(ciphertextSize size: Int64) -> Int64? {
        guard size >= Int64(headerSize) else { return nil }
        let body = size - Int64(headerSize)
        let full = body / Int64(ciphertextChunkSize)
        let rest = body % Int64(ciphertextChunkSize)
        if rest > 0 && rest <= Int64(chunkOverhead) { return nil }
        return full * Int64(cleartextChunkSize) + (rest > 0 ? rest - Int64(chunkOverhead) : 0)
    }

    public static func ciphertextSize(cleartextSize size: Int64) -> Int64 {
        let full = size / Int64(cleartextChunkSize)
        let rest = size % Int64(cleartextChunkSize)
        return Int64(headerSize) + full * Int64(ciphertextChunkSize) + (rest > 0 ? rest + Int64(chunkOverhead) : 0)
    }

    // MARK: Streaming

    /// Encrypts `source` into `destination` (created or truncated). Reads 4 MiB at a time and seals the
    /// chunks of each batch in parallel. `progress` gets cleartext bytes done so far.
    public static func encrypt(source: FileHandle, destination: FileHandle, masterkey: Masterkey,
                               progress: (Int64) -> Void = { _ in }, isCancelled: () -> Bool = { false }) throws {
        let header = newHeader()
        try destination.write(contentsOf: encryptHeader(header, masterkey: masterkey))
        var index: UInt64 = 0
        var done: Int64 = 0
        while true {
            if isCancelled() { throw VaultError.cancelled }
            let batch = try autoreleasepool { try source.read(upToCount: cleartextChunkSize * batchChunks) } ?? Data()
            if batch.isEmpty { break }
            let count = (batch.count + cleartextChunkSize - 1) / cleartextChunkSize
            let sealed = try sealBatch(batch, chunkCount: count, firstIndex: index, header: header)
            try destination.write(contentsOf: sealed)
            index += UInt64(count)
            done += Int64(batch.count)
            progress(done)
            if batch.count < cleartextChunkSize * batchChunks { break }
        }
    }

    private static func sealBatch(_ batch: Data, chunkCount: Int, firstIndex: UInt64, header: Header) throws -> Data {
        let results = Slots<Data?>(count: chunkCount, initial: nil)
        let failed = LockedFlag()
        let base = batch.startIndex
        DispatchQueue.concurrentPerform(iterations: chunkCount) { i in
            let start = base + i * cleartextChunkSize
            let end = min(start + cleartextChunkSize, batch.endIndex)
            do { results[i] = try encryptChunk(batch[start..<end], index: firstIndex + UInt64(i), header: header) }
            catch { failed.set() }
        }
        if failed.isSet { throw VaultError.io("Encryption failed.") }
        var out = Data(capacity: batch.count + chunkCount * chunkOverhead)
        for i in 0..<chunkCount { out.append(results[i]!) }
        return out
    }

    /// Decrypts a whole ciphertext file into `destination`. Throws `damagedFile` at the first chunk that
    /// fails authentication (truncation and reordering included).
    public static func decrypt(source: FileHandle, destination: FileHandle?, masterkey: Masterkey, name: String,
                               progress: (Int64) -> Void = { _ in }, isCancelled: () -> Bool = { false }) throws {
        guard let headerData = try source.read(upToCount: headerSize), headerData.count == headerSize,
              let header = try? decryptHeader(headerData, masterkey: masterkey)
        else { throw VaultError.damagedFile(name) }
        var index: UInt64 = 0
        var done: Int64 = 0
        while true {
            if isCancelled() { throw VaultError.cancelled }
            let batch = try autoreleasepool { try source.read(upToCount: ciphertextChunkSize * batchChunks) } ?? Data()
            if batch.isEmpty { break }
            let count = (batch.count + ciphertextChunkSize - 1) / ciphertextChunkSize
            let opened = try openBatch(batch, chunkCount: count, firstIndex: index, header: header, name: name)
            if let destination { try destination.write(contentsOf: opened) }
            index += UInt64(count)
            done += Int64(opened.count)
            progress(done)
            if batch.count < ciphertextChunkSize * batchChunks { break }
        }
    }

    private static func openBatch(_ batch: Data, chunkCount: Int, firstIndex: UInt64, header: Header, name: String) throws -> Data {
        let results = Slots<Data?>(count: chunkCount, initial: nil)
        let failed = LockedFlag()
        let base = batch.startIndex
        DispatchQueue.concurrentPerform(iterations: chunkCount) { i in
            let start = base + i * ciphertextChunkSize
            let end = min(start + ciphertextChunkSize, batch.endIndex)
            do { results[i] = try decryptChunk(Data(batch[start..<end]), index: firstIndex + UInt64(i), header: header) }
            catch { failed.set() }
        }
        if failed.isSet { throw VaultError.damagedFile(name) }
        var out = Data(capacity: chunkCount * cleartextChunkSize)
        for i in 0..<chunkCount { out.append(results[i]!) }
        return out
    }
}

/// A thread-safe one-way flag.
final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.lock(); value = true; lock.unlock() }
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

/// Random-access reads of a vault file's cleartext: decrypts only the chunks a range touches.
public final class VaultFileReader: @unchecked Sendable {
    private let handle: FileHandle
    private let header: ContentCryptor.Header
    private let name: String
    private let lock = NSLock()
    public let cleartextSize: Int64

    init(url: URL, masterkey: Masterkey, name: String) throws {
        handle = try FileHandle(forReadingFrom: url)
        self.name = name
        let size = Int64(try handle.seekToEnd())
        guard let clear = ContentCryptor.cleartextSize(ciphertextSize: size) else {
            try? handle.close()
            throw VaultError.damagedFile(name)
        }
        cleartextSize = clear
        try handle.seek(toOffset: 0)
        guard let h = try handle.read(upToCount: ContentCryptor.headerSize),
              let header = try? ContentCryptor.decryptHeader(h, masterkey: masterkey)
        else { try? handle.close(); throw VaultError.damagedFile(name) }
        self.header = header
    }

    deinit { try? handle.close() }

    /// Up to `length` cleartext bytes from `offset`; fewer at the end of the file.
    public func read(offset: Int64, length: Int) throws -> Data {
        guard offset >= 0, length >= 0 else { throw VaultError.io("Invalid range.") }
        let end = min(cleartextSize, offset + Int64(length))
        guard offset < end else { return Data() }
        let chunkSize = Int64(ContentCryptor.cleartextChunkSize)
        let first = offset / chunkSize, last = (end - 1) / chunkSize
        var out = Data(capacity: Int(end - offset))
        lock.lock(); defer { lock.unlock() }
        for index in first...last {
            try handle.seek(toOffset: UInt64(Int64(ContentCryptor.headerSize) + index * Int64(ContentCryptor.ciphertextChunkSize)))
            guard let chunk = try handle.read(upToCount: ContentCryptor.ciphertextChunkSize),
                  let clear = try? ContentCryptor.decryptChunk(chunk, index: UInt64(index), header: header)
            else { throw VaultError.damagedFile(name) }
            let chunkStart = index * chunkSize
            let from = Int(max(offset, chunkStart) - chunkStart)
            let to = Int(min(end, chunkStart + Int64(clear.count)) - chunkStart)
            if from < to { out.append(clear[clear.startIndex + from..<clear.startIndex + to]) }
        }
        return out
    }
}

/// Fixed slots written by parallel workers, each worker to its own index.
final class Slots<T>: @unchecked Sendable {
    private let pointer: UnsafeMutablePointer<T>
    let count: Int
    init(count: Int, initial: T) {
        self.count = count
        pointer = .allocate(capacity: count)
        pointer.initialize(repeating: initial, count: count)
    }
    deinit {
        pointer.deinitialize(count: count)
        pointer.deallocate()
    }
    subscript(i: Int) -> T {
        get { pointer[i] }
        set { pointer[i] = newValue }
    }
}
