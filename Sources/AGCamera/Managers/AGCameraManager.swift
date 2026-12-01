//
//  AGCameraManager.swift
//  ag-camera
//

import AVFoundation
import SwiftUI
import Observation
import Photos

@Observable
@MainActor
public class AGCameraManager: NSObject {

    private let configurationStore: AGCameraConfigurationStore
    private let captureState: AGCameraCaptureState
    private let events: AGCameraEventHub
    private let recordingCoordinator: AGRecordingCoordinator
    private let photoCoordinator: AGPhotoCaptureCoordinator
    private let lifecycle: AGCameraLifecycleCoordinator

    public private(set) var appliedSettings: AGCameraAppliedSettings?
    public var lastFallback: AGCameraFallbackEvent? { events.lastFallback }
    public var lastCaptureResult: AGCaptureResult? { events.lastCaptureResult }
    public var recordingProgress: AGRecordingProgress { recordingCoordinator.recordingProgress }
    public var lastRecordingCompletion: AGRecordingCompletion? { events.lastRecordingCompletion }
    public var isFinalizingRecording: Bool { recordingCoordinator.isFinalizingRecording }
    public var onFallback: ((AGCameraFallbackEvent) -> Void)? {
        get { events.onFallback } set { events.onFallback = newValue }
    }
    public var onCapture: ((AGCaptureResult) -> Void)? {
        get { events.onCapture } set { events.onCapture = newValue }
    }
    public var onRecordingCompletion: ((AGRecordingCompletion) -> Void)? {
        get { events.onRecordingCompletion } set { events.onRecordingCompletion = newValue }
    }
    var lastErrorEvent: AGCameraErrorEvent? { events.lastErrorEvent }

    func addIntegrationObserver(captureResults: Bool = false, _ observer: @escaping (AGCameraIntegrationEvent) -> Void) -> UUID {
        events.addObserver(captureResults: captureResults, observer)
    }
    func removeIntegrationObserver(_ id: UUID) { events.removeObserver(id) }

    public func refreshAppliedSettings() {
        appliedSettings = sessionManager.appliedSettings(flash: flashMode, format: photoFormat,
            livePhoto: livePhotoMode, audio: recordingCoordinator.recordingAudioEnabled,
            output: recordingCoordinator.recordingOutput, captureMetadata: lastCaptureResult?.metadata)
    }

    public internal(set) var currentCameraPosition: AVCaptureDevice.Position = .back
    public private(set) var flashMode: AVCaptureDevice.FlashMode = .off
    public var isSessionRunning: Bool { lifecycle.isSessionRunning }
    public private(set) var isSessionConfigured = false
    public private(set) var error: CameraError? { get { events.error } set { events.error = newValue } }
    public var isRecording: Bool { recordingCoordinator.isRecording }
    public var isPreparingVideoRecording: Bool { recordingCoordinator.isPreparingVideoRecording }
    public private(set) var livePhotoMode: AGLivePhotoMode { get { captureState.livePhotoMode } set { captureState.livePhotoMode = newValue } }
    public private(set) var photoFormat: AGPhotoFormat = .automatic
    public private(set) var photoAspectRatio: AGPhotoAspectRatio { get { captureState.photoAspectRatio } set { captureState.photoAspectRatio = newValue } }
    public private(set) var isLivePhotoSupported = false
    public private(set) var isLivePhotoAvailable: Bool { get { captureState.isLivePhotoAvailable } set { captureState.isLivePhotoAvailable = newValue } }
    public private(set) var capabilities: AGCameraCapabilities?
    public private(set) var photoCaptureReadiness: AVCapturePhotoOutput.CaptureReadiness = .sessionNotRunning
    public var recordingDuration: TimeInterval { recordingCoordinator.recordingDuration }
    public private(set) var currentZoomFactor: CGFloat = 1.0
    public private(set) var lastZoomFactor: CGFloat = 1.0
    public private(set) var minZoomFactor: CGFloat = 1.0
    public private(set) var maxZoomFactor: CGFloat = 1.0
    public private(set) var availableZoomLevels: [CGFloat] = [1.0]
    public private(set) var currentExposureBias: Float = 0
    public private(set) var minExposureBias: Float = 0
    public private(set) var maxExposureBias: Float = 0
    public private(set) var isTorchOn = false
    public private(set) var isSwitchingCamera: Bool { get { captureState.isSwitchingCamera } set { captureState.isSwitchingCamera = newValue } }
    public var outputType: AGOutputType = .photo

    // Observable state for reactive UI
    public var capturedImage: UIImage? { get { photoCoordinator.capturedImage } set { photoCoordinator.capturedImage = newValue } }
    public var lastVideoURL: URL? { get { recordingCoordinator.lastVideoURL } set { recordingCoordinator.lastVideoURL = newValue } }
    public var lastStartedVideoURL: URL? { recordingCoordinator.lastStartedVideoURL }
    public var lastStoppedVideoURL: URL? { recordingCoordinator.lastStoppedVideoURL }
    public var lastCapturedPhotoData: Data? { get { photoCoordinator.lastCapturedPhotoData } set { photoCoordinator.lastCapturedPhotoData = newValue } }
    public var lastCapturedLivePhoto: AGLivePhotoCapture? { photoCoordinator.lastCapturedLivePhoto }

