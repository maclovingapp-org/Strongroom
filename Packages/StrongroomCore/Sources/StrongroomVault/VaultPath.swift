import Foundation

/// A cleartext location inside a vault: a list of names from the root. Names are NFC-normalised.
public struct VaultPath: Hashable, Sendable, Comparable, CustomStringConvertible {
    public let components: [String]

    public static let root = VaultPath(components: [])

    public init(components: [String]) {
        self.components = components.map { $0.precomposedStringWithCanonicalMapping }
    }

    /// For names that are already normalised (parts of an existing path), so long lists do not repeat the work.
    private init(normalized: [String]) { components = normalized }

    /// Parses "/a/b"; empty components are dropped.
    public init(_ string: String) {
        self.init(components: string.split(separator: "/").map(String.init))
    }

    public var isRoot: Bool { components.isEmpty }
    public var name: String { components.last ?? "" }
    public var parent: VaultPath { VaultPath(normalized: Array(components.dropLast())) }
    public var description: String { "/" + components.joined(separator: "/") }

    public func appending(_ name: String) -> VaultPath {
        VaultPath(normalized: components + [name.precomposedStringWithCanonicalMapping])
    }

    /// Whether `self` is `other` or lies inside it.
    public func isInside(_ other: VaultPath) -> Bool {
        components.count >= other.components.count && Array(components.prefix(other.components.count)) == other.components
    }

    /// `self` with the prefix `from` swapped for `to` (for moved folders).
    public func replacingPrefix(_ from: VaultPath, with to: VaultPath) -> VaultPath {
        guard isInside(from) else { return self }
        return VaultPath(components: to.components + components.dropFirst(from.components.count))
    }

    public static func < (a: VaultPath, b: VaultPath) -> Bool { a.description < b.description }
}

extension VaultPath: Codable {
    public init(from decoder: Decoder) throws { self.init(components: try decoder.singleValueContainer().decode([String].self)) }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(components)
    }
}

extension VaultPath {

    /// Checks a single cleartext name. Separators, control characters and "." / ".." are refused.
    public static func validate(_ name: String) throws -> String {
        let n = name.precomposedStringWithCanonicalMapping
        guard !n.isEmpty, n != ".", n != "..", !n.contains("/"), !n.contains("\0"),
              !n.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }),
              n.utf8.count <= 1024
        else { throw VaultError.invalidName(name) }
        return n
    }
}

public enum VaultItemKind: String, Sendable, Hashable, Codable { case file, folder, symlink }

/// One entry of a vault folder, with cleartext name and size.
public struct VaultItem: Sendable, Hashable, Identifiable {
    public let path: VaultPath
    public let kind: VaultItemKind
    /// Cleartext size for files; 0 for folders and links.
    public let size: Int64
    public let modified: Date?

    public var id: VaultPath { path }
    public var name: String { path.name }
    public var isFolder: Bool { kind == .folder }

    public init(path: VaultPath, kind: VaultItemKind, size: Int64, modified: Date?) {
        self.path = path
        self.kind = kind
        self.size = size
        self.modified = modified
    }
}

public struct VaultListing: Sendable {
    public let items: [VaultItem]
    /// Entries whose encrypted name could not be read (damaged or from another vault).
    public let unreadableCount: Int
}
