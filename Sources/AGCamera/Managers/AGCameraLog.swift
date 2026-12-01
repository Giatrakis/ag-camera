import OSLog
import Synchronization

final class AGCameraLog: Sendable {
    private let enabled: Mutex<Bool>
    private let fallbackHandler = Mutex<(@Sendable (AGCameraFallbackEvent) -> Void)?>(nil)

    init(enabled: Bool) {
        self.enabled = Mutex(enabled)
    }

    var isEnabled: Bool {
        enabled.withLock { $0 }
    }

    func setEnabled(_ value: Bool) {
        enabled.withLock { $0 = value }
    }

    func setFallbackHandler(_ handler: (@Sendable (AGCameraFallbackEvent) -> Void)?) {
        fallbackHandler.withLock { $0 = handler }
    }

    func fallback(setting: String, requested: String, applied: String, reason: String) {
        let event = AGCameraFallbackEvent(setting: setting, requested: requested, applied: applied, reason: reason)
        // Notification delivery is independent of console logging and outside the mutex.
        let handler = fallbackHandler.withLock { $0 }
        handler?(event)
        warning("\(setting): \(requested) → \(applied). \(reason)", category: "Fallback")
    }

    func debug(_ message: @autoclosure () -> String, category: String) {
        guard isEnabled else { return }
        let value = message()
        Logger(subsystem: "com.agcamera", category: category).debug("\(value, privacy: .private)")
    }

    func info(_ message: @autoclosure () -> String, category: String) {
        guard isEnabled else { return }
        let value = message()
        Logger(subsystem: "com.agcamera", category: category).info("\(value, privacy: .private)")
    }

    func warning(_ message: @autoclosure () -> String, category: String) {
        guard isEnabled else { return }
        let value = message()
        Logger(subsystem: "com.agcamera", category: category).warning("\(value, privacy: .private)")
    }

    func error(_ message: @autoclosure () -> String, category: String) {
        guard isEnabled else { return }
        let value = message()
        Logger(subsystem: "com.agcamera", category: category).error("\(value, privacy: .private)")
    }

    func timing(_ operation: String, elapsed: TimeInterval, category: String) {
        guard isEnabled else { return }
        Logger(subsystem: "com.agcamera", category: category)
            .info("\(operation, privacy: .public) completed in \(elapsed, privacy: .public) seconds")
    }
}
