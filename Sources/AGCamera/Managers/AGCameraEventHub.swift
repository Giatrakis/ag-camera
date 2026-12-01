import Foundation
import Observation

/// Main-actor event delivery is synchronous and independent of AVFoundation and UI alerts.
@Observable @MainActor
final class AGCameraEventHub {
    private(set) var lastFallback: AGCameraFallbackEvent?
    private(set) var lastCaptureResult: AGCaptureResult?
    private(set) var lastRecordingCompletion: AGRecordingCompletion?
    var error: CameraError?
    private(set) var lastErrorEvent: AGCameraErrorEvent?
    var onFallback: ((AGCameraFallbackEvent) -> Void)?
    var onCapture: ((AGCaptureResult) -> Void)?
    var onRecordingCompletion: ((AGRecordingCompletion) -> Void)?
    var onError: ((CameraError) -> Void)?
    @ObservationIgnored var onSnapshotChange: (() -> Void)?
    @ObservationIgnored private var captureObservers: Set<UUID> = []
    @ObservationIgnored private var observers: [UUID: (AGCameraIntegrationEvent) -> Void] = [:]

    var wantsCaptureResults: Bool { onCapture != nil || !captureObservers.isEmpty }

    init(log: AGCameraLog) {
        log.setFallbackHandler { [weak self] event in
            Task { @MainActor [weak self] in self?.publishFallback(event) }
        }
    }

    func addObserver(captureResults: Bool = false, _ observer: @escaping (AGCameraIntegrationEvent) -> Void) -> UUID {
        let id = UUID(); observers[id] = observer
        if captureResults { captureObservers.insert(id) }
        return id
    }

    func removeObserver(_ id: UUID) { observers[id] = nil; captureObservers.remove(id) }

    private func emit(_ event: AGCameraIntegrationEvent) {
        for observer in Array(observers.values) { observer(event) }
    }

    func publishFallback(_ event: AGCameraFallbackEvent) {
        lastFallback = event
        onSnapshotChange?()
        onFallback?(event)
        emit(.fallback(event))
    }

    func publishCapture(_ result: AGCaptureResult) {
        lastCaptureResult = result
        onSnapshotChange?()
        onCapture?(result)
        emit(.capture(result))
    }

    func publishRecordingCompletion(_ completion: AGRecordingCompletion) {
        lastRecordingCompletion = completion
        onRecordingCompletion?(completion)
        emit(.recordingCompletion(completion))
    }

    @discardableResult
    func reportError(_ failure: Error, operation: String) -> CameraError {
        let error = CameraError.wrapping(failure, operation: operation)
        self.error = error
        let event = AGCameraErrorEvent(error: error)
        lastErrorEvent = event
        onError?(error)
        emit(.error(event))
        return error
    }

    func reportViewError(_ failure: Error, after previousEventID: UUID?) {
        let error = CameraError.wrapping(failure, operation: "Camera Operation")
        if let event = lastErrorEvent, event.id != previousEventID, event.error == error { return }
        reportError(error, operation: "Camera Operation")
    }
}
