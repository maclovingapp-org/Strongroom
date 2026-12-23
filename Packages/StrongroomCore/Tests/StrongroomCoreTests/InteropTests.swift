import CryptoKit
import Foundation
import Testing
@testable import StrongroomCrypto
@testable import StrongroomVault

/// Compatibility with a vault written by a second, independent implementation of the published
/// format (pycryptomator, MIT licence), which Strongroom's code never used. The official Cryptomator
/// apps are checked by hand (see OWNER-TODO.md).
@Suite struct InteropTests {
    struct Manifest: Decodable {
        struct Entry: Decodable { let size: Int; let sha256: String }
        let password: String
        let files: [String: Entry]
        let folders: [String]
    }

    static var fixtures: URL { Bundle.module.resourceURL!.appendingPathComponent("Fixtures") }

    /// A writable copy of the fixture vault.
    static func copyFixture(_ scratch: Scratch) throws -> URL {
        let target = scratch.url.appendingPathComponent("pyvault")
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("pycryptomator-vault"), to: target)
        return target
    }

    static func manifest() throws -> Manifest {
        try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: fixtures.appendingPathComponent("pycryptomator-manifest.json")))
    }

    @Test func readsEveryFileOfTheIndependentVault() throws {
        let s = Scratch()
        let folder = try Self.copyFixture(s)
        let m = try Self.manifest()
        #expect(throws: VaultError.wrongPassword) { try VaultConfiguration.unlock(folder, password: "nope") }
        let (key, header) = try VaultConfiguration.unlock(folder, password: m.password)
        let vault = EncryptedVault(root: folder, masterkey: key, header: header)
        for (path, entry) in m.files {
            let data = try vault.readData(VaultPath(path))
            #expect(data.count == entry.size, "\(path)")
            #expect(Bytes.hex(SHA256.hash(data: data)) == entry.sha256, "\(path)")
            #expect(try vault.item(at: VaultPath(path)).size == Int64(entry.size))
        }
        for folderPath in m.folders { #expect(try vault.item(at: VaultPath(folderPath)).kind == .folder) }
        let root = try vault.list(.root)
        #expect(root.unreadableCount == 0)
        #expect(root.items.count == m.files.keys.filter { $0.split(separator: "/").count == 1 }.count + 2)
        #expect(try vault.checkIntegrity().isClean)
    }

    @Test func writesIntoTheIndependentVaultAndReadsBack() throws {
        let s = Scratch()
        let folder = try Self.copyFixture(s)
        let m = try Self.manifest()
        let (key, header) = try VaultConfiguration.unlock(folder, password: m.password)
        let vault = EncryptedVault(root: folder, masterkey: key, header: header)
        try vault.write(Data("added by Strongroom".utf8), to: VaultPath("/Documents/Nested folder/added.txt"))
        try vault.move(VaultPath("/hello.txt"), to: VaultPath("/Documents/hello moved.txt"))
        let fresh = EncryptedVault(root: folder, masterkey: key, header: header)
        #expect(try fresh.readData(VaultPath("/Documents/Nested folder/added.txt")) == Data("added by Strongroom".utf8))
        #expect(try fresh.checkIntegrity().isClean)
    }

    /// Writes a Strongroom-made vault to `STRONGROOM_INTEROP_OUT` for `script/interop-check.sh`, which reads it
    /// with the independent implementation. Skipped when the variable is not set.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["STRONGROOM_INTEROP_OUT"] != nil))
    func exportVaultForIndependentReader() throws {
        let out = URL(fileURLWithPath: ProcessInfo.processInfo.environment["STRONGROOM_INTEROP_OUT"]!)
        try? FileManager.default.removeItem(at: out)
        let (key, header) = try VaultConfiguration.createVault(in: out, password: "strongroom interop")
        let vault = EncryptedVault(root: out, masterkey: key, header: header)
        try vault.createFolders(VaultPath("/Work/Drafts"))
        try vault.write(Data("plain text\n".utf8), to: VaultPath("/readme.txt"))
        try vault.write(Data(), to: VaultPath("/empty"))
        try vault.write(pattern(250_000), to: VaultPath("/Work/data.bin"))
        try vault.write(pattern(32768, seed: 3), to: VaultPath("/Work/Drafts/exact.bin"))
        try vault.write(Data("long".utf8), to: VaultPath("/" + String(repeating: "Long name ", count: 16) + ".txt"))
        try vault.createFolder(VaultPath("/" + String(repeating: "Long folder ", count: 16)))
        try vault.write(Data("é".utf8), to: VaultPath("/Résumé.txt"))
        var manifest: [String: String] = [:]
        for p in ["/readme.txt", "/empty", "/Work/data.bin", "/Work/Drafts/exact.bin",
                  "/" + String(repeating: "Long name ", count: 16) + ".txt", "/Résumé.txt"] {
            manifest[p] = Bytes.hex(SHA256.hash(data: try vault.readData(VaultPath(p))))
        }
        let json = try JSONSerialization.data(withJSONObject: ["password": "strongroom interop", "files": manifest], options: [.sortedKeys])
        try json.write(to: out.deletingLastPathComponent().appendingPathComponent("strongroom-manifest.json"))
    }
}
