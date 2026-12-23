import CryptoKit
import Foundation

/// A vault's two 256-bit master keys. Held as CryptoKit `SymmetricKey`s, whose storage CryptoKit zeroes
/// when the last reference goes away; Strongroom drops every reference at lock. Never logged or printed.
public struct Masterkey: Sendable {
    public let encryptionKey: SymmetricKey
    public let macKey: SymmetricKey

    public init(encryptionKey: SymmetricKey, macKey: SymmetricKey) {
        precondition(encryptionKey.bitCount == 256 && macKey.bitCount == 256)
        self.encryptionKey = encryptionKey
        self.macKey = macKey
    }

    /// From the 64-byte raw form: encryption key first, then the MAC key (as the format specifies).
    public init(raw: [UInt8]) throws {
        guard raw.count == 64 else { throw CryptoError.invalidKeyLength }
        self.init(encryptionKey: SymmetricKey(data: raw[0..<32]), macKey: SymmetricKey(data: raw[32..<64]))
    }

    public static func generate() -> Masterkey {
        var raw = Bytes.random(64)
        defer { Bytes.wipe(&raw) }
        return try! Masterkey(raw: raw)
    }

    /// The 64-byte raw form, passed to `body` and wiped afterwards.
    public func withRawBytes<R>(_ body: ([UInt8]) throws -> R) rethrows -> R {
        var raw = [UInt8](repeating: 0, count: 64)
        encryptionKey.withUnsafeBytes { raw.replaceSubrange(0..<32, with: $0) }
        macKey.withUnsafeBytes { raw.replaceSubrange(32..<64, with: $0) }
        defer { Bytes.wipe(&raw) }
        return try body(raw)
    }

    /// AES-SIV with this masterkey: S2V under the MAC key, CTR under the encryption key.
    public func siv() throws -> AESSIV {
        try macKey.withUnsafeBytes { mac in
            try encryptionKey.withUnsafeBytes { enc in try AESSIV(macKey: mac, ctrKey: enc) }
        }
    }
}
