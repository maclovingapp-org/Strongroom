import Foundation
import Testing
@testable import StrongroomCrypto
@testable import StrongroomVault

/// Vault folders that were damaged by a crash, a sync service or somebody with access to the storage.
@Suite struct HostileVaultTests {
    private func dirFile(_ vault: EncryptedVault, _ path: String) throws -> URL { try vault.node(at: VaultPath(path)).payload }

    /// A power cut or a half-finished sync can leave a folder's ID file empty. An empty ID is the root's, so
    /// the folder used to show the whole vault, and deleting it deleted the whole vault.
    @Test func anEmptyFolderIDIsDamageNotTheRoot() throws {
        let s = Scratch()
        let vault = try makeVault(s)
        try vault.createFolder(VaultPath("/Broken"))
        try vault.write(Data("keep me".utf8), to: VaultPath("/important.txt"))
        try Data().write(to: dirFile(vault, "/Broken"))

        let fresh = EncryptedVault(root: vault.root, masterkey: vault.masterkey, header: vault.header)
        #expect(throws: VaultError.self) { try fresh.list(VaultPath("/Broken")) }
        #expect(throws: VaultError.self) { try fresh.delete(VaultPath("/Broken")) }
        #expect(try fresh.readData(VaultPath("/important.txt")) == Data("keep me".utf8))
        #expect(try fresh.checkIntegrity().issues.map(\.kind) == [.unreadableFolder])
    }

    /// Folder IDs are not authenticated by the format, so a copied ID file can make a folder contain itself.
    @Test func aFolderThatContainsItselfCannotLoopOrDeleteItsParents() throws {
        let s = Scratch()
        let vault = try makeVault(s)
        try vault.createFolders(VaultPath("/A/B/C"))
        try vault.write(Data("keep me".utf8), to: VaultPath("/A/important.txt"))
        let id = try Data(contentsOf: dirFile(vault, "/A"))
        try id.write(to: dirFile(vault, "/A/B/C"))

        let fresh = EncryptedVault(root: vault.root, masterkey: vault.masterkey, header: vault.header)
        #expect(try fresh.checkIntegrity().issues.map(\.kind) == [.unreadableFolder])
        #expect(throws: VaultError.self) { try fresh.list(VaultPath("/A/B/C")) }
        #expect(throws: VaultError.self) { try fresh.delete(VaultPath("/A/B/C")) }
        #expect(try fresh.readData(VaultPath("/A/important.txt")) == Data("keep me".utf8))
        // Deleting a folder above the loop removes just that folder, and ends.
        try fresh.delete(VaultPath("/A/B"))
        #expect(try fresh.readData(VaultPath("/A/important.txt")) == Data("keep me".utf8))
        #expect(try fresh.checkIntegrity().isClean)
    }

