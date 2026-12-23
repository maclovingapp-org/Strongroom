import Foundation
import StrongroomVault
import Testing
@testable import Strongroom

/// Journey 3 without another app: a working copy is saved three times, each save is encrypted back
/// into the vault, and finishing (as lock does) leaves no decrypted copy behind.
@MainActor @Suite(.serialized) struct WorkingCopyTests {
    func makeVault() throws -> (EncryptedVault, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wc-\(UUID().uuidString)")
        let (key, header) = try VaultConfiguration.createVault(in: dir, password: "password1", scryptCost: 1024)
        return (EncryptedVault(root: dir, masterkey: key, header: header), dir)
    }

    @Test func savesAreEncryptedBackAndCopiesRemoved() async throws {
        let (vault, dir) = try makeVault()
        defer { try? FileManager.default.removeItem(at: dir) }
        try vault.write(Data("version 0".utf8), to: VaultPath("/Notes.txt"))
        let copies = WorkingCopies(vault: vault, vaultID: vault.header.vaultID)
        copies.launcher = { _, _ in nil }
        try await copies.open(VaultPath("/Notes.txt"))
        let copy = try #require(copies.copies.first)
        #expect(try String(contentsOf: copy.file, encoding: .utf8) == "version 0")

        for n in 1...3 {
            try await Task.sleep(for: .milliseconds(1100)) // a later modification date than the last save
            // An atomic save, the way most apps save: write elsewhere, then replace.
            let temp = copy.folder.appendingPathComponent(".save-\(n)")
            try Data("version \(n)".utf8).write(to: temp)
            _ = try FileManager.default.replaceItemAt(copy.file, withItemAt: temp)
            try await Task.sleep(for: .milliseconds(1500))
            #expect(try vault.readData(VaultPath("/Notes.txt")) == Data("version \(n)".utf8), "save \(n)")
        }
        #expect(copies.copies.first?.saves == 3)

        await copies.finishAll()
        #expect(copies.copies.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: copy.folder.path))
        #expect(try vault.checkIntegrity().isClean)
    }

    @Test func leftoverCopyFromACrashIsRecovered() async throws {
        let (vault, dir) = try makeVault()
        defer { try? FileManager.default.removeItem(at: dir) }
        try vault.write(Data("original".utf8), to: VaultPath("/Plan.txt"))
        let copies = WorkingCopies(vault: vault, vaultID: vault.header.vaultID)
        copies.launcher = { _, _ in nil }
        try await copies.open(VaultPath("/Plan.txt"))
        let copy = try #require(copies.copies.first)
        // Simulate a crash: the watcher never sees this change, the copy stays on disk.
        try await Task.sleep(for: .milliseconds(1100))
        try Data("edited before the crash".utf8).write(to: copy.file)
        let recovered = await WorkingCopies.recoverLeftovers(vaultID: vault.header.vaultID, vault: vault)
        #expect(recovered == ["Plan (recovered).txt"])
        #expect(try vault.readData(VaultPath("/Plan (recovered).txt")) == Data("edited before the crash".utf8))
        #expect(!FileManager.default.fileExists(atPath: copy.folder.path))
        await copies.finishAll()
    }

    /// The vault's disk goes away while a file is open: the edit can't be saved, so the copy must survive the lock.
    @Test func anEditThatCannotBeSavedSurvivesLocking() async throws {
        let (vault, dir) = try makeVault()
        let away = dir.deletingLastPathComponent().appendingPathComponent(dir.lastPathComponent + "-away")
        defer { for url in [dir, away] { try? FileManager.default.removeItem(at: url) } }
        try vault.write(Data("before".utf8), to: VaultPath("/Report.txt"))
        let copies = WorkingCopies(vault: vault, vaultID: vault.header.vaultID)
        copies.launcher = { _, _ in nil }
        try await copies.open(VaultPath("/Report.txt"))
        let copy = try #require(copies.copies.first)
        defer { try? FileManager.default.removeItem(at: copy.folder) }
        try await Task.sleep(for: .milliseconds(1100))
        try Data("hours of work".utf8).write(to: copy.file)

        try FileManager.default.moveItem(at: dir, to: away)
        try Data().write(to: dir)   // nothing can be written where the vault was
        await copies.finish(copy.id)
        #expect(copies.copies.first?.error != nil)
        #expect(await copies.finishAll() == ["Report.txt"])
        #expect(try String(contentsOf: copy.file, encoding: .utf8) == "hours of work")

        // The disk is back and the vault is unlocked again.
        try FileManager.default.removeItem(at: dir)
        try FileManager.default.moveItem(at: away, to: dir)
        let recovered = await WorkingCopies.recoverLeftovers(vaultID: vault.header.vaultID, vault: vault)
        #expect(recovered == ["Report (recovered).txt"])
        #expect(try vault.readData(VaultPath("/Report (recovered).txt")) == Data("hours of work".utf8))
        #expect(!FileManager.default.fileExists(atPath: copy.folder.path))
    }

    @Test func quittingSavesTheLastChangeSynchronously() async throws {
        let (vault, dir) = try makeVault()
        defer { try? FileManager.default.removeItem(at: dir) }
        try vault.write(Data("before".utf8), to: VaultPath("/Draft.txt"))
        let copies = WorkingCopies(vault: vault, vaultID: vault.header.vaultID)
        copies.launcher = { _, _ in nil }
        try await copies.open(VaultPath("/Draft.txt"))
        let copy = try #require(copies.copies.first)
        try await Task.sleep(for: .milliseconds(1100))
        try Data("typed just before quitting".utf8).write(to: copy.file)
        copies.finishAllNow()   // no wait for the watcher
        #expect(try vault.readData(VaultPath("/Draft.txt")) == Data("typed just before quitting".utf8))
        #expect(copies.copies.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: copy.folder.path))
    }
}
