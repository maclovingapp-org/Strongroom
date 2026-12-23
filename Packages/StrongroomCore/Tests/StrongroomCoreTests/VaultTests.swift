import CryptoKit
import Foundation
import Testing
@testable import StrongroomCrypto
@testable import StrongroomVault

/// A scratch folder per test, removed afterwards.
final class Scratch {
    let url: URL
    init() {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("strongroom-tests-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }
    func file(_ name: String, _ data: Data) -> URL {
        let u = url.appendingPathComponent(name)
        try! FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! data.write(to: u)
        return u
    }
}

/// Deterministic test data.
func pattern(_ count: Int, seed: UInt8 = 7) -> Data {
    Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* Int(seed) &+ $0 / 251) })
}

/// Fast scrypt for tests that are not about key derivation.
func makeVault(_ scratch: Scratch, password: String = "test password") throws -> EncryptedVault {
    let folder = scratch.url.appendingPathComponent("Vault")
    let (key, header) = try VaultConfiguration.createVault(in: folder, password: password, scryptCost: 1024, scryptBlockSize: 8)
    return EncryptedVault(root: folder, masterkey: key, header: header)
}

@Suite struct VaultConfigurationTests {
    @Test func createUnlockWrongPasswordAndChangePassword() throws {
        let s = Scratch()
        let folder = s.url.appendingPathComponent("V")
        let (key, header) = try VaultConfiguration.createVault(in: folder, password: "first", scryptCost: 1024)
        #expect(header.format == 8)
        #expect(VaultConfiguration.isVault(folder))

        let (again, _) = try VaultConfiguration.unlock(folder, password: "first")
        #expect(again.withRawBytes { $0 } == key.withRawBytes { $0 })
        #expect(throws: VaultError.wrongPassword) { try VaultConfiguration.unlock(folder, password: "First") }

        try VaultConfiguration.changePassword(folder, masterkey: key, newPassword: "second")
        #expect(throws: VaultError.wrongPassword) { try VaultConfiguration.unlock(folder, password: "first") }
        let (after, _) = try VaultConfiguration.unlock(folder, password: "second")
        #expect(after.withRawBytes { $0 } == key.withRawBytes { $0 })
        // No copy wrapped with the old password is left behind.
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.contains("bkup") }
        #expect(leftovers.isEmpty)
    }

    @Test func defaultCostIsTheFormatsAndUnlocksQuickly() throws {
        let s = Scratch()
        let folder = s.url.appendingPathComponent("V")
        try VaultConfiguration.createVault(in: folder, password: "pässwörd")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("masterkey.cryptomator"))) as! [String: Any]
        #expect(json["scryptCostParam"] as? Int == 32768)
        #expect(json["scryptBlockSize"] as? Int == 8)
        #expect(json["version"] as? Int == 999)
        let start = Date()
        _ = try VaultConfiguration.unlock(folder, password: "pässwörd")
        let elapsed = Date().timeIntervalSince(start)
        print("Unlock with N=32768, r=8: \(Int(elapsed * 1000)) ms")
        #expect(elapsed < 1.0)
    }

    @Test func passwordIsNormalisedToNFC() throws {
        let s = Scratch()
        let folder = s.url.appendingPathComponent("V")
        try VaultConfiguration.createVault(in: folder, password: "Cafe\u{301}", scryptCost: 1024)
        _ = try VaultConfiguration.unlock(folder, password: "Caf\u{e9}")
    }

    @Test func refusesNonEmptyFolderAndOtherFormats() throws {
        let s = Scratch()
        _ = s.file("Full/something.txt", Data("x".utf8))
        #expect(throws: VaultError.folderNotEmpty) {
            try VaultConfiguration.createVault(in: s.url.appendingPathComponent("Full"), password: "p", scryptCost: 1024)
        }
        let folder = s.url.appendingPathComponent("Seven")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let token = HMACJWT.sign(header: [("kid", .string("masterkeyfile:masterkey.cryptomator")), ("alg", .string("HS256"))],
                                 payload: [("format", .int(9)), ("cipherCombo", .string("SIV_GCM"))], key: Bytes.random(64))
        try Data(token.utf8).write(to: folder.appendingPathComponent("vault.cryptomator"))
        #expect(throws: VaultError.unsupportedFormat(9)) { try VaultConfiguration.readHeader(in: folder) }
        #expect(throws: VaultError.notAVault) { try VaultConfiguration.readHeader(in: s.url) }
    }

    @Test func recoveryKeyRoundTripsAndChecksItsVault() throws {
        let s = Scratch()
        let folder = s.url.appendingPathComponent("V")
        let (key, _) = try VaultConfiguration.createVault(in: folder, password: "p", scryptCost: 1024)
        let text = RecoveryKey.encode(key)
        #expect(text.filter { $0 != "-" }.count == 106)
        let back = try RecoveryKey.decode(text.lowercased().replacingOccurrences(of: "-", with: " "))
        #expect(VaultConfiguration.matches(back, folder: folder))
        #expect(!VaultConfiguration.matches(Masterkey.generate(), folder: folder))
        var broken = Array(text)
        let i = broken.firstIndex { $0 != "-" && $0 != "A" }!
        broken[i] = broken[i] == "B" ? "C" : "B"
        #expect(throws: (any Error).self) { try RecoveryKey.decode(String(broken)) }
        // Reset the password with the recovery key.
        try VaultConfiguration.changePassword(folder, masterkey: back, newPassword: "new")
        _ = try VaultConfiguration.unlock(folder, password: "new")
    }
}

