import AVFoundation
import Observation

@MainActor
protocol AGSessionLifecycleBackend: AnyObject {
    func startSession(completion: @escaping @Sendable (Bool) -> Void)
    func stopSession(completion: @escaping @Sendable (Bool) -> Void)
}

extension AGSessionManager: AGSessionLifecycleBackend {}

/// Owns lifecycle observations and command ordering, but never changes the session graph.
@Observable @MainActor
final class AGCameraLifecycleCoordinator {
    private let backend: any AGSessionLifecycleBackend
    private var commandID = 0
    private var isStartQueued = false
    private var isViewActive = true
    private var observedIsRunning = false
    private var observedIsInterrupted = false
    @ObservationIgnored private var runningObservation: NSKeyValueObservation?
    @ObservationIgnored private var interruptionObservation: NSKeyValueObservation?

    var isSessionRunning: Bool { observedIsRunning && !observedIsInterrupted && isViewActive }

    init(backend: any AGSessionLifecycleBackend, captureSession: AVCaptureSession? = nil) {
        self.backend = backend
        runningObservation = captureSession?.observe(\.isRunning, options: [.initial, .new]) { [weak self] _, change in
            let running = change.newValue ?? false
            DispatchQueue.main.async { [weak self] in self?.observedIsRunning = running }
        }
        interruptionObservation = captureSession?.observe(\.isInterrupted, options: [.initial, .new]) { [weak self] _, change in
            let interrupted = change.newValue ?? false
            DispatchQueue.main.async { [weak self] in self?.observedIsInterrupted = interrupted }
        }
    }

    func startSession() {
        guard !isStartQueued else { return }
        isStartQueued = true; commandID += 1
        let id = commandID
        backend.startSession { [weak self] running in
            Task { @MainActor [weak self] in
                guard let self, self.commandID == id else { return }
                self.isStartQueued = false; self.observedIsRunning = running
            }
        }
    }

    func stopSession() {
        isStartQueued = false; commandID += 1
        let id = commandID
        backend.stopSession { [weak self] running in
            Task { @MainActor [weak self] in
                guard let self, self.commandID == id else { return }
                self.observedIsRunning = running
            }
        }
    }

    func background() { isViewActive = false; stopSession() }

    func foreground(hasPermission: Bool, isConfigured: Bool) {
        isViewActive = true
        if hasPermission && isConfigured { startSession() }
    }

    func startSessionIfViewActive() { if isViewActive { startSession() } }
}