    // Camera switch animation state
    public var isBlurred: Bool = false
    public var flipRotation: Double = 0
    public var transitionSnapshot: UIImage?

    // Callback handlers for events
    public var onPhotoCapture: ((UIImage) -> Void)? { get { photoCoordinator.onPhotoCapture } set { photoCoordinator.onPhotoCapture = newValue } }
    public var onLivePhotoCapture: ((AGLivePhotoCapture) -> Void)? { get { photoCoordinator.onLivePhotoCapture } set { photoCoordinator.onLivePhotoCapture = newValue } }
    public var onVideoStarted: ((URL) -> Void)? { get { recordingCoordinator.onVideoStarted } set { recordingCoordinator.onVideoStarted = newValue } }
    public var onVideoStopped: ((URL) -> Void)? { get { recordingCoordinator.onVideoStopped } set { recordingCoordinator.onVideoStopped = newValue } }
    public var onCameraPositionChanged: ((AVCaptureDevice.Position) -> Void)?
    public var onZoomChanged: ((CGFloat) -> Void)?
    public var onFlashModeChanged: ((AVCaptureDevice.FlashMode) -> Void)?
    public var onError: ((CameraError) -> Void)? { get { events.onError } set { events.onError = newValue } }

    let sessionManager: AGSessionManager
    private let captureManager: AGCaptureManager
    private let deviceControl: AGDeviceControlManager
    private let focusExposure: AGFocusExposureManager
    private let zoomManager: AGZoomManager
    private let qualitySettings: AGQualitySettingsManager
    private let mediaLibrary: AGMediaLibraryManager
    private var zoomCommandID = 0
    private var isConfiguringSession = false
    @ObservationIgnored let log: AGCameraLog

    /// Initial/default preferences and persistent capture preferences. Runtime controls such
    /// as `setZoom` do not rewrite their corresponding startup defaults.
    public var requestedConfiguration: AGCameraConfiguration { configurationStore.value }

    /// Legacy writable preferences. Assigning this value does not reconfigure a running session.
    public var configuration: AGCameraConfiguration { get { configurationStore.value } set { configurationStore.value = newValue } }
    public let permissionManager: AGPermissionManager

    public var isPhotoCaptureReady: Bool {
        isSessionRunning
            && !isSwitchingCamera
            && photoCaptureReadiness == .ready
            && (capabilities?.supportedPhotoFormats.contains(photoFormat) == true)
            && (livePhotoMode != .on || isLivePhotoAvailable)
    }

    private var configuredZoomMaximum: CGFloat {
        let requested = currentCameraPosition == .front ? configuration.maxFrontZoomFactor : configuration.maxBackZoomFactor
        return requested.isFinite && requested > 0 ? requested : (currentCameraPosition == .front ? 3 : 40)
    }

    private func requireIdleCapturePipeline(_ operation: String) throws {
        guard !isConfiguringSession, !isSwitchingCamera, !isRecording, !isPreparingVideoRecording,
              !isFinalizingRecording, !recordingCoordinator.isCancellingRecording, !captureManager.isCapturingPhoto else {
            throw CameraError.operationFailed(operation: operation, reason: "The capture pipeline is busy. Wait for setup, switching, capture, or recording finalization to finish before changing this setting.")
        }
    }

    public init(configuration suppliedConfiguration: AGCameraConfiguration? = nil) {
        let configuration = suppliedConfiguration ?? .default
        let store = AGCameraConfigurationStore(configuration)
        let captureState = AGCameraCaptureState(configuration: configuration)
        let log = AGCameraLog(enabled: configuration.enableLogging)
        let events = AGCameraEventHub(log: log)
        self.configurationStore = store
        self.captureState = captureState
        self.events = events
        self.permissionManager = AGPermissionManager()
        self.currentCameraPosition = configuration.defaultCameraPosition
        self.photoFormat = configuration.photoFormat
        self.log = log

        self.sessionManager = AGSessionManager(permissionManager: permissionManager, log: log)
        self.captureManager = AGCaptureManager(sessionManager: sessionManager, log: log)
        self.deviceControl = AGDeviceControlManager(sessionManager: sessionManager, log: log)
        self.focusExposure = AGFocusExposureManager(sessionManager: sessionManager, log: log)
        self.zoomManager = AGZoomManager(sessionManager: sessionManager, log: log)
        self.qualitySettings = AGQualitySettingsManager(sessionManager: sessionManager)
        self.mediaLibrary = AGMediaLibraryManager(permissionManager: permissionManager)

        let recordingBackend = AGCameraRecordingBackend(session: sessionManager, capture: captureManager, permissions: permissionManager, quality: qualitySettings)
        self.recordingCoordinator = AGRecordingCoordinator(backend: recordingBackend, configuration: store, captureState: captureState, events: events, log: log)
        self.photoCoordinator = AGPhotoCaptureCoordinator(backend: captureManager, configuration: store, captureState: captureState, events: events, log: log,
            microphoneAuthorized: { [permissionManager] in permissionManager.isMicrophoneAuthorized })
        self.lifecycle = AGCameraLifecycleCoordinator(backend: sessionManager, captureSession: sessionManager.captureSession)
        super.init()
        events.onSnapshotChange = { [weak self] in self?.refreshAppliedSettings() }
        recordingCoordinator.onSnapshotChange = { [weak self] in self?.refreshAppliedSettings() }
        recordingCoordinator.onPrepared = { [weak self] in self?.refreshCapabilities() }
        recordingCoordinator.onRestored = { [weak self] in self?.refreshLivePhotoState(); self?.refreshCapabilities() }

        // Apply default flash mode
        self.flashMode = configuration.defaultFlashMode
        self.captureManager.flashMode = configuration.defaultFlashMode
        self.captureManager.photoQualityPrioritization = configuration.photoQualityPrioritization
        self.captureManager.photoFormat = configuration.photoFormat
        self.captureManager.videoCodec = configuration.videoCodec

        captureManager.onPhotoReadinessChanged = { [weak self] readiness in
            self?.photoCaptureReadiness = readiness
        }
    }