    @Test func aCancelledDeleteLeavesNoDamage() throws {
        let s = Scratch()
        let vault = try makeVault(s)
        for folder in ["One", "Two", "Three"] {
            for i in 0..<5 {
                try vault.createFolders(VaultPath("/All/\(folder)/\(i)"))
                try vault.write(Data("x".utf8), to: VaultPath("/All/\(folder)/\(i)/x.txt"))
            }
        }
        for stopAfter in [0, 1, 2, 5, 9, 14, 20] {
            var checks = 0
            #expect(throws: VaultError.cancelled) {
                try vault.delete(VaultPath("/All"), isCancelled: { checks += 1; return checks > stopAfter })
            }
            #expect(try vault.checkIntegrity().isClean, "stopped after \(stopAfter)")
        }
        try vault.delete(VaultPath("/All"))
        #expect(try vault.list(.root).items.isEmpty)
    }

    private func token(_ payload: String) -> Data {
        func b64(_ s: String) -> String { Base64.urlEncoded(Array(s.utf8), padded: false) }
        return Data("\(b64(#"{"kid":"masterkeyfile:masterkey.cryptomator","alg":"HS256","typ":"JWT"}"#)).\(b64(payload)).AAAA".utf8)
    }

    @Test(arguments: ["1e300", "-1e300", "9.3e18", "99999999999999999999999", "8.5", "null", #""8""#])
    func absurdNumbersInTheConfigurationAreRefused(number: String) throws {
        let s = Scratch()
        let vault = try makeVault(s)
        try token(#"{"format":\#(number),"cipherCombo":"SIV_GCM"}"#).write(to: vault.root.appendingPathComponent("vault.cryptomator"))
        #expect(throws: VaultError.self) { try VaultConfiguration.readHeader(in: vault.root) }
    }

    private func editKeyFile(_ root: URL, _ change: (inout [String: Any]) -> Void) throws {
        let url = root.appendingPathComponent("masterkey.cryptomator")
        var json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        change(&json)
        try JSONSerialization.data(withJSONObject: json).write(to: url)
    }

    @Test func anOversizedKeyFileVersionIsRefused() throws {
        let s = Scratch()
        let vault = try makeVault(s)
        try editKeyFile(vault.root) { $0["version"] = 5_000_000_000 }
        #expect(throws: VaultError.damagedConfiguration("masterkey.cryptomator")) {
            try VaultConfiguration.unlock(vault.root, password: "test password")
        }
    }

    /// The scrypt cost is read before anything can be authenticated; it must not be able to ask for 32 GB.
    @Test func aKeyFileCannotDemandAbsurdMemory() throws {
        let s = Scratch()
        let vault = try makeVault(s)
        try editKeyFile(vault.root) { $0["scryptCostParam"] = 1 << 22; $0["scryptBlockSize"] = 64 }
        let start = Date()
        #expect(throws: VaultError.damagedConfiguration("masterkey.cryptomator")) {
            try VaultConfiguration.unlock(vault.root, password: "test password")
        }
        #expect(Date().timeIntervalSince(start) < 1)
    }

    @Test func damagedConfigurationFilesNeverCrash() throws {
        let s = Scratch()
        let vault = try makeVault(s)
        var generator = SystemRandomNumberGenerator()
        for name in ["vault.cryptomator", "masterkey.cryptomator"] {
            let url = vault.root.appendingPathComponent(name)
            let good = try Data(contentsOf: url)
            for round in 0..<400 {
                var bytes = [UInt8](good)
                if round % 4 == 0 { bytes = Array(bytes.prefix(Int.random(in: 0..<bytes.count, using: &generator))) }
                for _ in 0..<(1 + round % 5) where !bytes.isEmpty {
                    bytes[Int.random(in: 0..<bytes.count, using: &generator)] = UInt8.random(in: 32...126, using: &generator)
                }
                // Keep the cost small: a random digit there only makes this test slow.
                let text = String(decoding: bytes, as: UTF8.self)
                if name == "masterkey.cryptomator", !text.contains("\"scryptCostParam\" : 1024,") || !text.contains("\"scryptBlockSize\" : 8,") { continue }
                try Data(bytes).write(to: url)
                if let (key, _) = try? VaultConfiguration.unlock(vault.root, password: "test password") {
                    #expect(key.withRawBytes { $0 } == vault.masterkey.withRawBytes { $0 })
                }
            }
            try good.write(to: url)
        }
        _ = try VaultConfiguration.unlock(vault.root, password: "test password")
    }

    /// Every truncation of a file is caught, except one that ends exactly between two chunks: the vault format
    /// stores no length, so that one cannot be told apart from a shorter file.
    @Test func truncationInsideAChunkIsAlwaysCaught() throws {
        let s = Scratch()
        let vault = try makeVault(s)
        try vault.write(pattern(70_000), to: VaultPath("/t.bin"))
        let url = try vault.ciphertextURL(of: VaultPath("/t.bin"))
        let whole = try Data(contentsOf: url)
        for length in stride(from: 0, to: whole.count, by: 997) {
            try whole.prefix(length).write(to: url)
            #expect(throws: VaultError.self) { try vault.exportFile(VaultPath("/t.bin"), to: s.url.appendingPathComponent("out")) }
            #expect(!FileManager.default.fileExists(atPath: s.url.appendingPathComponent("out").path))
        }
    }

    /// Two files with the same name from different folders, dropped together (a Finder search, for example).
    /// The second used to be counted as added without being copied.
    @Test func sameNamedItemsDroppedTogetherAreBothAdded() throws {
        let s = Scratch()
        let vault = try makeVault(s)
        let sources = [s.file("b/Report.pdf", Data("from b".utf8)), s.file("a/Report.pdf", Data("from a".utf8)),
                       s.file("c/Photos/1.jpg", Data("c1".utf8)).deletingLastPathComponent(),
                       s.file("d/Photos/1.jpg", Data("d1".utf8)).deletingLastPathComponent()]
        for order in [sources, sources.reversed()] {
            let destination = VaultPath("/\(order.first!.deletingLastPathComponent().lastPathComponent)")
            try vault.createFolder(destination)
            let plan = try VaultImporter.plan(sources: order)
            var journal = ImportJournal(vaultID: "v", destination: destination, sources: order)
            let result = try VaultImporter.run(plan, into: vault, journal: &journal, saveJournal: { _ in }, progress: { _ in }, isCancelled: { false })
            #expect(result.filesImported == 4)
            #expect(Set(result.importedRoots).count == 4)
            // The same names whichever order they arrive in, so a resumed import matches them up again.
            #expect(try vault.readData(destination.appending("Report.pdf")) == Data("from a".utf8))
            #expect(try vault.readData(destination.appending("Report 2.pdf")) == Data("from b".utf8))
            #expect(try vault.readData(VaultPath(components: destination.components + ["Photos", "1.jpg"])) == Data("c1".utf8))
            #expect(try vault.readData(VaultPath(components: destination.components + ["Photos 2", "1.jpg"])) == Data("d1".utf8))
        }
    }

    /// "Report.pdf" is taken in the vault, so it becomes "Report 2.pdf", the very name of the other dropped file.
    /// The second used to overwrite the first.
    @Test func aRenamedItemNeverTakesTheNameOfAnotherDroppedItem() throws {
        let s = Scratch()
        let vault = try makeVault(s)
        try vault.write(Data("already here".utf8), to: VaultPath("/Report.pdf"))
        let sources = [s.file("a/Report.pdf", Data("one".utf8)), s.file("a/Report 2.pdf", Data("two".utf8))]
        var journal = ImportJournal(vaultID: "v", destination: .root, sources: sources)
        let result = try VaultImporter.run(VaultImporter.plan(sources: sources), into: vault, journal: &journal,
                                           saveJournal: { _ in }, progress: { _ in }, isCancelled: { false })
        #expect(Set(result.importedRoots).count == 2)
        let contents = try Set(vault.list(.root).items.map { String(decoding: try vault.readData($0.path), as: UTF8.self) })
        #expect(contents == ["already here", "one", "two"])
    }
}
