import Foundation
import Observation
import StrongroomVault

/// A vault Strongroom knows about. Saved as a security-scoped bookmark plus a few preferences.
struct VaultRecord: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    var name: String
    var bookmark: Data
    /// The vault's own ID (`jti` in vault.cryptomator), to recognise it again.
    var vaultID: String
    var touchID: Bool = false
    var addedAt = Date()
    var lastOpened: Date?
    /// The last path seen, for display only ("~/Documents/Taxes").
    var displayPath: String
}

/// Whether a known vault can be opened right now.
enum VaultAvailability: Equatable {
    case available(URL)
    /// The disk or folder is not there (ejected, moved, deleted).
    case missing
    /// The folder is there but no longer looks like a vault.
    case notAVault(URL)
    /// The bookmark no longer grants access; the person picks the folder again.
    case needsAccess
}

/// The list of vaults, kept in an atomic JSON file in the app's container.
@MainActor @Observable
final class VaultLibrary {
    private(set) var records: [VaultRecord] = []
    var loadError: String?
    private let file: URL

    init(file: URL = AppPaths.library) {
        self.file = file
        load()
    }

    private func load() {
        guard let data = try? Data(contentsOf: file) else { return }
        do {
            records = try JSONDecoder().decode([VaultRecord].self, from: data)
        } catch {
            // Never discard a damaged list silently: set it aside and say so.
            let aside = file.deletingLastPathComponent().appendingPathComponent("vaults-damaged-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: file, to: aside)
            loadError = "Strongroom's vault list was damaged and has been set aside. Your vaults are untouched: open them again with Open Vault."
        }
    }

    private func save() {
        AppPaths.ensure(file.deletingLastPathComponent())
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(records).write(to: file, options: .atomic)
    }

    func record(_ id: UUID) -> VaultRecord? { records.first { $0.id == id } }

    /// Adds a vault folder (or returns the existing record for the same vault).
    @discardableResult
    func add(folder: URL, header: VaultConfiguration.Header) throws -> VaultRecord {
        let bookmark = try folder.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        if let i = records.firstIndex(where: { $0.vaultID == header.vaultID && !header.vaultID.isEmpty }) {
            records[i].bookmark = bookmark
            records[i].displayPath = Self.displayPath(folder)
            save()
            return records[i]
        }
        let record = VaultRecord(id: UUID(), name: folder.lastPathComponent, bookmark: bookmark,
                                 vaultID: header.vaultID, displayPath: Self.displayPath(folder))
        records.append(record)
        save()
        return record
    }

    func update(_ record: VaultRecord) {
        guard let i = records.firstIndex(where: { $0.id == record.id }) else { return }
        records[i] = record
        save()
    }

    func remove(_ id: UUID) {
        records.removeAll { $0.id == id }
        save()
    }

    func move(from source: IndexSet, to destination: Int) {
        records.move(fromOffsets: source, toOffset: destination)
        save()
    }

    /// Resolves the bookmark and checks the folder. Refreshes stale bookmarks.
    func availability(of record: VaultRecord) -> VaultAvailability {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: record.bookmark, options: [.withSecurityScope], relativeTo: nil,
                                 bookmarkDataIsStale: &stale)
        else { return .missing }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return .missing }
        guard FileManager.default.isReadableFile(atPath: url.path) else { return .needsAccess }
        guard VaultConfiguration.isVault(url) else { return .notAVault(url) }
        if stale, let fresh = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
            var r = record
            r.bookmark = fresh
            r.displayPath = Self.displayPath(url)
            update(r)
        }
        return .available(url)
    }

    /// A short name for where a vault lives: its disk for external disks, else the folder that holds it.
    static func placeName(_ url: URL) -> String {
        let parts = url.pathComponents
        if parts.count > 2, parts[1] == "Volumes" { return parts[2] }
        return url.deletingLastPathComponent().lastPathComponent
    }

    static func displayPath(_ url: URL) -> String {
        let path = url.path
        // Inside the sandbox, NSHomeDirectory() is the container; the real home is the parent of Library.
        let home = FileManager.default.homeDirectoryForCurrentUser.path
            .replacingOccurrences(of: "/Library/Containers/com.macloving.strongroom/Data", with: "")
        if path.hasPrefix("/Volumes/") {
            return path.dropFirst("/Volumes/".count).split(separator: "/").joined(separator: " › ")
        }
        if path.hasPrefix(home) { return "~" + path.dropFirst(home.count) }
        return path
    }
}