    @discardableResult
    private func reportError(_ failure: Error, operation: String) -> CameraError { events.reportError(failure, operation: operation) }

    func reportViewError(_ failure: Error, after previousEventID: UUID?) { events.reportViewError(failure, after: previousEventID) }

    private func policy(_ setting: AGCameraSetting, _ override: AGCameraFallback? = nil) -> AGCameraFallback {
        override ?? configuration.fallbackPolicy(for: setting)
    }

    private func configureCaptureFallbacks() { captureManager.configureFallbacks(configuration) }

    private func applyFlashMode(_ mode: AVCaptureDevice.FlashMode, fallback: AGCameraFallback) throws {
        let resolved: AVCaptureDevice.FlashMode
        if let output = sessionManager.photoOutput {
            resolved = try fallback.resolve(mode, alternatives: [.off], name: "Flash Mode", isSupported: {
                $0 == .off || (output.supportedFlashModes.contains($0) && self.isFlashAvailable)
            }, log: log)
        } else { resolved = mode }
        flashMode = resolved
        captureManager.flashMode = resolved
        onFlashModeChanged?(resolved)
    }

    private func refreshZoomState() {
        defer { refreshAppliedSettings() }
        currentZoomFactor = zoomManager.getCurrentZoomFactor()
        lastZoomFactor = currentZoomFactor
        minZoomFactor = zoomManager.getMinZoomFactor()
        maxZoomFactor = zoomManager.getMaxZoomFactor(
            for: currentCameraPosition,
            configuredMaximum: configuredZoomMaximum
        )
        availableZoomLevels = zoomManager.getAvailableZoomLevels(maximumZoomFactor: configuredZoomMaximum)
    }

    private func refreshExposureBiasState() async throws {
        let state = try await focusExposure.exposureBiasState()
        currentExposureBias = state.current
        minExposureBias = state.minimum
        maxExposureBias = state.maximum
    }

    private func refreshLivePhotoState() {
        defer { refreshAppliedSettings() }
        let state = sessionManager.livePhotoState
        isLivePhotoSupported = state.isSupported
        isLivePhotoAvailable = state.isEnabled && permissionManager.isMicrophoneAuthorized
    }

    private func refreshCapabilities() {
        defer { refreshAppliedSettings() }
        capabilities = sessionManager.capabilities
    }
}

// MARK: - Session Management

extension AGCameraManager {

    /// Replace initial preferences before setup starts. Use runtime setters after setup.
    public func configure(_ configuration: AGCameraConfiguration) throws {
        guard !isConfiguringSession, !isSessionConfigured, !sessionManager.isConfigured else {
            throw CameraError.operationFailed(operation: "Camera Configuration", reason: "Initial configuration cannot be replaced during or after session setup. Use the runtime setting methods, or create a new manager.")
        }
        self.configuration = configuration
        currentCameraPosition = configuration.defaultCameraPosition
        livePhotoMode = configuration.livePhotoMode
        photoFormat = configuration.photoFormat
        photoAspectRatio = configuration.photoAspectRatio
        flashMode = configuration.defaultFlashMode
        captureManager.flashMode = configuration.defaultFlashMode
        captureManager.photoQualityPrioritization = configuration.photoQualityPrioritization
        captureManager.photoFormat = configuration.photoFormat
        captureManager.videoCodec = configuration.videoCodec
        log.setEnabled(configuration.enableLogging)
    }

