import CryptoKit
import Foundation
import StrongroomCrypto

/// Reads and writes `vault.cryptomator` and `masterkey.cryptomator` (Cryptomator vault format 8),
/// implemented from the published specification.
public enum VaultConfiguration {
    public static let configFileName = "vault.cryptomator"
    public static let masterkeyFileName = "masterkey.cryptomator"
    public static let dataFolderName = "d"
    public static let supportedFormat = 8
    public static let defaultShorteningThreshold = 220
    /// scrypt cost as the format's reference writer uses it: N = 2^15, r = 8, p = 1.
    public static let defaultScryptCost: UInt64 = 32768
    public static let defaultScryptBlockSize: UInt32 = 8
    /// The masterkey file's deprecated `version` field, still written and MAC'd for compatibility.
    static let masterkeyFileVersion: UInt32 = 999

    /// What the unsigned configuration says, before any key is involved.
    public struct Header: Sendable, Equatable {
        public let vaultID: String
        public let format: Int
        public let cipherCombo: String
        public let shorteningThreshold: Int
        public let masterkeyFile: String
    }

    /// Whether a folder looks like a vault (has a `vault.cryptomator`).
    public static func isVault(_ folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(configFileName).path)
    }

    /// These files are a few hundred bytes; anything over 1 MB is not one of them.
    private static func readSmallFile(_ url: URL) -> Data? {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 1 << 20 else { return nil }
        return try? Data(contentsOf: url)
    }

    static func readToken(in folder: URL) throws -> HMACJWT {
        let url = folder.appendingPathComponent(configFileName)
        guard let data = readSmallFile(url) else {
            throw FileManager.default.fileExists(atPath: url.path) ? VaultError.damagedConfiguration(configFileName) : VaultError.notAVault
        }
        guard let text = String(data: data, encoding: .utf8), let token = try? HMACJWT(compact: text) else {
            throw VaultError.damagedConfiguration(configFileName)
        }
        return token
    }

    /// Reads the configuration without verifying it, and refuses anything Strongroom does not support.
    public static func readHeader(in folder: URL) throws -> Header {
        try header(from: readToken(in: folder))
    }

    private static func header(from token: HMACJWT) throws -> Header {
        guard let kid = token.header["kid"]?.stringValue else { throw VaultError.damagedConfiguration(configFileName) }
        guard kid.hasPrefix("masterkeyfile:") else { throw VaultError.unsupportedKeyLocation(kid) }
        let keyFile = String(kid.dropFirst("masterkeyfile:".count))
        guard !keyFile.isEmpty, !keyFile.contains("/"), keyFile != "..", keyFile != "." else {
            throw VaultError.damagedConfiguration(configFileName)
        }
        guard let format = token.payload["format"]?.intValue else { throw VaultError.damagedConfiguration(configFileName) }
        guard format == supportedFormat else { throw VaultError.unsupportedFormat(format) }
        let cipher = token.payload["cipherCombo"]?.stringValue ?? ""
        guard cipher == "SIV_GCM" else { throw VaultError.unsupportedCipher(cipher.isEmpty ? "unknown" : cipher) }
        let threshold = token.payload["shorteningThreshold"]?.intValue ?? defaultShorteningThreshold
        let jti = token.payload["jti"]?.stringValue ?? ""
        return Header(vaultID: jti, format: format, cipherCombo: cipher,
                      shorteningThreshold: max(36, threshold), masterkeyFile: keyFile)
    }

    // MARK: Masterkey file

    struct MasterkeyFile: Codable {
        var version: Int
        var scryptSalt: String
        var scryptCostParam: Int
        var scryptBlockSize: Int
        var primaryMasterKey: String
        var hmacMasterKey: String
        var versionMac: String
    }

    static func normalizedPassword(_ password: String) -> [UInt8] {
        Array(password.precomposedStringWithCanonicalMapping.utf8)
    }

    static func makeMasterkeyFile(_ key: Masterkey, password: String, cost: UInt64, blockSize: UInt32) throws -> Data {
        let salt = Bytes.random(16)
        var pw = normalizedPassword(password)
        defer { Bytes.wipe(&pw) }
        var kek = try Scrypt.derive(password: pw, salt: salt, costN: cost, blockSize: blockSize)
        defer { Bytes.wipe(&kek) }
        let wrappedEnc = try key.encryptionKey.withUnsafeBytes { try AESKeyWrap.wrap(Array($0), kek: kek) }
        let wrappedMac = try key.macKey.withUnsafeBytes { try AESKeyWrap.wrap(Array($0), kek: kek) }
        let versionMac = HMAC<SHA256>.authenticationCode(for: Bytes.bigEndian32(masterkeyFileVersion), using: key.macKey)
        let file = MasterkeyFile(version: Int(masterkeyFileVersion),
                                 scryptSalt: Data(salt).base64EncodedString(),
                                 scryptCostParam: Int(cost), scryptBlockSize: Int(blockSize),
                                 primaryMasterKey: Data(wrappedEnc).base64EncodedString(),
                                 hmacMasterKey: Data(wrappedMac).base64EncodedString(),
                                 versionMac: Data(versionMac).base64EncodedString())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        return try encoder.encode(file)
    }

    /// Derives the KEK from the password and unwraps both master keys.
    static func unwrapMasterkey(fileData: Data, password: String) throws -> Masterkey {
        guard let file = try? JSONDecoder().decode(MasterkeyFile.self, from: fileData),
              let salt = Base64.decodeLenient(file.scryptSalt),
              let wrappedEnc = Base64.decodeLenient(file.primaryMasterKey),
              let wrappedMac = Base64.decodeLenient(file.hmacMasterKey),
              file.scryptCostParam > 1, file.scryptBlockSize > 0,
              file.scryptCostParam <= 1 << 22, file.scryptBlockSize <= 64,
              // Nothing here is authenticated yet: cap the memory (128 * N * r) at 4 GB, which still allows
              // every cost up to N = 2^22 with the format's usual r = 8.
              file.scryptCostParam * file.scryptBlockSize <= 1 << 25,
              let version = UInt32(exactly: max(0, file.version))
        else { throw VaultError.damagedConfiguration(masterkeyFileName) }
        var pw = normalizedPassword(password)
        defer { Bytes.wipe(&pw) }
        var kek: [UInt8]
        do {
            kek = try Scrypt.derive(password: pw, salt: salt, costN: UInt64(file.scryptCostParam),
                                    blockSize: UInt32(file.scryptBlockSize))
        } catch { throw VaultError.damagedConfiguration(masterkeyFileName) }
        defer { Bytes.wipe(&kek) }
        var enc: [UInt8], mac: [UInt8]
        do {
            enc = try AESKeyWrap.unwrap(wrappedEnc, kek: kek)
            mac = try AESKeyWrap.unwrap(wrappedMac, kek: kek)
        } catch { throw VaultError.wrongPassword }
        defer { Bytes.wipe(&enc); Bytes.wipe(&mac) }
        guard enc.count == 32, mac.count == 32 else { throw VaultError.damagedConfiguration(masterkeyFileName) }
        let key = try Masterkey(raw: enc + mac)
        if let expected = Base64.decodeLenient(file.versionMac), file.version >= 0 {
            let actual = HMAC<SHA256>.authenticationCode(for: Bytes.bigEndian32(version), using: key.macKey)
            guard Bytes.constantTimeEqual(Array(actual), expected) else { throw VaultError.damagedConfiguration(masterkeyFileName) }
        }
        return key
    }

    // MARK: Create, unlock, change password

    /// Creates a new vault in an empty (or nearly empty) folder and returns its key.
    @discardableResult
    public static func createVault(in folder: URL, password: String,
                                   scryptCost: UInt64 = defaultScryptCost,
                                   scryptBlockSize: UInt32 = defaultScryptBlockSize) throws -> (Masterkey, Header) {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        if !fm.fileExists(atPath: folder.path, isDirectory: &isDir) {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        } else if !isDir.boolValue {
            throw VaultError.notAFolder(folder.lastPathComponent)
        }
        let existing = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        guard existing.allSatisfy({ $0.hasPrefix(".") }) else { throw VaultError.folderNotEmpty }

        let key = Masterkey.generate()
        let vaultID = UUID().uuidString.lowercased()
        let keyFile = try makeMasterkeyFile(key, password: password, cost: scryptCost, blockSize: scryptBlockSize)
        let token = key.withRawBytes { raw in
            HMACJWT.sign(
                header: [("kid", .string("masterkeyfile:\(masterkeyFileName)")), ("typ", .string("JWT")), ("alg", .string("HS256"))],
                payload: [("format", .int(supportedFormat)), ("shorteningThreshold", .int(defaultShorteningThreshold)),
                          ("jti", .string(vaultID)), ("cipherCombo", .string("SIV_GCM"))],
                key: raw)
        }
        do {
            try DurableFile.write(keyFile, to: folder.appendingPathComponent(masterkeyFileName), flushDisk: true)
            try DurableFile.write(Data(token.utf8), to: folder.appendingPathComponent(configFileName), flushDisk: true)
            let header = Header(vaultID: vaultID, format: supportedFormat, cipherCombo: "SIV_GCM",
                                shorteningThreshold: defaultShorteningThreshold, masterkeyFile: masterkeyFileName)
            let vault = EncryptedVault(root: folder, masterkey: key, header: header)
            try vault.initializeRootDirectory()
            return (key, header)
        } catch {
            throw VaultError.wrap(error)
        }
    }

    /// Unlocks with a password: derives the KEK, unwraps the keys and verifies the configuration's signature.
    public static func unlock(_ folder: URL, password: String) throws -> (Masterkey, Header) {
        // The header is taken from the same bytes whose signature is checked below.
        let token = try readToken(in: folder)
        let header = try header(from: token)
        let keyURL = folder.appendingPathComponent(header.masterkeyFile)
        guard let data = readSmallFile(keyURL) else { throw VaultError.damagedConfiguration(header.masterkeyFile) }
        let key = try unwrapMasterkey(fileData: data, password: password)
        try verify(key, token: token)
        return (key, header)
    }

    /// Unlocks with the raw masterkey (Touch ID or a recovery key), checked against the signed configuration.
    public static func unlock(_ folder: URL, masterkey: Masterkey) throws -> Header {
        let token = try readToken(in: folder)
        let header = try header(from: token)
        try verify(masterkey, token: token)
        return header
    }

    static func verify(_ key: Masterkey, folder: URL) throws {
        try verify(key, token: readToken(in: folder))
    }

    private static func verify(_ key: Masterkey, token: HMACJWT) throws {
        let ok = key.withRawBytes { token.verify(key: $0) }
        guard ok else { throw VaultError.configurationSignatureInvalid }
    }

    /// Whether a masterkey (for example from a recovery key) belongs to this vault.
    public static func matches(_ key: Masterkey, folder: URL) -> Bool {
        (try? verify(key, folder: folder)) != nil
    }

    /// Re-wraps the same master keys under a new password, replacing the key file atomically.
    /// No copy wrapped with the old password is kept: if the old password leaked, a backup would undo the change.
    public static func changePassword(_ folder: URL, masterkey: Masterkey, newPassword: String) throws {
        let header = try readHeader(in: folder)
        try verify(masterkey, folder: folder)
        let keyURL = folder.appendingPathComponent(header.masterkeyFile)
        let newFile = try makeMasterkeyFile(masterkey, password: newPassword,
                                            cost: defaultScryptCost, blockSize: defaultScryptBlockSize)
        do {
            // Losing this file loses the vault, so it must be on the disk before it replaces the old one.
            try DurableFile.write(newFile, to: keyURL, flushDisk: true)
        } catch {
            throw VaultError.wrap(error)
        }
    }
}
