import AppKit
import CoreGraphics
import Foundation

/// Locks vaults when the Mac sleeps, when the screen locks, and after a period of inactivity.
/// Event-driven: it listens for system notifications and arms one timer for the next possible idle
/// deadline (no polling loop). Inactivity is the whole Mac's: the time since the last key press,
/// click or pointer movement anywhere, read from the window server without any permission.
@MainActor
final class AutoLockMonitor {
    enum Reason: String { case sleep, screenLocked, inactivity }

    private let settings: AppSettings
    private let onLock: (Reason) -> Void
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    /// Whether any vault is unlocked; the idle timer only runs then.
    var isArmed = false { didSet { reschedule() } }

    init(settings: AppSettings, onLock: @escaping (Reason) -> Void) {
        self.settings = settings
        self.onLock = onLock
        let ws = NSWorkspace.shared.notificationCenter
        observers.append(ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.settings.lockOnSleep else { return }
                self.onLock(.sleep)
            }
        })
        let dnc = DistributedNotificationCenter.default()
        observers.append(dnc.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.settings.lockOnScreenLock else { return }
                self.onLock(.screenLocked)
            }
        })
        // Screen saver starting counts as the screen locking when the Mac asks for a password after it.
        observers.append(dnc.addObserver(forName: Notification.Name("com.apple.screensaver.didstart"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.settings.lockOnScreenLock else { return }
                self.onLock(.screenLocked)
            }
        })
    }

    /// Seconds since the last input event anywhere on this Mac.
    static var systemIdleSeconds: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    /// Re-arms the idle timer after a settings change or a lock/unlock.
    func reschedule() {
        timer?.invalidate()
        timer = nil
        var limit = TimeInterval(settings.autoLockMinutes * 60)
        #if DEBUG
        // Debug runs can shorten the wait (`-StrongroomAutoLockSeconds 20`) to test inactivity locking.
        let debugSeconds = UserDefaults.standard.double(forKey: "StrongroomAutoLockSeconds")
        if debugSeconds > 0 { limit = debugSeconds }
        #endif
        guard isArmed, limit > 0 else { return }
        let idle = Self.systemIdleSeconds
        if idle >= limit {
            onLock(.inactivity)
            return
        }
        let t = Timer(timeInterval: max(min(5, limit / 4), limit - idle), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.reschedule() }
        }
        t.tolerance = 5
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}