    public func setupSession() async throws {
        guard !isConfiguringSession else {
            throw CameraError.operationFailed(operation: "Camera Setup", reason: "Session setup is already in progress. Wait for it to finish before starting another setup.")
        }
        isConfiguringSession = true
        defer { isConfiguringSession = false }
        if configuration.handlePermissions {
            guard permissionManager.isCameraAuthorized else {
                let error = CameraError.permissionDenied
                reportError(error, operation: "Camera Access")
                throw error
            }
        }

        do {
            let defaults = try configuration.normalizedDefaults(log: log)
            configureCaptureFallbacks()

            if !sessionManager.isConfigured {
                currentCameraPosition = configuration.defaultCameraPosition
                let prepareLivePhoto: Bool
                if configuration.livePhotoMode == .off {
                    prepareLivePhoto = false
                } else if configuration.handlePermissions {
                    prepareLivePhoto = await permissionManager.requestMicrophonePermission()
                } else {
                    prepareLivePhoto = permissionManager.isMicrophoneAuthorized
                }
                try await sessionManager.setupSession(
                    for: currentCameraPosition,
                    preset: configuration.sessionPreset,
                    fallback: configuration.effectiveSessionPresetFallback,
                    prepareLivePhoto: prepareLivePhoto,
                    cameraFallback: configuration.fallbackPolicy(for: .cameraPosition),
                    livePhotoFallback: policy(.livePhoto)
                )
            }
            currentCameraPosition = sessionManager.currentPosition
            captureManager.startMonitoringPhotoReadiness()
            livePhotoMode = configuration.livePhotoMode
            photoFormat = configuration.photoFormat
            photoAspectRatio = configuration.photoAspectRatio
            refreshLivePhotoState()
            try sessionManager.configureVideoMirroring(
                for: currentCameraPosition,
                mirrorFrontCamera: configuration.mirrorFrontCamera,
                fallback: policy(.mirroring)
            )

            sessionManager.setPhotoQualityPrioritization(defaults.photoQualityPrioritization)
            captureManager.photoQualityPrioritization = defaults.photoQualityPrioritization
            captureManager.photoFormat = configuration.photoFormat
            captureManager.videoCodec = configuration.videoCodec
            try await focusExposure.configureDefaultModes(
                focusMode: configuration.defaultFocusMode,
                focusModeFallback: configuration.effectiveFocusModeFallback,
                exposureMode: configuration.defaultExposureMode,
                exposureFallback: configuration.fallbackPolicy(for: .exposureMode)
            )

            _ = try await zoomManager.setZoom(
                factor: defaults.defaultZoomScale,
                maximumZoomFactor: currentCameraPosition == .front ? defaults.maxFrontZoomFactor : defaults.maxBackZoomFactor,
                fallback: configuration.fallbackPolicy(for: .zoom)
            )
            refreshZoomState()
            try await refreshExposureBiasState()
            refreshCapabilities()
            try setPhotoFormat(configuration.photoFormat)
            try applyFlashMode(configuration.defaultFlashMode, fallback: configuration.fallbackPolicy(for: .flash))
            if livePhotoMode == .on, !isLivePhotoAvailable {
                if configuration.fallbackPolicy(for: .livePhoto) == .disabled {
                    if !permissionManager.isMicrophoneAuthorized { throw CameraError.microphonePermissionDenied }
                    throw CameraError.livePhotoUnavailable
                }
                log.fallback(setting: "Live Photo Mode", requested: "On", applied: "Off", reason: "Live Photos are unavailable for this camera or permission state.")
                livePhotoMode = .off
            }

            isSessionConfigured = true
            self.error = nil
        } catch {
            throw reportError(error, operation: "Camera Setup")
        }
    }

    public func startSession() { lifecycle.startSession() }
    public func stopSession() { lifecycle.stopSession() }

    public func addVideoDataOutput(_ output: AVCaptureVideoDataOutput) async throws {
        try await sessionManager.addVideoDataOutput(output)
        refreshZoomState()
        refreshCapabilities()
    }

    public func handleAppBackground() { lifecycle.background() }

    public func handleAppForeground() {
        lifecycle.foreground(hasPermission: !configuration.handlePermissions || permissionManager.isCameraAuthorized, isConfigured: isSessionConfigured)
    }

    func setViewActive(_ active: Bool) {
        if active { handleAppForeground() } else { handleAppBackground() }
    }

    func startSessionIfViewActive() { lifecycle.startSessionIfViewActive() }

    func getCaptureSession() -> AVCaptureSession {
        return sessionManager.captureSession
    }
}

// MARK: - Photo Capture

extension AGCameraManager {
    public func capturePhoto() async throws -> Data { try await photoCoordinator.capturePhoto() }
    public func capturePhotoResult() async throws -> AGCaptureResult { try await photoCoordinator.capturePhotoResult() }
    public func captureLivePhoto() async throws -> AGLivePhotoCapture { try await photoCoordinator.captureLivePhoto() }
    public func captureLivePhotoResult() async throws -> AGCaptureResult { try await photoCoordinator.captureLivePhotoResult() }
    public func captureSelectedPhoto() async throws -> AGPhotoCaptureResult { try await photoCoordinator.captureSelectedPhoto() }
    public func captureSelectedResult() async throws -> AGCaptureResult { try await photoCoordinator.captureSelectedResult() }
}

// MARK: - Live Photos

extension AGCameraManager {

    public func setLivePhotoMode(_ requestedMode: AGLivePhotoMode, fallback: AGCameraFallback? = nil) async throws {
        guard !isSwitchingCamera else { throw CameraError.cameraSwitchInProgress }
        try await applyLivePhotoMode(requestedMode, fallback: fallback)
    }

