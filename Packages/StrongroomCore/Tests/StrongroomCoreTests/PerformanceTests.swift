import Foundation
import Testing
@testable import StrongroomVault

/// Throughput and listing targets from the brief. Run with STRONGROOM_PERF=1 (script/test.sh --perf).
@Suite(.enabled(if: ProcessInfo.processInfo.environment["STRONGROOM_PERF"] != nil), .serialized)
struct PerformanceTests {
    @Test func encryptAndDecryptThroughput() throws {
        let s = Scratch()
        let vault = try makeVault(s)
        let size = 1024 * 1024 * 1024
        let source = s.url.appendingPathComponent("big.bin")
        FileManager.default.createFile(atPath: source.path, contents: nil)
        let h = try FileHandle(forWritingTo: source)
        let block = pattern(8 * 1024 * 1024)
        for _ in 0..<(size / block.count) { try h.write(contentsOf: block) }
        try h.close()

        var start = Date()
        try vault.importFile(from: source, to: VaultPath("/big.bin"))
        let enc = Double(size) / Date().timeIntervalSince(start) / 1_000_000
        start = Date()
        try vault.exportFile(VaultPath("/big.bin"), to: s.url.appendingPathComponent("out.bin"))
        let dec = Double(size) / Date().timeIntervalSince(start) / 1_000_000
        print("PERF encrypt \(Int(enc)) MB/s, decrypt \(Int(dec)) MB/s (1 GiB, file to file)")
        #expect(enc > 500)
        #expect(dec > 500)
    }

    @Test func listsTwentyThousandFiles() throws {
        let s = Scratch()
        let vault = try makeVault(s)
        try vault.createFolder(VaultPath("/Many"))
        let empty = s.file("empty", Data())
        for i in 0..<20_000 { try vault.importFile(from: empty, to: VaultPath("/Many/file \(i).txt")) }
        let fresh = EncryptedVault(root: vault.root, masterkey: vault.masterkey, header: vault.header)
        let start = Date()
        let listing = try fresh.list(VaultPath("/Many"))
        let ms = Date().timeIntervalSince(start) * 1000
        print("PERF list 20,000 files: \(Int(ms)) ms")
        #expect(listing.items.count == 20_000)
        #expect(ms < 1000)
    }
}
