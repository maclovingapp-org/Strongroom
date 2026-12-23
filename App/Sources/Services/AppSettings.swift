import Foundation
import Observation

/// Small settings, kept in UserDefaults.
@MainActor @Observable
final class AppSettings {
    enum AfterImport: String, CaseIterable { case ask, trash, keep }
    enum TextSize: String, CaseIterable { case standard, large, larger
        var scale: CGFloat { switch self { case .standard: 1; case .large: 1.15; case .larger: 1.3 } }
        var title: String { switch self { case .standard: "Standard"; case .large: "Large"; case .larger: "Larger" } }
    }
    enum ViewMode: String { case list, icons }

    private let defaults: UserDefaults

    /// Minutes of inactivity before every vault locks; 0 is off.
    var autoLockMinutes: Int { didSet { defaults.set(autoLockMinutes, forKey: "autoLockMinutes") } }
    var lockOnSleep: Bool { didSet { defaults.set(lockOnSleep, forKey: "lockOnSleep") } }
    var lockOnScreenLock: Bool { didSet { defaults.set(lockOnScreenLock, forKey: "lockOnScreenLock") } }
    var afterImport: AfterImport { didSet { defaults.set(afterImport.rawValue, forKey: "afterImport") } }
    var textSize: TextSize { didSet { defaults.set(textSize.rawValue, forKey: "textSize") } }
    var viewMode: ViewMode { didSet { defaults.set(viewMode.rawValue, forKey: "viewMode") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: ["autoLockMinutes": 15, "lockOnSleep": true, "lockOnScreenLock": true,
                                     "afterImport": AfterImport.ask.rawValue, "textSize": TextSize.standard.rawValue,
                                     "viewMode": ViewMode.list.rawValue])
        autoLockMinutes = defaults.integer(forKey: "autoLockMinutes")
        lockOnSleep = defaults.bool(forKey: "lockOnSleep")
        lockOnScreenLock = defaults.bool(forKey: "lockOnScreenLock")
        afterImport = AfterImport(rawValue: defaults.string(forKey: "afterImport") ?? "") ?? .ask
        textSize = TextSize(rawValue: defaults.string(forKey: "textSize") ?? "") ?? .standard
        viewMode = ViewMode(rawValue: defaults.string(forKey: "viewMode") ?? "") ?? .list
    }
}

/// Where Strongroom keeps its own files, all inside the app's sandbox container.
enum AppPaths {
    static var support: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        #if DEBUG
        if FixtureMode.isOn { return base.appendingPathComponent("Strongroom Fixtures", isDirectory: true) }
        #endif
        return base.appendingPathComponent("Strongroom", isDirectory: true)
    }

    /// The vault list (bookmarks, names, Touch ID choice). No keys or file names.
    static var library: URL { support.appendingPathComponent("vaults.json") }
    /// Import journals for resuming.
    static var imports: URL { ensure(support.appendingPathComponent("Imports", isDirectory: true)) }

    /// Decrypted working copies. Excluded from backups and Spotlight; emptied at lock.
    static var working: URL {
        let url = ensure(support.appendingPathComponent("Working", isDirectory: true))
        hide(url)
        return url
    }

    @discardableResult
    static func ensure(_ url: URL) -> URL {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Keeps a folder out of Time Machine and Spotlight.
    static func hide(_ url: URL) {
        var u = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? u.setResourceValues(values)
        let marker = url.appendingPathComponent(".metadata_never_index")
        if !FileManager.default.fileExists(atPath: marker.path) {
            FileManager.default.createFile(atPath: marker.path, contents: Data())
        }
    }
}