    private func applyLivePhotoMode(_ requestedMode: AGLivePhotoMode, fallback: AGCameraFallback? = nil) async throws {
        let fallbackOverride = fallback
        var mode = requestedMode
        let fallback = policy(.livePhoto, fallback)
        guard !isRecording, !isPreparingVideoRecording, !captureManager.isCapturingPhoto else {
            if fallback == .automatic { log.fallback(setting: "Live Photo Mode", requested: String(describing: requestedMode), applied: String(describing: livePhotoMode), reason: "A capture is in progress."); return }
            throw CameraError.operationFailed(operation: "Live Photo Mode Change", reason: "A photo or video capture is in progress. Wait for it to finish before changing Live Photo mode.")
        }
        guard isSessionConfigured else {
            livePhotoMode = mode
            configuration.livePhotoMode = mode
            if let fallbackOverride { configuration.fallbackOverrides[.livePhoto] = fallbackOverride }
            return
        }

        if mode == .off {
            _ = try await sessionManager.configureLivePhotoCapture(enabled: false, keepAudioInput: false)
        } else {
            let microphoneAllowed = configuration.handlePermissions
                ? await permissionManager.requestMicrophonePermission()
                : permissionManager.isMicrophoneAuthorized
            if microphoneAllowed {
                do {
                    let state = try await sessionManager.configureLivePhotoCapture(enabled: true, keepAudioInput: false)
                    if mode == .on, !state.isEnabled {
                        refreshLivePhotoState()
                        if fallback == .disabled { throw CameraError.livePhotoUnavailable }
                        mode = .off
                    }
                } catch {
                    if fallback == .disabled { throw error }
                    log.fallback(setting: "Live Photo Mode", requested: String(describing: requestedMode), applied: "Off", reason: error.localizedDescription)
                    mode = .off
                }
            } else if mode == .on {
                if fallback == .disabled { throw CameraError.microphonePermissionDenied }
                log.fallback(setting: "Live Photo Mode", requested: "On", applied: "Off", reason: "Microphone permission is unavailable.")
                mode = .off
            } else {
                _ = try await sessionManager.configureLivePhotoCapture(enabled: false, keepAudioInput: false)
            }
        }
        livePhotoMode = mode
        configuration.livePhotoMode = requestedMode
        if let fallbackOverride { configuration.fallbackOverrides[.livePhoto] = fallbackOverride }
        refreshLivePhotoState()
        refreshCapabilities()
    }
}

// MARK: - Video Recording

extension AGCameraManager {
    public func startVideoRecording() async throws -> URL { try await recordingCoordinator.startVideoRecording() }
    public func stopVideoRecording() async throws -> URL { try await recordingCoordinator.stopVideoRecording() }
    public func stopVideoRecordingResult() async throws -> AGCaptureResult { try await recordingCoordinator.stopVideoRecordingResult() }
    public func cancelVideoRecording() async throws { try await recordingCoordinator.cancelVideoRecording() }
}

// MARK: - Camera Controls

extension AGCameraManager {

    public func switchCamera(animated: Bool = true, fallback: AGCameraFallback? = nil) async throws {
        let requestedAt = ProcessInfo.processInfo.systemUptime
        defer {
            log.timing(
                "Camera switch request",
                elapsed: ProcessInfo.processInfo.systemUptime - requestedAt,
                category: "CameraManager"
            )
        }
        guard !isSwitchingCamera else {
            log.warning("Camera switch blocked - already in progress", category: "CameraManager")
            return
        }
        guard !isPreparingVideoRecording, !isFinalizingRecording, !recordingCoordinator.isCancellingRecording else {
            throw CameraError.operationFailed(operation: "Camera Switch", reason: "Wait for recording preparation, finalization, or cancellation to finish before switching cameras.")
        }

        let defaults = try configuration.normalizedDefaults(log: log)
        isSwitchingCamera = true
        let wasRecording = isRecording
        if wasRecording {
            await captureManager.setRecordingVideoPaused(true)
        }

        do {
            if animated {
                withAnimation(.easeOut(duration: 0.1)) {
                    isBlurred = true
                }
            }

            let newPosition: AVCaptureDevice.Position = (currentCameraPosition == .back) ? .front : .back

            let zoomState = try await sessionManager.switchCamera(
                to: newPosition,
                zoomFactor: defaults.defaultZoomScale,
                maximumZoomFactor: newPosition == .front
                    ? defaults.maxFrontZoomFactor
                    : defaults.maxBackZoomFactor,
                focusMode: configuration.defaultFocusMode,
                focusModeFallback: configuration.effectiveFocusModeFallback,
                exposureMode: configuration.defaultExposureMode,
                mirrorFrontCamera: configuration.mirrorFrontCamera,
                cameraFallback: policy(.cameraPosition, fallback),
                exposureFallback: policy(.exposureMode),
                zoomFallback: policy(.zoom),
                mirrorFallback: policy(.mirroring),
                preset: configuration.sessionPreset,
                presetFallback: configuration.effectiveSessionPresetFallback
            )
            if wasRecording {
                await captureManager.setRecordingVideoPaused(false)
            }

            currentCameraPosition = sessionManager.currentPosition
            captureManager.updatePhotoRotationCoordinator()
            isTorchOn = false
            if isRecording {
                do {
                    try await qualitySettings.setFrameRate(fps: configuration.videoFrameRate, fallback: policy(.frameRate))
                } catch {
                    reportError(error, operation: "Frame Rate Change")
                }
                try await qualitySettings.applyVideoStabilizationMode(fallback: policy(.videoStabilization))
            }
            refreshZoomState()
            try await refreshExposureBiasState()
            if configuration.livePhotoMode != .off, !isRecording {
                try await applyLivePhotoMode(configuration.livePhotoMode)
            }
            refreshLivePhotoState()
            refreshCapabilities()
            try setPhotoFormat(configuration.photoFormat)
            try applyFlashMode(configuration.defaultFlashMode, fallback: policy(.flash))
            onCameraPositionChanged?(currentCameraPosition)
            onZoomChanged?(currentZoomFactor)
            if let settingsError = zoomState.settingsError {
                reportError(settingsError, operation: "Camera Settings Update")
            }

            if animated {
                withAnimation(.easeIn(duration: 0.15)) {
                    isBlurred = false
                }
            }

            isSwitchingCamera = false
        } catch {
            isBlurred = false
            currentCameraPosition = sessionManager.currentPosition
            isSessionConfigured = sessionManager.isConfigured
            refreshZoomState()
            refreshCapabilities()
            if wasRecording {
                await captureManager.setRecordingVideoPaused(false)
            }
            isSwitchingCamera = false
            throw reportError(error, operation: "Camera Setup")
        }
    }

