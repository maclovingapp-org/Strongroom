import CommonCrypto
import CScrypt
import Foundation

/// scrypt key derivation (RFC 7914), backed by the C implementation in `CScrypt`.
public enum Scrypt {
    public static func derive(password: [UInt8], salt: [UInt8], costN: UInt64, blockSize r: UInt32,
                              parallelism p: UInt32 = 1, length: Int = 32) throws -> [UInt8] {
        var out = [UInt8](repeating: 0, count: length)
        let status = strongroom_scrypt(password, password.count, salt, salt.count, costN, r, p, &out, length)
        guard status == 0 else { throw CryptoError.scryptFailed(status) }
        return out
    }
}

/// AES Key Wrap (RFC 3394) from CommonCrypto.
public enum AESKeyWrap {
    public static func wrap(_ key: [UInt8], kek: [UInt8]) throws -> [UInt8] {
        guard key.count % 8 == 0, key.count >= 16 else { throw CryptoError.invalidInput }
        var outLength = CCSymmetricWrappedSize(CCWrappingAlgorithm(kCCWRAPAES), key.count)
        var out = [UInt8](repeating: 0, count: outLength)
        let status = CCSymmetricKeyWrap(CCWrappingAlgorithm(kCCWRAPAES), CCrfc3394_iv, CCrfc3394_ivLen,
                                        kek, kek.count, key, key.count, &out, &outLength)
        guard status == kCCSuccess else { throw CryptoError.commonCrypto(status) }
        return Array(out[..<outLength])
    }

    /// Throws `authenticationFailed` when the KEK is wrong (the integrity check value does not match).
    public static func unwrap(_ wrapped: [UInt8], kek: [UInt8]) throws -> [UInt8] {
        guard wrapped.count % 8 == 0, wrapped.count >= 24 else { throw CryptoError.invalidInput }
        var outLength = CCSymmetricUnwrappedSize(CCWrappingAlgorithm(kCCWRAPAES), wrapped.count)
        var out = [UInt8](repeating: 0, count: outLength)
        let status = CCSymmetricKeyUnwrap(CCWrappingAlgorithm(kCCWRAPAES), CCrfc3394_iv, CCrfc3394_ivLen,
                                          kek, kek.count, wrapped, wrapped.count, &out, &outLength)
        guard status == kCCSuccess else {
            Bytes.wipe(&out)
            throw CryptoError.authenticationFailed
        }
        return Array(out[..<outLength])
    }
}
