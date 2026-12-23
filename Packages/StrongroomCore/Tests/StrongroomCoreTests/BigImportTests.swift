import CryptoKit
import Foundation
import Testing
@testable import StrongroomCrypto
@testable import StrongroomVault

/// Acceptance journey 2 at full size: import a 5 GB folder, cancel halfway, resume, verify.
/// Needs about 10 GB of free disk. Run with STRONGROOM_BIG=1 (script/test.sh --big).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["STRONGROOM_BIG"] != nil), .serialized)
struct BigImportTests {
    @Test func fiveGigabytesCancelResumeVerify() throws {
        let s = Scratch()
        let vault = try makeVault(s)
        let source = s.url.appendingPathComponent("Big folder")
        try FileManager.default.createDirectory(at: source.appendingPathComponent("Sub"), withIntermediateDirectories: true)
        let fileSize = 128 * 1024 * 1024
        var hashes: [String: String] = [:]
        var block = pattern(4 * 1024 * 1024)
        for i in 0..<40 {
            let rel = i % 4 == 0 ? "Sub/part \(i).bin" : "part \(i).bin"
            let url = source.appendingPathComponent(rel)
            FileManager.default.createFile(atPath: url.path, contents: nil)
            let h = try FileHandle(forWritingTo: url)
            var sha = SHA256()
            for j in 0..<(fileSize / block.count) {
                block[0] = UInt8(i); block[1] = UInt8(j & 0xff)
                try h.write(contentsOf: block)
                sha.update(data: block)
            }
            try h.close()
            hashes["Big folder/" + rel] = Bytes.hex(sha.finalize())
        }
        let plan = try VaultImporter.plan(sources: [source])
        #expect(plan.totalBytes == Int64(40 * fileSize))

        var journal = ImportJournal(vaultID: vault.header.vaultID, destination: .root, sources: [source])
        var saved = journal
        var progress = ImportProgress()
        let start = Date()
        #expect(throws: VaultError.cancelled) {
            try VaultImporter.run(plan, into: vault, journal: &journal, saveJournal: { saved = $0 },
                                  progress: { progress = $0 }, isCancelled: { progress.fraction >= 0.5 })
        }
        print("BIG cancelled at \(Int(progress.fraction * 100))% after \(Int(Date().timeIntervalSince(start))) s, \(saved.completed.count) files done")
        #expect(saved.completed.count >= 19 && saved.completed.count < 40)
        // No partial file is visible: every file in the vault is either complete or absent.
        #expect(vault.removeLeftoverTemporaryFiles() == 0)

        var resumed = saved
        let t2 = Date()
        let result = try VaultImporter.run(plan, into: vault, journal: &resumed, saveJournal: { _ in },
                                           progress: { _ in }, isCancelled: { false })
        print("BIG resumed: \(result.filesImported) imported, \(result.filesSkippedAsDone) skipped, \(Int(Date().timeIntervalSince(t2))) s")
        #expect(result.filesImported + result.filesSkippedAsDone == 40)
        #expect(result.filesSkippedAsDone == saved.completed.count)

        let t3 = Date()
        let report = try vault.checkIntegrity()
        print("BIG integrity: \(report.progress.filesChecked) files, clean: \(report.isClean), \(Int(Date().timeIntervalSince(t3))) s")
        #expect(report.isClean)
        for (rel, expected) in hashes {
            let reader = try vault.reader(for: VaultPath("/" + rel))
            var sha = SHA256()
            var offset: Int64 = 0
            while offset < reader.cleartextSize {
                let chunk = try reader.read(offset: offset, length: 8 * 1024 * 1024)
                sha.update(data: chunk)
                offset += Int64(chunk.count)
            }
            #expect(Bytes.hex(sha.finalize()) == expected, "\(rel)")
        }
    }
}