    /// Compatibility form: failures are reported through `error` and callbacks.
    public func setFlashMode(_ mode: AVCaptureDevice.FlashMode, fallback: AGCameraFallback? = nil) {
        do { try updateFlashMode(mode, fallback: fallback) }
        catch { reportError(error, operation: "Flash Mode Change") }
    }

    /// Throwing form for custom controls. The caller owns handling a thrown failure.
    public func updateFlashMode(_ mode: AVCaptureDevice.FlashMode, fallback: AGCameraFallback? = nil) throws {
        defer { refreshAppliedSettings() }
        try applyFlashMode(mode, fallback: policy(.flash, fallback))
        if let fallback { configuration.fallbackOverrides[.flash] = fallback }
        configuration.defaultFlashMode = mode
    }

    public func toggleFlash() {
        let newMode: AVCaptureDevice.FlashMode
        switch flashMode {
        case .off:
            newMode = .auto
        case .auto:
            newMode = .on
        case .on:
            newMode = .off
        @unknown default:
            newMode = .off
        }

        setFlashMode(newMode)
    }

    public var isFlashAvailable: Bool {
        deviceControl.isFlashAvailable
    }

    public func setTorch(enabled: Bool, fallback: AGCameraFallback? = nil) async throws {
        defer { refreshAppliedSettings() }
        isTorchOn = try await deviceControl.setTorch(enabled: enabled, level: configuration.torchLevel, fallback: policy(.torch, fallback))
    }

    public func openTorch() async throws {
        try await setTorch(enabled: true)
    }

    public func closeTorch() async throws {
        try await setTorch(enabled: false)
    }

    public func setTorch(level requestedLevel: Float, fallback: AGCameraFallback? = nil) async throws {
        defer { refreshAppliedSettings() }
        let fallbackOverride = fallback
        let fallback = policy(.torch, fallback)
        let level = Float(try fallback.number(Double(requestedLevel), default: 1, range: 0...1, name: "Torch Level", log: log))
        isTorchOn = try await deviceControl.setTorch(enabled: level > 0, level: level, fallback: fallback)
        configuration.torchLevel = requestedLevel
        if let fallbackOverride { configuration.fallbackOverrides[.torch] = fallbackOverride }
    }

    public func toggleTorch() async throws {
        if isTorchOn {
            try await closeTorch()
        } else {
            try await openTorch()
        }
    }

    public func setOutputType(_ type: AGOutputType) {
        outputType = type
    }
}

// MARK: - Focus & Exposure

extension AGCameraManager {

    public func setFocus(at point: CGPoint, fallback: AGCameraFallback? = nil) async throws {
        defer { refreshAppliedSettings() }
        try await focusExposure.setFocus(at: point, fallback: policy(.focusPoint, fallback))
    }

    public func setExposure(at point: CGPoint, fallback: AGCameraFallback? = nil) async throws {
        defer { refreshAppliedSettings() }
        try await focusExposure.setExposure(at: point, fallback: policy(.exposurePoint, fallback))
    }

    public func setExposureBias(_ bias: Float, fallback: AGCameraFallback? = nil) async throws {
        defer { refreshAppliedSettings() }
        guard !isSwitchingCamera else { throw CameraError.cameraSwitchInProgress }
        currentExposureBias = try await focusExposure.setExposureBias(bias, fallback: policy(.exposureBias, fallback))
    }

    public func setFocusAndExposure(at point: CGPoint, fallback: AGCameraFallback? = nil) async throws {
        defer { refreshAppliedSettings() }
        currentExposureBias = try await focusExposure.setFocusAndExposure(at: point, focusFallback: policy(.focusPoint, fallback), exposureFallback: policy(.exposurePoint, fallback))
    }