@Suite struct VaultFileSystemTests {
    @Test(arguments: [0, 1, 32767, 32768, 32769, 100_000, 3 * 32768])
    func filesRoundTripAtChunkEdges(size: Int) throws {
        let s = Scratch()
        let vault = try makeVault(s)
        let data = pattern(size)
        try vault.write(data, to: VaultPath("/f.bin"))
        let item = try vault.item(at: VaultPath("/f.bin"))
        #expect(item.size == Int64(size))
        #expect(try vault.readData(VaultPath("/f.bin")) == data)
        let ciphertext = try vault.ciphertextURL(of: VaultPath("/f.bin"))
        let ctSize = try FileManager.default.attributesOfItem(atPath: ciphertext.path)[.size] as! Int
        #expect(Int64(ctSize) == ContentCryptor.ciphertextSize(cleartextSize: Int64(size)))
        let out = s.url.appendingPathComponent("out.bin")
        try vault.exportFile(VaultPath("/f.bin"), to: out)
        #expect(try Data(contentsOf: out) == data)
    }

    @Test func rangeReadsCrossChunks() throws {
        let s = Scratch()
        let vault = try makeVault(s)
        let data = pattern(200_000)
        try vault.write(data, to: VaultPath("/big.bin"))
        let reader = try vault.reader(for: VaultPath("/big.bin"))
        for (offset, length) in [(0, 10), (32760, 20), (65530, 70000), (199_990, 100), (250_000, 5)] {
            let got = try reader.read(offset: Int64(offset), length: length)
            let lo = min(offset, data.count), hi = min(offset + length, data.count)
            #expect(got == data[lo..<hi])
        }
    }

    @Test func foldersListingMoveRenameAndDelete() throws {
        let s = Scratch()
        let vault = try makeVault(s)
        try vault.createFolder(VaultPath("/Taxes"))
        try vault.createFolders(VaultPath("/Taxes/2025/Receipts"))
        try vault.write(Data("a".utf8), to: VaultPath("/Taxes/2025/Receipts/a.txt"))
        try vault.write(Data("b".utf8), to: VaultPath("/note.txt"))
        #expect(throws: VaultError.alreadyExists("note.txt")) { try vault.write(Data(), to: VaultPath("/note.txt")) }

        let root = try vault.list(.root)
        #expect(Set(root.items.map(\.name)) == ["Taxes", "note.txt"])
        #expect(root.unreadableCount == 0)

        try vault.move(VaultPath("/note.txt"), to: VaultPath("/Taxes/2025/renamed.txt"))
        #expect(try vault.readData(VaultPath("/Taxes/2025/renamed.txt")) == Data("b".utf8))
        #expect(!vault.exists(VaultPath("/note.txt")))

        try vault.move(VaultPath("/Taxes/2025"), to: VaultPath("/Archive 2025"))
        #expect(try vault.readData(VaultPath("/Archive 2025/Receipts/a.txt")) == Data("a".utf8))
        #expect(throws: (any Error).self) { try vault.move(VaultPath("/Taxes"), to: VaultPath("/Taxes/inside")) }

        try vault.delete(VaultPath("/Archive 2025"))
        #expect(!vault.exists(VaultPath("/Archive 2025")))
        // Only the root's and Taxes' content folders remain under d/.
        let d = vault.root.appendingPathComponent("d")
        let leaves = FileManager.default.enumerator(at: d, includingPropertiesForKeys: nil)!.compactMap { $0 as? URL }
            .filter { $0.lastPathComponent == "dirid.c9r" }
        #expect(leaves.count == 2)
    }

