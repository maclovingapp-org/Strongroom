import Foundation
import Observation

/// A long operation with measured progress and a Cancel button (imports, exports, deletes, checks).
@MainActor @Observable
final class Job: Identifiable {
    enum Kind { case importing, exporting, deleting, checking, preparing }

    let id = UUID()
    let kind: Kind
    var title: String
    var detail: String = ""
    var fraction: Double = 0
    var bytesDone: Int64 = 0
    var totalBytes: Int64 = 0
    var startedAt = Date()
    var isCancelling = false
    var task: Task<Void, Never>?

    init(kind: Kind, title: String) {
        self.kind = kind
        self.title = title
    }

    func cancel() {
        isCancelling = true
        task?.cancel()
    }

    /// "412 MB/s · about 7 s left", once there is enough to measure.
    var rateText: String? {
        let elapsed = Date().timeIntervalSince(startedAt)
        guard elapsed > 1, bytesDone > 0, totalBytes > 0 else { return nil }
        let rate = Double(bytesDone) / elapsed
        let left = Double(totalBytes - bytesDone) / max(rate, 1)
        let rateString = ByteCountFormatter.string(fromByteCount: Int64(rate), countStyle: .file) + "/s"
        return "\(rateString) · \(Format.duration(left)) left"
    }
}

/// Runs `body` off the main actor and passes cancellation on to it. `Task.detached { … }.value` does not:
/// cancelling the task that waits leaves the detached one running to the end.
func offMain<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
    let task = Task.detached(priority: .userInitiated, operation: body)
    return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
}

/// Set once when a vault locks, and read from background work, so nothing is decrypted afterwards.
final class ClosedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}

/// Hands progress from a background task to the main actor at most 20 times a second.
final class ProgressRelay<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var last = Date.distantPast
    private let deliver: @MainActor @Sendable (Value) -> Void

    init(_ deliver: @escaping @MainActor @Sendable (Value) -> Void) { self.deliver = deliver }

    func send(_ value: Value, force: Bool = false) {
        lock.lock()
        let now = Date()
        let due = force || now.timeIntervalSince(last) > 0.05
        if due { last = now }
        lock.unlock()
        guard due else { return }
        let deliver = self.deliver
        Task { @MainActor in deliver(value) }
    }
}

enum Format {
    static func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

    static func duration(_ seconds: Double) -> String {
        if seconds < 60 { return "about \(max(1, Int(seconds.rounded()))) s" }
        let m = Int(seconds / 60)
        if m < 60 { return "about \(m) min" }
        return "about \(m / 60) h \(m % 60) min"
    }

    static func count(_ n: Int, _ singular: String, _ plural: String? = nil) -> String {
        "\(n.formatted()) \(n == 1 ? singular : (plural ?? singular + "s"))"
    }

    static let date: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f
    }()
}
