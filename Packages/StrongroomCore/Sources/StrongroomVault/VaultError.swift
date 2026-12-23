import Foundation

/// Errors from the vault layer, worded for the person using the app. Never contain keys or file contents.
public enum VaultError: Error, Equatable, Sendable, LocalizedError {
    case notAVault
    case unsupportedFormat(Int)
    case unsupportedCipher(String)
    case unsupportedKeyLocation(String)
    case damagedConfiguration(String)
    case wrongPassword
    case wrongRecoveryKey
    case configurationSignatureInvalid
    case folderNotEmpty
    case notFound(String)
    case alreadyExists(String)
    case invalidName(String)
    case notAFolder(String)
    case notAFile(String)
    case damagedFile(String)
    case damagedName
    case missingFolderData(String)
    case cancelled
    case io(String)

    public var errorDescription: String? {
        switch self {
        case .notAVault: "This folder is not a vault. A vault has a file named vault.cryptomator at its top level."
        case .unsupportedFormat(let v): "This vault uses format \(v). Strongroom opens format 8 vaults and will not change other formats."
        case .unsupportedCipher(let c): "This vault uses the \(c) cipher. Strongroom opens SIV_GCM vaults only."
        case .unsupportedKeyLocation: "This vault's key is managed by Cryptomator Hub. Strongroom opens vaults that use a password."
        case .damagedConfiguration(let file): "The vault's \(file) file is damaged or unreadable."
        case .wrongPassword: "That password does not open this vault."
        case .wrongRecoveryKey: "That recovery key does not belong to this vault."
        case .configurationSignatureInvalid: "The vault configuration does not match its key. The file may have been changed."
        case .folderNotEmpty: "Choose an empty folder for the new vault."
        case .notFound(let name): "“\(name)” is no longer in the vault."
        case .alreadyExists(let name): "An item named “\(name)” already exists here."
        case .invalidName(let name): "“\(name)” cannot be used as a name."
        case .notAFolder(let name): "“\(name)” is not a folder."
        case .notAFile(let name): "“\(name)” is not a file."
        case .damagedFile(let name): "“\(name)” is damaged: its encrypted data does not check out."
        case .damagedName: "An item's encrypted name is damaged."
        case .missingFolderData(let name): "The contents of folder “\(name)” are missing from the vault."
        case .cancelled: "Cancelled."
        case .io(let message): message
        }
    }
}

extension VaultError {
    /// Wraps a Foundation error without leaking full paths into the message.
    static func wrap(_ error: Error) -> VaultError {
        if let v = error as? VaultError { return v }
        if error is CancellationError { return .cancelled }
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain {
            switch ns.code {
            case NSFileNoSuchFileError, NSFileReadNoSuchFileError: return .io("A file in the vault could not be found.")
            case NSFileWriteOutOfSpaceError: return .io("The disk holding the vault is full.")
            case NSFileWriteNoPermissionError, NSFileReadNoPermissionError:
                return .io("Strongroom is not allowed to use this folder. Open the vault again to grant access.")
            case NSFileWriteVolumeReadOnlyError: return .io("The disk holding the vault is read-only.")
            default: break
            }
        }
        if ns.domain == NSPOSIXErrorDomain, ns.code == Int(ENOSPC) { return .io("The disk holding the vault is full.") }
        return .io("The vault could not be read or written (\(ns.domain) \(ns.code)).")
    }
}