    @Test func longNamesAreShortenedAndMoveBothWays() throws {
        let s = Scratch()
        let vault = try makeVault(s)
        let long = String(repeating: "Quarterly statement ", count: 10) + ".pdf"
        try vault.write(Data("long".utf8), to: VaultPath("/" + long))
        let content = try vault.contentFolder(forDirID: "")
        let names = try FileManager.default.contentsOfDirectory(atPath: content.path)
        #expect(names.contains { $0.hasSuffix(".c9s") })
        #expect(try vault.list(.root).items.map(\.name).contains(long))
        // shortened -> plain -> shortened, for a file and a folder
        try vault.move(VaultPath("/" + long), to: VaultPath("/short.pdf"))
        #expect(try vault.readData(VaultPath("/short.pdf")) == Data("long".utf8))
        try vault.move(VaultPath("/short.pdf"), to: VaultPath("/" + long))
        #expect(try vault.readData(VaultPath("/" + long)) == Data("long".utf8))
        let longFolder = String(repeating: "Folder ", count: 30)
        try vault.createFolder(VaultPath("/" + longFolder))
        try vault.write(Data("x".utf8), to: VaultPath("/\(longFolder)/x.txt"))
        try vault.move(VaultPath("/" + longFolder), to: VaultPath("/Plain"))
        #expect(try vault.readData(VaultPath("/Plain/x.txt")) == Data("x".utf8))
        try vault.move(VaultPath("/Plain"), to: VaultPath("/" + longFolder + "again"))
        #expect(try vault.readData(VaultPath("/\(longFolder)again/x.txt")) == Data("x".utf8))
        #expect(try vault.list(.root).unreadableCount == 0)
    }

    @Test func namesAreNFCAndSeparatorsRefused() throws {
        let s = Scratch()
        let vault = try makeVault(s)
        try vault.write(Data("é".utf8), to: VaultPath("/Cafe\u{301}.txt"))
        #expect(try vault.readData(VaultPath("/Caf\u{e9}.txt")) == Data("é".utf8))
        #expect(throws: VaultError.self) { try vault.createFolder(VaultPath(components: [".."])) }
        #expect(throws: VaultError.self) { try vault.createFolder(VaultPath(components: ["a/b"])) }
    }

    @Test func replacingAFileIsAtomicAndLeavesNoTemporaryFiles() throws {
        let s = Scratch()
        let vault = try makeVault(s)
        try vault.write(pattern(70_000), to: VaultPath("/doc.txt"))
        try vault.write(Data("v2".utf8), to: VaultPath("/doc.txt"), replace: true)
        #expect(try vault.readData(VaultPath("/doc.txt")) == Data("v2".utf8))
        #expect(vault.removeLeftoverTemporaryFiles() == 0)
    }

