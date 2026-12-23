import CommonCrypto
import Foundation

public enum CryptoError: Error, Equatable, Sendable {
    case invalidKeyLength
    case authenticationFailed
    case invalidInput
    case commonCrypto(Int32)
    case scryptFailed(Int32)
}

/// One AES block cipher in ECB mode, for CMAC. Owns a CommonCrypto cryptor; not shared across threads.
final class AESBlockCipher {
    private var cryptor: CCCryptorRef?

    init(key: UnsafeRawBufferPointer) throws {
        guard [16, 24, 32].contains(key.count) else { throw CryptoError.invalidKeyLength }
        var ref: CCCryptorRef?
        let status = CCCryptorCreate(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode),
                                     key.baseAddress, key.count, nil, &ref)
        guard status == kCCSuccess, let ref else { throw CryptoError.commonCrypto(status) }
        cryptor = ref
    }

    deinit { if let cryptor { CCCryptorRelease(cryptor) } }

    func encrypt(_ block: [UInt8]) -> [UInt8] {
        precondition(block.count == 16)
        var out = [UInt8](repeating: 0, count: 16)
        var moved = 0
        let status = CCCryptorUpdate(cryptor, block, 16, &out, 16, &moved)
        precondition(status == kCCSuccess && moved == 16, "AES block encryption failed")
        return out
    }
}

/// AES-CMAC (RFC 4493).
struct CMAC {
    private let cipher: AESBlockCipher
    private let k1: [UInt8]
    private let k2: [UInt8]

    init(key: UnsafeRawBufferPointer) throws {
        cipher = try AESBlockCipher(key: key)
        let l = cipher.encrypt([UInt8](repeating: 0, count: 16))
        k1 = CMAC.dbl(l)
        k2 = CMAC.dbl(k1)
    }

    /// Doubling in GF(2^128), as RFC 5297 and RFC 4493 define it.
    static func dbl(_ block: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 16)
        var carry: UInt8 = 0
        for i in stride(from: 15, through: 0, by: -1) {
            out[i] = (block[i] << 1) | carry
            carry = block[i] >> 7
        }
        if carry == 1 { out[15] ^= 0x87 }
        return out
    }

    func mac(_ message: [UInt8]) -> [UInt8] {
        let n = max(1, (message.count + 15) / 16)
        let lastComplete = !message.isEmpty && message.count % 16 == 0
        var x = [UInt8](repeating: 0, count: 16)
        for i in 0..<(n - 1) {
            for j in 0..<16 { x[j] ^= message[i * 16 + j] }
            x = cipher.encrypt(x)
        }
        var last = [UInt8](repeating: 0, count: 16)
        let start = (n - 1) * 16
        if lastComplete {
            for j in 0..<16 { last[j] = message[start + j] ^ k1[j] }
        } else {
            let remaining = message.count - start
            for j in 0..<remaining { last[j] = message[start + j] }
            last[remaining] = 0x80
            for j in 0..<16 { last[j] ^= k2[j] }
        }
        for j in 0..<16 { x[j] ^= last[j] }
        return cipher.encrypt(x)
    }
}

/// Deterministic authenticated encryption, AES-SIV (RFC 5297), with AES-CMAC and AES-CTR from CommonCrypto.
///
/// The vault format calls it as `aesSiv(plaintext, associatedData, encryptionKey, macKey)`: the S2V/CMAC
/// half of the RFC key is the MAC master key and the CTR half is the encryption master key, so the RFC's
/// combined key is `macKey || encKey`. Output is the 16-byte synthetic IV followed by the ciphertext.
public struct AESSIV {
    private let cmac: CMAC
    private let ctrKey: [UInt8]

    /// `macKey` is the RFC's K1 (S2V), `ctrKey` its K2 (CTR). Both 32 bytes for AES-256-SIV.
    public init(macKey: UnsafeRawBufferPointer, ctrKey: UnsafeRawBufferPointer) throws {
        guard macKey.count == ctrKey.count, [16, 24, 32].contains(macKey.count) else { throw CryptoError.invalidKeyLength }
        cmac = try CMAC(key: macKey)
        self.ctrKey = [UInt8](ctrKey)
    }

    /// RFC form: one key, first half for S2V, second half for CTR.
    public init(rfcKey: [UInt8]) throws {
        guard rfcKey.count % 2 == 0 else { throw CryptoError.invalidKeyLength }
        let half = rfcKey.count / 2
        let k1 = Array(rfcKey[..<half]), k2 = Array(rfcKey[half...])
        try self = k1.withUnsafeBytes { a in try k2.withUnsafeBytes { b in try AESSIV(macKey: a, ctrKey: b) } }
    }

    private func s2v(_ associatedData: [[UInt8]], _ plaintext: [UInt8]) -> [UInt8] {
        var d = cmac.mac([UInt8](repeating: 0, count: 16))
        for component in associatedData {
            let m = cmac.mac(component)
            d = CMAC.dbl(d)
            for j in 0..<16 { d[j] ^= m[j] }
        }
        var t: [UInt8]
        if plaintext.count >= 16 {
            t = plaintext
            let offset = plaintext.count - 16
            for j in 0..<16 { t[offset + j] ^= d[j] }
        } else {
            t = CMAC.dbl(d)
            var padded = plaintext
            padded.append(0x80)
            while padded.count < 16 { padded.append(0) }
            for j in 0..<16 { t[j] ^= padded[j] }
        }
        return cmac.mac(t)
    }

    private func ctr(_ iv: [UInt8], _ input: [UInt8]) throws -> [UInt8] {
        guard !input.isEmpty else { return [] }
        var q = iv
        q[8] &= 0x7f
        q[12] &= 0x7f
        var cryptor: CCCryptorRef?
        var status = ctrKey.withUnsafeBytes { key in
            CCCryptorCreateWithMode(CCOperation(kCCEncrypt), CCMode(kCCModeCTR), CCAlgorithm(kCCAlgorithmAES),
                                    CCPadding(ccNoPadding), q, key.baseAddress, key.count, nil, 0, 0,
                                    CCModeOptions(kCCModeOptionCTR_BE), &cryptor)
        }
        guard status == kCCSuccess, let cryptor else { throw CryptoError.commonCrypto(status) }
        defer { CCCryptorRelease(cryptor) }
        var out = [UInt8](repeating: 0, count: input.count)
        var moved = 0
        status = CCCryptorUpdate(cryptor, input, input.count, &out, out.count, &moved)
        guard status == kCCSuccess, moved == input.count else { throw CryptoError.commonCrypto(status) }
        return out
    }

    public func seal(_ plaintext: [UInt8], associatedData: [[UInt8]] = []) throws -> [UInt8] {
        let v = s2v(associatedData, plaintext)
        return v + (try ctr(v, plaintext))
    }

    public func open(_ sealed: [UInt8], associatedData: [[UInt8]] = []) throws -> [UInt8] {
        guard sealed.count >= 16 else { throw CryptoError.authenticationFailed }
        let v = Array(sealed[..<16])
        let plaintext = try ctr(v, Array(sealed[16...]))
        let check = s2v(associatedData, plaintext)
        guard Bytes.constantTimeEqual(check, v) else { throw CryptoError.authenticationFailed }
        return plaintext
    }
}
