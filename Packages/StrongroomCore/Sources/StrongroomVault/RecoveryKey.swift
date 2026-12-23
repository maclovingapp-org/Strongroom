import CryptoKit
import Foundation
import StrongroomCrypto

/// Strongroom's recovery key: the vault's 64-byte masterkey plus a 2-byte checksum, written in
/// Crockford Base32 (no I, L, O or U) in groups of four. Anyone holding it can open the vault, so it is
/// shown once and never stored by the app. It is checked against the vault's signed configuration
/// before use, so a key from another vault is refused.
///
/// This is Strongroom's own encoding. Cryptomator's recovery key uses a word list; this key is not
/// typed into Cryptomator, but the vault it restores stays a standard vault.
public enum RecoveryKey {
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    public static func encode(_ key: Masterkey) -> String {
        key.withRawBytes { raw in
            let check = Array(SHA256.hash(data: raw).prefix(2))
            let text = base32(raw + check)
            return stride(from: 0, to: text.count, by: 4).map { start -> String in
                let s = text.index(text.startIndex, offsetBy: start)
                let e = text.index(s, offsetBy: min(4, text.count - start))
                return String(text[s..<e])
            }.joined(separator: "-")
        }
    }

    public enum DecodeError: Error, Equatable { case invalidCharacters, wrongLength, checksumMismatch }

    /// Accepts any case, spaces and dashes, and reads I/L as 1 and O as 0.
    public static func decode(_ text: String) throws -> Masterkey {
        var values: [UInt8] = []
        for ch in text.uppercased() {
            if ch == "-" || ch.isWhitespace { continue }
            let c: Character = switch ch { case "I", "L": "1"; case "O": "0"; default: ch }
            guard let v = alphabet.firstIndex(of: c) else { throw DecodeError.invalidCharacters }
            values.append(UInt8(v))
        }
        // 66 bytes = 528 bits = 105.6 characters, so 106 characters.
        guard values.count == 106 else { throw DecodeError.wrongLength }
        var bytes: [UInt8] = []
        var buffer: UInt32 = 0
        var bits = 0
        for v in values {
            buffer = (buffer << 5) | UInt32(v)
            bits += 5
            if bits >= 8 {
                bytes.append(UInt8(truncatingIfNeeded: buffer >> UInt32(bits - 8)))
                bits -= 8
            }
        }
        guard bytes.count == 66 else { throw DecodeError.wrongLength }
        var raw = Array(bytes[0..<64])
        defer { Bytes.wipe(&raw); Bytes.wipe(&bytes) }
        let check = Array(SHA256.hash(data: raw).prefix(2))
        guard Bytes.constantTimeEqual(check, bytes[64..<66]) else { throw DecodeError.checksumMismatch }
        return try Masterkey(raw: raw)
    }

    private static func base32(_ bytes: [UInt8]) -> String {
        var out: [Character] = []
        var buffer: UInt32 = 0
        var bits = 0
        for byte in bytes {
            buffer = (buffer << 8) | UInt32(byte)
            bits += 8
            while bits >= 5 {
                out.append(alphabet[Int((buffer >> UInt32(bits - 5)) & 31)])
                bits -= 5
            }
        }
        if bits > 0 { out.append(alphabet[Int((buffer << UInt32(5 - bits)) & 31)]) }
        return String(out)
    }
}