    @Test func integrityCheckNamesTheDamagedFileAndTheRestStillOpen() throws {
        let s = Scratch()
        let vault = try makeVault(s)
        try vault.createFolder(VaultPath("/Docs"))
        try vault.write(pattern(100_000), to: VaultPath("/Docs/broken.bin"))
        try vault.write(pattern(5_000), to: VaultPath("/Docs/fine.bin"))
        try vault.write(pattern(10), to: VaultPath("/top.txt"))
        #expect(try vault.checkIntegrity().isClean)

        // Flip one byte in the middle of the second chunk.
        let url = try vault.ciphertextURL(of: VaultPath("/Docs/broken.bin"))
        let handle = try FileHandle(forUpdating: url)
        try handle.seek(toOffset: UInt64(ContentCryptor.headerSize + ContentCryptor.ciphertextChunkSize + 500))
        var byte = try handle.read(upToCount: 1)!
        byte[0] ^= 0x40
        try handle.seek(toOffset: UInt64(ContentCryptor.headerSize + ContentCryptor.ciphertextChunkSize + 500))
        try handle.write(contentsOf: byte)
        try handle.close()

        let report = try vault.checkIntegrity()
        #expect(report.issues.count == 1)
        #expect(report.issues.first?.kind == .damagedFile)
        #expect(report.issues.first?.path == VaultPath("/Docs/broken.bin"))
        #expect(report.progress.filesChecked == 3)
        #expect(try vault.readData(VaultPath("/Docs/fine.bin")) == pattern(5_000))
        #expect(throws: VaultError.damagedFile("broken.bin")) {
            try vault.exportFile(VaultPath("/Docs/broken.bin"), to: s.url.appendingPathComponent("x"))
        }
        // The failed export left nothing behind.
        #expect(!FileManager.default.fileExists(atPath: s.url.appendingPathComponent("x").path))
    }

    @Test func truncatedFileIsReported() throws {
        let s = Scratch()
        let vault = try makeVault(s)
        try vault.write(pattern(40_000), to: VaultPath("/t.bin"))
        let url = try vault.ciphertextURL(of: VaultPath("/t.bin"))
        let handle = try FileHandle(forUpdating: url)
        try handle.truncate(atOffset: UInt64(ContentCryptor.headerSize + ContentCryptor.ciphertextChunkSize + 10))
        try handle.close()
        #expect(try vault.checkIntegrity().issues.map(\.kind) == [.damagedFile])
    }

    @Test func importCancelResumeAndVerify() throws {
        let s = Scratch()
        let vault = try makeVault(s)
        var expected: [String: Data] = [:]
        for i in 0..<12 {
            let data = pattern(150_000 + i * 1000, seed: UInt8(i + 3))
            let rel = i % 3 == 0 ? "Photos/Sub/\(i).raw" : "Photos/\(i).raw"
            _ = s.file("src/\(rel)", data)
            expected[rel] = data
        }
        let source = s.url.appendingPathComponent("src/Photos")
        let plan = try VaultImporter.plan(sources: [source])
        #expect(plan.fileCount == 12)
        var journal = ImportJournal(vaultID: vault.header.vaultID, destination: .root, sources: [source])
        var saved = journal
        var filesSeen = 0
        #expect(throws: VaultError.cancelled) {
            try VaultImporter.run(plan, into: vault, journal: &journal, saveJournal: { saved = $0 },
                                  progress: { filesSeen = $0.filesDone }, isCancelled: { filesSeen >= 5 })
        }
        #expect(saved.completed.count >= 5 && saved.completed.count < 12)
        let doneBefore = saved.completed.count
        // Resume from the saved journal.
        var resumed = saved
        let result = try VaultImporter.run(plan, into: vault, journal: &resumed, saveJournal: { _ in },
                                           progress: { _ in }, isCancelled: { false })
        #expect(result.filesSkippedAsDone == doneBefore)
        #expect(result.filesImported == 12 - doneBefore)
        for (rel, data) in expected { #expect(try vault.readData(VaultPath("/" + rel)) == data) }
        #expect(try vault.checkIntegrity().isClean)
        // Importing the same folder again makes "Photos 2" rather than overwriting.
        var second = ImportJournal(vaultID: vault.header.vaultID, destination: .root, sources: [source])
        let again = try VaultImporter.run(plan, into: vault, journal: &second, saveJournal: { _ in }, progress: { _ in }, isCancelled: { false })
        #expect(again.importedRoots == [VaultPath("/Photos 2")])
    }
}
