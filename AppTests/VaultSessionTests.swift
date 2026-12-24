import Foundation
import StrongroomVault
import Testing
@testable import Strongroom

/// The browser's session: stopping work, and leaving nothing decrypted behind when the vault locks.
@MainActor @Suite(.serialized) struct VaultSessionTests {
    private func makeSession() throws -> (VaultSession, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vs-\(UUID().uuidString)")
        let folder = dir.appendingPathComponent("Vault")
        let (key, header) = try VaultConfiguration.createVault(in: folder, password: "password1", scryptCost: 1024)
        let record = VaultRecord(id: UUID(), name: "Test", bookmark: Data(), vaultID: header.vaultID, displayPath: "")
        let settings = AppSettings(defaults: UserDefaults(suiteName: "strongroom-tests-\(UUID().uuidString)")!)
        settings.afterImport = .keep
        let vault = EncryptedVault(root: folder, masterkey: key, header: header)
        return (VaultSession(record: record, folderURL: folder, accessing: false, vault: vault, settings: settings), dir)
    }

    private func bigFile(_ dir: URL, megabytes: Int) throws -> URL {
        let url = dir.appendingPathComponent("big.bin")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        let block = Data(repeating: 0x5A, count: 1 << 20)
        for _ in 0..<megabytes { try handle.write(contentsOf: block) }
        try handle.close()
        return url
    }

    private func wait(_ seconds: Double, until done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { try await Task.sleep(for: .milliseconds(5)) }
    }

    private func decryptedLeftovers() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: AppPaths.working.path)) ?? []).filter { !$0.hasPrefix(".") }
    }

    @Test func cancelStopsAddingFiles() async throws {
        let (session, dir) = try makeSession()
        defer { try? FileManager.default.removeItem(at: dir) }
        session.importItems([try bigFile(dir, megabytes: 600)])
        try await wait(10) { (session.job?.bytesDone ?? 0) > 0 }
        let job = try #require(session.job)
        job.cancel()
        try await wait(20) { session.job == nil }
        #expect(session.job == nil)
        #expect(try session.vault.list(.root).items.isEmpty, "a cancelled file must not appear in the vault")
        #expect(session.errorMessage == nil)
    }

    @Test func lockingDuringQuickLookLeavesNoDecryptedCopy() async throws {
        let (session, dir) = try makeSession()
        defer { try? FileManager.default.removeItem(at: dir) }
        try session.vault.importFile(from: bigFile(dir, megabytes: 300), to: VaultPath("/big.bin"))
        await session.load()
        let before = Set(decryptedLeftovers())
        session.selection = [VaultPath("/big.bin")]
        session.quickLook()
        try await wait(5) { Set(decryptedLeftovers()) != before }
        await session.close()
        try await Task.sleep(for: .seconds(2))
        #expect(Set(decryptedLeftovers()).subtracting(before).isEmpty)
        #expect(session.previewURL == nil)
    }

    @Test func lockingWhileAFileOpensNeitherLaunchesItNorKeepsIt() async throws {
        let (session, dir) = try makeSession()
        defer { try? FileManager.default.removeItem(at: dir) }
        try session.vault.importFile(from: bigFile(dir, megabytes: 300), to: VaultPath("/big.bin"))
        await session.load()
        var launched = false
        session.workingCopies.launcher = { _, _ in launched = true; return nil }
        let before = Set(decryptedLeftovers())
        session.open(try #require(session.items.first))
        try await wait(5) { Set(decryptedLeftovers()) != before }
        _ = session.closeNow()
        try await Task.sleep(for: .seconds(2))
        #expect(!launched)
        #expect(Set(decryptedLeftovers()).subtracting(before).isEmpty)
    }

    /// A slow save must not land after a newer one.
    @Test func overlappingSavesKeepTheNewestVersion() async throws {
        let (session, dir) = try makeSession()
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = VaultPath("/doc.bin")
        try session.vault.write(Data("v0".utf8), to: path)
        let copies = session.workingCopies
        copies.launcher = { _, _ in nil }
        try await copies.open(path)
        let copy = try #require(copies.copies.first)
        try Data(repeating: 1, count: 400 << 20).write(to: copy.file, options: .atomic)
        let slow = Task { await copies.sync(copy.id) }
        // Wait until the slow save is really under way.
        let content = try session.vault.contentFolder(forDirID: "")
        try await wait(10) {
            (try? FileManager.default.contentsOfDirectory(atPath: content.path))?.contains { $0.hasPrefix(".strongroom-") } == true
        }
        try Data("the newest version".utf8).write(to: copy.file, options: .atomic)
        copies.finishAllNow()
        _ = await slow.value
        #expect(try session.vault.readData(path) == Data("the newest version".utf8))
    }

    @Test func exportingTwoItemsWithTheSameNameKeepsBoth() async throws {
        let (session, dir) = try makeSession()
        defer { try? FileManager.default.removeItem(at: dir) }
        for name in ["A", "B"] {
            try session.vault.createFolder(VaultPath("/\(name)"))
            try session.vault.write(Data(name.utf8), to: VaultPath("/\(name)/same.txt"))
        }
        let out = dir.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        session.export([try session.vault.item(at: VaultPath("/A/same.txt")), try session.vault.item(at: VaultPath("/B/same.txt"))], to: out)
        try await wait(10) { session.job == nil }
        let contents = try FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil).map { try String(contentsOf: $0, encoding: .utf8) }
        #expect(Set(contents) == ["A", "B"])
    }

    /// `ask` only, so that a failing test can never put anything in the Trash.
    @Test func removingOriginalsIsNotOfferedWhenPartOfThemWasSkipped() async throws {
        let (session, dir) = try makeSession()
        defer { try? FileManager.default.removeItem(at: dir) }
        let folder = dir.appendingPathComponent("Papers")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: folder.appendingPathComponent("a.txt"))
        session.settings.afterImport = .ask
        session.importItems([folder])
        try await wait(10) { session.trashPrompt != nil }
        #expect(session.trashPrompt?.map(\.lastPathComponent) == ["Papers"])

        session.trashPrompt = nil
        session.message = nil
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link"), withDestinationURL: folder.appendingPathComponent("a.txt"))
        session.importItems([folder])
        try await wait(10) { session.message != nil }
        #expect(session.trashPrompt == nil)
        #expect(session.message?.contains("could not be added") == true)
    }

    @Test func sortingIsConsistentAndFast() {
        let items = (0..<20_000).map {
            VaultItem(path: VaultPath("/file \($0 % 5_000).\(["pdf", "txt", "jpg", "zzz"][$0 % 4])"), kind: $0 % 50 == 0 ? .folder : .file,
                      size: Int64($0 % 7), modified: nil)
        }
        for key in VaultSession.SortKey.allCases {
            let clock = ContinuousClock()
            var up: [VaultItem] = [], down: [VaultItem] = []
            let time = clock.measure {
                up = VaultSession.sorted(items, by: key, ascending: true)
                down = VaultSession.sorted(items, by: key, ascending: false)
            }
            print("PERF sort 20,000 twice by \(key.rawValue): \(time)")
            #expect(up.prefix { $0.isFolder }.count == 400)
            #expect(down.prefix { $0.isFolder }.count == 400)
            if key == .size { #expect(up.dropFirst(400).first?.size == 0 && down.dropFirst(400).first?.size == 6) }
        }
    }
}