    func focusAndResetExposure(at point: CGPoint) async throws {
        currentExposureBias = try await focusExposure.setFocusAndExposure(at: point, resetExposureBias: true, focusFallback: policy(.focusPoint), exposureFallback: policy(.exposurePoint))
    }

    public func setFocusMode(_ mode: AVCaptureDevice.FocusMode, fallback: AGCameraFallback? = nil) async throws {
        defer { refreshAppliedSettings() }
        try await focusExposure.setFocusMode(mode, fallback: fallback ?? configuration.effectiveFocusModeFallback)
    }

    public func setExposureMode(_ mode: AVCaptureDevice.ExposureMode, fallback: AGCameraFallback? = nil) async throws {
        defer { refreshAppliedSettings() }
        try await focusExposure.setExposureMode(mode, fallback: policy(.exposureMode, fallback))
    }

    public func lockExposureAndFocus(fallback: AGCameraFallback? = nil) async throws {
        defer { refreshAppliedSettings() }
        try await focusExposure.lockExposureAndFocus(focusFallback: policy(.focusMode, fallback), exposureFallback: policy(.exposureMode, fallback))
    }

    public func resetFocusAndExposure(fallback: AGCameraFallback? = nil) async throws {
        defer { refreshAppliedSettings() }
        let focusFallback: AGFocusModeFallback = fallback.map { $0 == .disabled ? .disabled : .automatic } ?? configuration.effectiveFocusModeFallback
        try await focusExposure.resetFocusAndExposure(focusFallback: focusFallback, exposureFallback: policy(.exposureMode, fallback))
    }
}

// MARK: - Zoom Controls

extension AGCameraManager {

    func estimatedFocalLengthIn35mmFilm(for zoomFactor: CGFloat) -> Int? {
        zoomManager.estimatedFocalLengthIn35mmFilm(for: zoomFactor)
    }

    func physicalLensFocalLengthIn35mmFilm(at zoomFactor: CGFloat) -> Int? {
        zoomManager.physicalLensFocalLengthIn35mmFilm(at: zoomFactor)
    }

    public func setZoom(factor: CGFloat, fallback: AGCameraFallback? = nil) async throws {
        guard !Task.isCancelled else { return }
        zoomCommandID += 1
        let commandID = zoomCommandID
        try await zoomManager.setZoom(
            factor: factor,
            maximumZoomFactor: configuredZoomMaximum,
            fallback: policy(.zoom, fallback)
        )
        guard !Task.isCancelled, commandID == zoomCommandID else { return }
        refreshZoomState()
        onZoomChanged?(currentZoomFactor)
    }

    public func updateZoomInteractively(scale: CGFloat, isGestureEnded: Bool) async throws {
        guard !Task.isCancelled else { return }
        zoomCommandID += 1
        let commandID = zoomCommandID
        let newZoom = lastZoomFactor * scale
        let maxZoom = zoomManager.getMaxZoomFactor(for: currentCameraPosition, configuredMaximum: configuredZoomMaximum)
        let minZoom = zoomManager.getMinZoomFactor()
        let clampedZoom = min(max(newZoom, minZoom), maxZoom)

        let applied = try await zoomManager.setZoom(
            factor: clampedZoom,
            maximumZoomFactor: configuredZoomMaximum
        )
        guard !Task.isCancelled, commandID == zoomCommandID else { return }
        currentZoomFactor = applied
        onZoomChanged?(currentZoomFactor)

        if isGestureEnded {
            refreshZoomState()
        }
    }
}

// MARK: - Quality Settings

extension AGCameraManager {

    /// Prefer a preset, optionally trying automatic or explicitly ordered alternatives.
    public func setSessionPreset(_ preset: AVCaptureSession.Preset, fallback: AGSessionPresetFallback? = nil) async throws {
        try requireIdleCapturePipeline("Session Preset Change")
        let fallbackOverride = fallback
        let fallback = fallback ?? configuration.effectiveSessionPresetFallback
        try await qualitySettings.setSessionPreset(preset, fallback: fallback)
        configuration.sessionPreset = preset
        if let fallbackOverride {
            configuration.sessionPresetFallback = fallbackOverride
            configuration.fallbackOverrides[.sessionPreset] = fallbackOverride == .disabled ? .disabled : .automatic
        }
        refreshZoomState()
        if livePhotoMode != .off, permissionManager.isMicrophoneAuthorized, !isRecording {
            _ = try? await sessionManager.configureLivePhotoCapture(enabled: true, keepAudioInput: false)
        }
        refreshLivePhotoState()
        refreshCapabilities()
    }

    /// Compatibility form: failures are reported through `error` and callbacks.
    public func setPhotoQualityPrioritization(_ prioritization: AVCapturePhotoOutput.QualityPrioritization, fallback: AGCameraFallback? = nil) {
        do { try updatePhotoQualityPrioritization(prioritization, fallback: fallback) }
        catch { reportError(error, operation: "Photo Quality Change") }
    }

