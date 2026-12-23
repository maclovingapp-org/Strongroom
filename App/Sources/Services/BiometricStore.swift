import Foundation
import LocalAuthentication
import Security
import StrongroomCrypto

/// Keeps a vault's masterkey in the data-protection Keychain behind Touch ID (`biometryCurrentSet`:
/// adding or removing a fingerprint invalidates it, and the person types the password again).
/// Only for vaults where the person turned Touch ID on. The key never leaves this Mac.
enum BiometricStore {
    static let service = "com.macloving.strongroom.touchid"

    enum Failure: Error, Equatable {
        case unavailable(String)
        case cancelled
        case notFound
        case failed(OSStatus)
    }

    /// Whether this Mac can use Touch ID now (sensor present, enrolled, not locked out).
    static var availability: (ok: Bool, reason: String?) {
        let context = LAContext()
        var error: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) { return (true, nil) }
        switch LAError.Code(rawValue: error?.code ?? 0) {
        case .biometryNotEnrolled: return (false, "Touch ID has no fingerprints set up. Add one in System Settings › Touch ID & Password.")
        case .biometryLockout: return (false, "Touch ID is locked after too many attempts. Unlock your Mac with its password to reset it.")
        case .biometryNotAvailable: return (false, "This Mac has no Touch ID sensor available.")
        default: return (false, "Touch ID is not available right now.")
        }
    }

    private static func account(_ record: VaultRecord) -> String { "\(record.vaultID)/\(record.id.uuidString)" }

    /// Stores the masterkey for this vault behind Touch ID. Runs off the main thread.
    static func store(_ key: Masterkey, for record: VaultRecord) throws {
        remove(for: record)
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
                                                           .biometryCurrentSet, &error)
        else { throw Failure.unavailable("Touch ID needs a login password on this Mac.") }
        let status = key.withRawBytes { raw -> OSStatus in
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account(record),
                kSecAttrLabel as String: "Strongroom vault key",
                kSecValueData as String: Data(raw),
                kSecAttrAccessControl as String: access,
                kSecUseDataProtectionKeychain as String: true,
            ]
            return SecItemAdd(query as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw describe(status) }
    }

    /// Asks for Touch ID and returns the masterkey. Blocks while the system prompt is up: call off the main actor.
    static func load(for record: VaultRecord, reason: String) throws -> Masterkey {
        let context = LAContext()
        context.localizedReason = reason
        context.localizedCancelTitle = "Use Password"
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account(record),
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationContext as String: context,
            kSecUseDataProtectionKeychain as String: true,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { throw describe(status) }
        var raw = [UInt8](data)
        defer { Bytes.wipe(&raw) }
        return try Masterkey(raw: raw)
    }

    static func remove(for record: VaultRecord) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account(record),
            kSecUseDataProtectionKeychain as String: true,
        ]
        SecItemDelete(query as CFDictionary)
    }

    private static func describe(_ status: OSStatus) -> Failure {
        switch status {
        case errSecUserCanceled, errSecAuthFailed: .cancelled
        case errSecItemNotFound: .notFound
        case errSecMissingEntitlement: .unavailable("This copy of Strongroom is not signed to use the Keychain. Touch ID works in the released app.")
        case errSecNotAvailable, errSecInteractionNotAllowed: .unavailable("Touch ID is not available right now.")
        default: .failed(status)
        }
    }
}
