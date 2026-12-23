import Foundation
import StrongroomVault
import Testing
@testable import Strongroom

@MainActor @Suite struct AppLogicTests {
    @Test func passwordStrength() {
        #expect(PasswordStrength("short") == .tooShort)
        #expect(PasswordStrength("abcdefgh") == .weak)
        #expect(PasswordStrength("correct horse battery staple") == .strong)
    }

    @Test func libraryPersistsAndSetsDamagedFileAside() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lib-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let vaultFolder = dir.appendingPathComponent("V")
        let (_, header) = try VaultConfiguration.createVault(in: vaultFolder, password: "password1", scryptCost: 1024)
        let file = dir.appendingPathComponent("vaults.json")
        let library = VaultLibrary(file: file)
        let record = try library.add(folder: vaultFolder, header: header)
        #expect(VaultLibrary(file: file).records.map(\.id) == [record.id])
        // Adding the same vault again returns the same record.
        #expect(try library.add(folder: vaultFolder, header: header).id == record.id)
        if case .available = library.availability(of: record) {} else { Issue.record("vault should be available") }

        try Data("{not json".utf8).write(to: file)
        let damaged = VaultLibrary(file: file)
        #expect(damaged.records.isEmpty)
        #expect(damaged.loadError != nil)
        let aside = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix("vaults-damaged-") }
        #expect(aside.count == 1)
    }

    @Test func settingsRoundTrip() {
        let defaults = UserDefaults(suiteName: "strongroom-tests-\(UUID().uuidString)")!
        let s = AppSettings(defaults: defaults)
        #expect(s.autoLockMinutes == 15)
        #expect(s.lockOnSleep)
        s.autoLockMinutes = 5
        s.afterImport = .trash
        let again = AppSettings(defaults: defaults)
        #expect(again.autoLockMinutes == 5)
        #expect(again.afterImport == .trash)
    }

    @Test func everyGlyphDraws() {
        for g in Glyph.allCases {
            let (stroke, fill) = g.paths
            #expect(!stroke.isEmpty || !fill.isEmpty, "\(g) is empty")
            let box = stroke.boundingRect.union(fill.boundingRect)
            #expect(box.minX >= 0 && box.maxX <= 16 && box.minY >= 0 && box.maxY <= 16, "\(g) leaves the 16-unit grid: \(box)")
        }
    }
}