    public func updatePhotoQualityPrioritization(_ prioritization: AVCapturePhotoOutput.QualityPrioritization, fallback: AGCameraFallback? = nil) throws {
        defer { refreshAppliedSettings() }
        try requireIdleCapturePipeline("Photo Quality Change")
        let resolved = try policy(.photoQuality, fallback).resolve(prioritization, alternatives: [.balanced, .speed], name: "Photo Quality", isSupported: { [.quality, .balanced, .speed].contains($0) }, log: log)
        qualitySettings.setPhotoQualityPrioritization(resolved)
        captureManager.photoQualityPrioritization = resolved
        configuration.photoQualityPrioritization = prioritization
        if let fallback { configuration.fallbackOverrides[.photoQuality] = fallback }
    }

    public func setPhotoFormat(_ requested: AGPhotoFormat, fallback: AGCameraFallback? = nil) throws {
        defer { refreshAppliedSettings() }
        let fallbackOverride = fallback
        let fallback = policy(.photoFormat, fallback)
        var format = requested
        guard !captureManager.isCapturingPhoto else {
            if fallback == .automatic { log.fallback(setting: "Photo Format", requested: requested.rawValue, applied: photoFormat.rawValue, reason: "A photo is being captured."); return }
            throw CameraError.operationFailed(operation: "Photo Format Change", reason: "A photo is being captured. Wait for it to finish before changing the photo format.")
        }
        if let capabilities, !capabilities.supportedPhotoFormats.contains(format) {
            if fallback == .disabled { throw CameraError.unsupportedSetting(name: "Photo Format", value: format.rawValue) }
            log.fallback(setting: "Photo Format", requested: requested.rawValue, applied: "Automatic", reason: "The requested photo format is unsupported.")
            format = .automatic
        }
        if let fallbackOverride { configuration.fallbackOverrides[.photoFormat] = fallbackOverride }
        captureManager.photoFormatFallback = fallback
        photoFormat = format
        captureManager.photoFormat = format
        configuration.photoFormat = requested
    }

    public func setPhotoAspectRatio(_ ratio: AGPhotoAspectRatio, fallback: AGCameraFallback? = nil) {
        if let fallback { configuration.fallbackOverrides[.photoAspectRatio] = fallback }
        photoAspectRatio = ratio
        configuration.photoAspectRatio = ratio
    }

    public func setVideoCodec(_ codec: AVVideoCodecType?, fallback: AGCameraFallback? = nil) {
        if let fallback { configuration.fallbackOverrides[.videoCodec] = fallback }
        captureManager.videoCodecFallback = policy(.videoCodec)
        configuration.videoCodec = codec
        captureManager.videoCodec = codec
    }

    public func setLoggingEnabled(_ enabled: Bool) {
        configuration.enableLogging = enabled
        log.setEnabled(enabled)
    }

    public var currentSessionPreset: AVCaptureSession.Preset {
        qualitySettings.currentSessionPreset
    }

    public var supportedSessionPresets: [AVCaptureSession.Preset] {
        qualitySettings.supportedSessionPresets
    }

    /// Compatibility form: failures are reported through `error` and callbacks.
    public func setVideoStabilizationMode(_ mode: AVCaptureVideoStabilizationMode, fallback: AGCameraFallback? = nil) async {
        do { try await updateVideoStabilizationMode(mode, fallback: fallback) }
        catch { reportError(error, operation: "Video Stabilization Change") }
    }

    public func updateVideoStabilizationMode(_ mode: AVCaptureVideoStabilizationMode, fallback: AGCameraFallback? = nil) async throws {
        try requireIdleCapturePipeline("Video Stabilization Change")
        try await qualitySettings.setVideoStabilizationMode(mode, fallback: policy(.videoStabilization, fallback))
        if let fallback { configuration.fallbackOverrides[.videoStabilization] = fallback }
    }

    public func setFrameRate(fps: Int32, fallback: AGCameraFallback? = nil) async throws {
        try requireIdleCapturePipeline("Frame Rate Change")
        try await qualitySettings.setFrameRate(fps: fps, fallback: policy(.frameRate, fallback))
        configuration.videoFrameRate = fps
        if let fallback { configuration.fallbackOverrides[.frameRate] = fallback }
        refreshZoomState()
        refreshCapabilities()
    }
}

// MARK: - Photo Library

extension AGCameraManager {

    public func savePhotoToLibrary(_ data: Data) async throws {
        try await mediaLibrary.savePhotoToLibrary(data)
    }

    public func saveLivePhotoToLibrary(_ capture: AGLivePhotoCapture) async throws {
        try await mediaLibrary.saveLivePhotoToLibrary(capture)
    }

    public func saveVideoToLibrary(url: URL) async throws {
        try await mediaLibrary.saveVideoToLibrary(url: url)
    }
}

// MARK: - Presentation

extension AGCameraManager {

    public var flashIconName: String {
        Self.flashIconName(for: flashMode)
    }

    static func flashIconName(for mode: AVCaptureDevice.FlashMode) -> String {
        switch mode {
        case .off:
            return "bolt.slash"
        case .on:
            return "bolt.fill"
        case .auto:
            return "bolt.badge.automatic"
        @unknown default:
            return "bolt.slash"
        }
    }

    public var formattedRecordingDuration: String {
        let totalSeconds = Int(recordingDuration)
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
    }
}
