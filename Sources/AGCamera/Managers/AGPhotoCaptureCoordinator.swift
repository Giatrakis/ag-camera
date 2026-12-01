import AVFoundation
import Observation
import UIKit

@MainActor
protocol AGPhotoCaptureBackend: AnyObject {
    func capturePhoto() async throws -> Data
    func captureLivePhoto() async throws -> AGLivePhotoCapture
    func configureFallbacks(_ configuration: AGCameraConfiguration)
}

extension AGCaptureManager: AGPhotoCaptureBackend {
    func configureFallbacks(_ configuration: AGCameraConfiguration) {
        photoFormatFallback = configuration.fallbackPolicy(for: .photoFormat)
        flashFallback = configuration.fallbackPolicy(for: .flash)
        photoQualityFallback = configuration.fallbackPolicy(for: .photoQuality)
        videoCodecFallback = configuration.fallbackPolicy(for: .videoCodec)
    }
}

/// Owns photo processing and result delivery. Capture hardware remains in the backend.
@Observable @MainActor
final class AGPhotoCaptureCoordinator {
    private let backend: any AGPhotoCaptureBackend
    private let configurationStore: AGCameraConfigurationStore
    private let captureState: AGCameraCaptureState
    private let events: AGCameraEventHub
    private let log: AGCameraLog
    private let microphoneAuthorized: () -> Bool
    var capturedImage: UIImage?
    var lastCapturedPhotoData: Data?
    private(set) var lastCapturedLivePhoto: AGLivePhotoCapture?
    var onPhotoCapture: ((UIImage) -> Void)?
    var onLivePhotoCapture: ((AGLivePhotoCapture) -> Void)?
    private var isSwitchingCamera: Bool { captureState.isSwitchingCamera }
    private var livePhotoMode: AGLivePhotoMode { captureState.livePhotoMode }
    private var isLivePhotoAvailable: Bool { captureState.isLivePhotoAvailable }
    private var photoAspectRatio: AGPhotoAspectRatio { captureState.photoAspectRatio }

    init(backend: any AGPhotoCaptureBackend, configuration: AGCameraConfigurationStore,
         captureState: AGCameraCaptureState, events: AGCameraEventHub, log: AGCameraLog,
         microphoneAuthorized: @escaping () -> Bool) {
        self.backend = backend; configurationStore = configuration; self.captureState = captureState
        self.events = events; self.log = log; self.microphoneAuthorized = microphoneAuthorized
    }

    private func policy(_ setting: AGCameraSetting) -> AGCameraFallback { configurationStore.value.fallbackPolicy(for: setting) }

    func capturePhoto() async throws -> Data {
        try await performPhotoCapture(deliverResult: false).0
    }

    func capturePhotoResult() async throws -> AGCaptureResult {
        let (_, result) = try await performPhotoCapture(deliverResult: true)
        guard let result else { throw CameraError.captureFailed }
        return result
    }

    private func performPhotoCapture(deliverResult: Bool) async throws -> (Data, AGCaptureResult?) {
        guard !isSwitchingCamera else {
            log.warning("Photo capture blocked - camera switch in progress", category: "CameraManager")
            throw CameraError.cameraSwitchInProgress
        }

        backend.configureFallbacks(configurationStore.value)
        let data: Data
        do {
            let rawData = try await backend.capturePhoto()
            let aspectRatio = photoAspectRatio
            let fallback = policy(.photoAspectRatio)
            let captureLog = log
            data = try await Task.detached(priority: .userInitiated) {
                try AGPhotoAspectProcessor.crop(rawData, to: aspectRatio, fallback: fallback, log: captureLog)
            }.value
        } catch {
            throw events.reportError(error, operation: "Photo Capture")
        }

        let result: AGCaptureResult?
        if deliverResult || events.wantsCaptureResults {
            result = try await AGCaptureResult.photo(data: data)
        } else { result = nil }
        // Set observable state for reactive UI
        lastCapturedPhotoData = data
        if let image = UIImage(data: data) {
            capturedImage = image
            onPhotoCapture?(image)
        }

        if let result { events.publishCapture(result) }
        return (data, result)
    }

    func captureLivePhoto() async throws -> AGLivePhotoCapture {
        try await performLivePhotoCapture(deliverResult: false).0
    }

    func captureLivePhotoResult() async throws -> AGCaptureResult {
        let (_, result) = try await performLivePhotoCapture(deliverResult: true)
        guard let result else { throw CameraError.captureFailed }
        return result
    }

    func captureSelectedResult() async throws -> AGCaptureResult {
        if livePhotoMode == .on && (isLivePhotoAvailable || policy(.livePhoto) == .disabled) {
            return try await captureLivePhotoResult()
        }
        if livePhotoMode == .auto && isLivePhotoAvailable { return try await captureLivePhotoResult() }
        return try await capturePhotoResult()
    }

    private func performLivePhotoCapture(deliverResult: Bool) async throws -> (AGLivePhotoCapture, AGCaptureResult?) {
        guard !isSwitchingCamera else { throw CameraError.cameraSwitchInProgress }
        guard livePhotoMode != .off else { throw CameraError.operationFailed(operation: "Live Photo Capture", reason: "Live Photos are turned off. Enable Live Photo mode before capturing a Live Photo.") }
        guard microphoneAuthorized() else { throw CameraError.microphonePermissionDenied }
        guard isLivePhotoAvailable else { throw CameraError.livePhotoUnavailable }

        backend.configureFallbacks(configurationStore.value)
        do {
            let rawCapture = try await backend.captureLivePhoto()
            let aspectRatio = photoAspectRatio
            let fallback = policy(.photoAspectRatio)
            let captureLog = log
            let data = try await Task.detached(priority: .userInitiated) {
                try AGPhotoAspectProcessor.crop(rawCapture.photoData, to: aspectRatio, fallback: fallback, log: captureLog)
            }.value
            let capture = AGLivePhotoCapture(
                photoData: data,
                pairedVideoURL: rawCapture.pairedVideoURL
            )
            var result: AGCaptureResult?
            if deliverResult || events.wantsCaptureResults {
                result = try await AGCaptureResult.photo(data: data, pairedVideoURL: capture.pairedVideoURL)
            }
            lastCapturedLivePhoto = capture
            onLivePhotoCapture?(capture)
            if let result { events.publishCapture(result) }
            return (capture, result)
        } catch {
            throw events.reportError(error, operation: "Photo Capture")
        }
    }

    func captureSelectedPhoto() async throws -> AGPhotoCaptureResult {
        switch livePhotoMode {
        case .off:
            return .still(try await capturePhoto())
        case .on:
            if !isLivePhotoAvailable, policy(.livePhoto) == .automatic {
                return .still(try await capturePhoto())
            }
            return .live(try await captureLivePhoto())
        case .auto:
            if isLivePhotoAvailable {
                return .live(try await captureLivePhoto())
            }
            return .still(try await capturePhoto())
        }
    }
}
