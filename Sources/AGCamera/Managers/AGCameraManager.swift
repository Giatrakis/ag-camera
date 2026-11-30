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

    public internal(set) var currentCameraPosition: AVCaptureDevice.Position = .back
    public private(set) var flashMode: AVCaptureDevice.FlashMode = .off
    public private(set) var isSessionRunning = false
    public private(set) var isSessionConfigured = false
    public private(set) var error: CameraError?
    public private(set) var isRecording = false
    public private(set) var isPreparingVideoRecording = false
    public private(set) var livePhotoMode: AGLivePhotoMode = .off
    public private(set) var photoFormat: AGPhotoFormat = .automatic
    public private(set) var photoAspectRatio: AGPhotoAspectRatio = .fourThree
    public private(set) var isLivePhotoSupported = false
    public private(set) var isLivePhotoAvailable = false
    public private(set) var capabilities: AGCameraCapabilities?
    public private(set) var photoCaptureReadiness: AVCapturePhotoOutput.CaptureReadiness = .sessionNotRunning
    public private(set) var recordingDuration: TimeInterval = 0.0
    public private(set) var currentZoomFactor: CGFloat = 1.0
    public private(set) var lastZoomFactor: CGFloat = 1.0
    public private(set) var minZoomFactor: CGFloat = 1.0
    public private(set) var maxZoomFactor: CGFloat = 1.0
    public private(set) var availableZoomLevels: [CGFloat] = [1.0]
    public private(set) var currentExposureBias: Float = 0
    public private(set) var minExposureBias: Float = 0
    public private(set) var maxExposureBias: Float = 0
    public private(set) var isTorchOn = false
    public private(set) var isSwitchingCamera = false
    public var outputType: AGOutputType = .photo

    // Observable state for reactive UI
    public var capturedImage: UIImage?
    public var lastVideoURL: URL?
    public private(set) var lastStartedVideoURL: URL?
    public private(set) var lastStoppedVideoURL: URL?
    public var lastCapturedPhotoData: Data?
    public private(set) var lastCapturedLivePhoto: AGLivePhotoCapture?

    // Camera switch animation state
    public var isBlurred: Bool = false
    public var flipRotation: Double = 0
    public var transitionSnapshot: UIImage?

    // Callback handlers for events
    public var onPhotoCapture: ((UIImage) -> Void)?
    public var onLivePhotoCapture: ((AGLivePhotoCapture) -> Void)?
    public var onVideoStarted: ((URL) -> Void)?
    public var onVideoStopped: ((URL) -> Void)?
    public var onCameraPositionChanged: ((AVCaptureDevice.Position) -> Void)?
    public var onZoomChanged: ((CGFloat) -> Void)?
    public var onFlashModeChanged: ((AVCaptureDevice.FlashMode) -> Void)?
    public var onError: ((CameraError) -> Void)?

    let sessionManager: AGSessionManager
    private let captureManager: AGCaptureManager
    private let deviceControl: AGDeviceControlManager
    private let focusExposure: AGFocusExposureManager
    private let zoomManager: AGZoomManager
    private let qualitySettings: AGQualitySettingsManager
    private let mediaLibrary: AGMediaLibraryManager
    private var sessionCommandID = 0
    private var isSessionStartQueued = false
    private var isViewActive = true
    private var runningObservation: NSKeyValueObservation?
    private var interruptionObservation: NSKeyValueObservation?
    private var observedIsRunning = false
    private var observedIsInterrupted = false
    private var zoomCommandID = 0
    @ObservationIgnored let log: AGCameraLog

    public var configuration: AGCameraConfiguration
    public let permissionManager: AGPermissionManager

    public var isPhotoCaptureReady: Bool {
        isSessionRunning
            && !isSwitchingCamera
            && photoCaptureReadiness == .ready
            && (capabilities?.supportedPhotoFormats.contains(photoFormat) == true)
            && (livePhotoMode != .on || isLivePhotoAvailable)
    }

    private var configuredZoomMaximum: CGFloat {
        currentCameraPosition == .front
            ? configuration.maxFrontZoomFactor
            : configuration.maxBackZoomFactor
    }

    public init(configuration suppliedConfiguration: AGCameraConfiguration? = nil) {
        let configuration = suppliedConfiguration ?? .default
        self.configuration = configuration
        self.permissionManager = AGPermissionManager()
        self.currentCameraPosition = configuration.defaultCameraPosition
        self.livePhotoMode = configuration.livePhotoMode
        self.photoFormat = configuration.photoFormat
        self.photoAspectRatio = configuration.photoAspectRatio
        let log = AGCameraLog(enabled: configuration.enableLogging)
        self.log = log

        self.sessionManager = AGSessionManager(permissionManager: permissionManager, log: log)
        self.captureManager = AGCaptureManager(sessionManager: sessionManager, log: log)
        self.deviceControl = AGDeviceControlManager(sessionManager: sessionManager, log: log)
        self.focusExposure = AGFocusExposureManager(sessionManager: sessionManager, log: log)
        self.zoomManager = AGZoomManager(sessionManager: sessionManager, log: log)
        self.qualitySettings = AGQualitySettingsManager(sessionManager: sessionManager)
        self.mediaLibrary = AGMediaLibraryManager(permissionManager: permissionManager)

        super.init()

        let session = sessionManager.captureSession
        runningObservation = session.observe(\.isRunning, options: [.initial, .new]) { [weak self] _, change in
            let isRunning = change.newValue ?? false
            DispatchQueue.main.async { [weak self] in
                self?.observedIsRunning = isRunning
                self?.updateObservedSessionState()
            }
        }
        interruptionObservation = session.observe(\.isInterrupted, options: [.initial, .new]) { [weak self] _, change in
            let isInterrupted = change.newValue ?? false
            DispatchQueue.main.async { [weak self] in
                self?.observedIsInterrupted = isInterrupted
                self?.updateObservedSessionState()
            }
        }

        // Apply default flash mode
        self.flashMode = configuration.defaultFlashMode
        self.captureManager.flashMode = configuration.defaultFlashMode
        self.captureManager.photoQualityPrioritization = configuration.photoQualityPrioritization
        self.captureManager.photoFormat = configuration.photoFormat
        self.captureManager.videoCodec = configuration.videoCodec

        captureManager.onRecordingStateChanged = { [weak self] isRecording, duration in
            guard let self = self else { return }
            Task { @MainActor in
                withAnimation {
                    self.isRecording = isRecording
                    self.recordingDuration = duration
                }
            }
        }
        captureManager.onPhotoReadinessChanged = { [weak self] readiness in
            self?.photoCaptureReadiness = readiness
        }
    }

    @discardableResult
    private func reportError(_ failure: Error, operation: String) -> CameraError {
        let cameraError = CameraError.wrapping(failure, operation: operation)
        error = cameraError
        onError?(cameraError)
        return cameraError
    }

    private func policy(_ setting: AGCameraSetting, _ override: AGCameraFallback? = nil) -> AGCameraFallback {
        override ?? configuration.fallbackPolicy(for: setting)
    }

    private func configureCaptureFallbacks() {
        captureManager.photoFormatFallback = policy(.photoFormat)
        captureManager.flashFallback = policy(.flash)
        captureManager.photoQualityFallback = policy(.photoQuality)
        captureManager.videoCodecFallback = policy(.videoCodec)
    }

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

    private func updateObservedSessionState() {
        isSessionRunning = observedIsRunning && !observedIsInterrupted && isViewActive
    }

    private func refreshZoomState() {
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
        let state = sessionManager.livePhotoState
        isLivePhotoSupported = state.isSupported
        isLivePhotoAvailable = state.isEnabled && permissionManager.isMicrophoneAuthorized
    }

    private func refreshCapabilities() {
        capabilities = sessionManager.capabilities
    }
}

// MARK: - Session Management

extension AGCameraManager {

    public func setupSession() async throws {
        if configuration.handlePermissions {
            guard permissionManager.isCameraAuthorized else {
                let error = CameraError.permissionDenied
                reportError(error, operation: "Camera Access")
                throw error
            }
        }

        do {
            try configuration.normalizeNumericSettings(log: log)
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

            sessionManager.setPhotoQualityPrioritization(configuration.photoQualityPrioritization)
            captureManager.photoQualityPrioritization = configuration.photoQualityPrioritization
            captureManager.photoFormat = configuration.photoFormat
            captureManager.videoCodec = configuration.videoCodec
            try await focusExposure.configureDefaultModes(
                focusMode: configuration.defaultFocusMode,
                focusModeFallback: configuration.effectiveFocusModeFallback,
                exposureMode: configuration.defaultExposureMode,
                exposureFallback: configuration.fallbackPolicy(for: .exposureMode)
            )

            _ = try await zoomManager.setZoom(
                factor: configuration.defaultZoomScale,
                maximumZoomFactor: configuredZoomMaximum,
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
                log.warning("Live Photos unavailable; using still photos", category: "Fallback")
                livePhotoMode = .off
            }

            isSessionConfigured = true
            self.error = nil
        } catch {
            throw reportError(error, operation: "Camera Setup")
        }
    }

    public func startSession() {
        guard !isSessionStartQueued else { return }
        isSessionStartQueued = true
        sessionCommandID += 1
        let commandID = sessionCommandID
        sessionManager.startSession { [weak self] isRunning in
            Task { @MainActor [weak self] in
                guard let self, self.sessionCommandID == commandID else { return }
                self.isSessionStartQueued = false
                self.observedIsRunning = isRunning
                self.updateObservedSessionState()
            }
        }
    }

    public func stopSession() {
        isSessionStartQueued = false
        sessionCommandID += 1
        let commandID = sessionCommandID
        sessionManager.stopSession { [weak self] isRunning in
            Task { @MainActor [weak self] in
                guard let self, self.sessionCommandID == commandID else { return }
                self.observedIsRunning = isRunning
                self.updateObservedSessionState()
            }
        }
    }

    public func addVideoDataOutput(_ output: AVCaptureVideoDataOutput) async throws {
        try await sessionManager.addVideoDataOutput(output)
        refreshZoomState()
        refreshCapabilities()
    }

    public func handleAppBackground() {
        isViewActive = false
        updateObservedSessionState()
        stopSession()
    }

    public func handleAppForeground() {
        isViewActive = true
        updateObservedSessionState()
        let hasPermission = configuration.handlePermissions ? permissionManager.isCameraAuthorized : true
        if hasPermission && isSessionConfigured {
            startSession()
        }
    }

    func setViewActive(_ active: Bool) {
        if active {
            handleAppForeground()
        } else {
            handleAppBackground()
        }
    }

    func startSessionIfViewActive() {
        guard isViewActive else { return }
        startSession()
    }

    func getCaptureSession() -> AVCaptureSession {
        return sessionManager.captureSession
    }
}

// MARK: - Photo Capture

extension AGCameraManager {

    public func capturePhoto() async throws -> Data {
        guard !isSwitchingCamera else {
            log.warning("Photo capture blocked - camera switch in progress", category: "CameraManager")
            throw CameraError.cameraSwitchInProgress
        }

        configureCaptureFallbacks()
        let data: Data
        do {
            let rawData = try await captureManager.capturePhoto()
            let aspectRatio = photoAspectRatio
            let fallback = policy(.photoAspectRatio)
            data = try await Task.detached(priority: .userInitiated) {
                try AGPhotoAspectProcessor.crop(rawData, to: aspectRatio, fallback: fallback)
            }.value
        } catch {
            throw reportError(error, operation: "Photo Capture")
        }

        // Set observable state for reactive UI
        lastCapturedPhotoData = data
        if let image = UIImage(data: data) {
            capturedImage = image
            onPhotoCapture?(image)
        }

        return data
    }

    public func captureLivePhoto() async throws -> AGLivePhotoCapture {
        guard !isSwitchingCamera else { throw CameraError.cameraSwitchInProgress }
        guard livePhotoMode != .off else { throw CameraError.operationFailed(operation: "Live Photo Capture", reason: "Live Photos are turned off. Enable Live Photo mode before capturing a Live Photo.") }
        guard permissionManager.isMicrophoneAuthorized else { throw CameraError.microphonePermissionDenied }
        guard isLivePhotoAvailable else { throw CameraError.livePhotoUnavailable }

        configureCaptureFallbacks()
        do {
            let rawCapture = try await captureManager.captureLivePhoto()
            let aspectRatio = photoAspectRatio
            let fallback = policy(.photoAspectRatio)
            let data = try await Task.detached(priority: .userInitiated) {
                try AGPhotoAspectProcessor.crop(rawCapture.photoData, to: aspectRatio, fallback: fallback)
            }.value
            let capture = AGLivePhotoCapture(
                photoData: data,
                pairedVideoURL: rawCapture.pairedVideoURL
            )
            lastCapturedLivePhoto = capture
            onLivePhotoCapture?(capture)
            return capture
        } catch {
            throw reportError(error, operation: "Photo Capture")
        }
    }

    public func captureSelectedPhoto() async throws -> AGPhotoCaptureResult {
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
            if fallback == .automatic { log.warning("Live Photo mode change skipped during capture", category: "Fallback"); return }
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
                    log.warning("Live Photo setup unavailable; using still photos: \(error.localizedDescription)", category: "Fallback")
                    mode = .off
                }
            } else if mode == .on {
                if fallback == .disabled { throw CameraError.microphonePermissionDenied }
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

    public func startVideoRecording() async throws -> URL {
        guard !isSwitchingCamera else {
            log.warning("Video recording blocked - camera switch in progress", category: "CameraManager")
            throw CameraError.cameraSwitchInProgress
        }
        guard !isPreparingVideoRecording else { throw CameraError.operationFailed(operation: "Video Recording Start", reason: "Video recording is already being prepared. Wait for preparation to finish.") }
        isPreparingVideoRecording = true
        defer { isPreparingVideoRecording = false }

        let savedZoom = currentZoomFactor

        guard await permissionManager.requestMicrophonePermission() else {
            reportError(CameraError.microphonePermissionDenied, operation: "Microphone Access")
            throw CameraError.microphonePermissionDenied
        }
        do {
            try await sessionManager.prepareVideoRecording(
                videoOutput: captureManager.recordingVideoOutput,
                audioOutput: captureManager.recordingAudioOutput,
                mirrorFrontCamera: configuration.mirrorFrontCamera,
                mirrorFallback: policy(.mirroring)
            )
            refreshCapabilities()
        } catch {
            throw reportError(error, operation: "Video Recording")
        }
        try await qualitySettings.applyVideoStabilizationMode(fallback: policy(.videoStabilization))

        do {
            try await qualitySettings.setFrameRate(fps: configuration.videoFrameRate, fallback: policy(.frameRate))
        } catch {
            throw reportError(error, operation: "Camera Settings Update")
        }

        _ = try? await zoomManager.setZoom(
            factor: savedZoom,
            maximumZoomFactor: configuredZoomMaximum
        )
        refreshZoomState()
        refreshCapabilities()
        configureCaptureFallbacks()
        captureManager.videoCodec = configuration.videoCodec

        let url: URL
        do {
            url = try await captureManager.startVideoRecording()
        } catch {
            throw reportError(error, operation: "Video Recording")
        }
        lastVideoURL = url
        lastStartedVideoURL = url
        onVideoStarted?(url)
        return url
    }

    public func stopVideoRecording() async throws -> URL {
        let url: URL
        do {
            url = try await captureManager.stopVideoRecording()
        } catch {
            throw reportError(error, operation: "Video Recording")
        }
        _ = try? await sessionManager.configureLivePhotoCapture(
            enabled: livePhotoMode != .off && permissionManager.isMicrophoneAuthorized,
            keepAudioInput: false
        )
        refreshLivePhotoState()
        refreshCapabilities()
        lastVideoURL = url
        lastStoppedVideoURL = url
        onVideoStopped?(url)
        return url
    }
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
        guard !isPreparingVideoRecording else {
            log.warning("Camera switch blocked - recording is starting", category: "CameraManager")
            return
        }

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
                zoomFactor: configuration.defaultZoomScale,
                maximumZoomFactor: newPosition == .front
                    ? configuration.maxFrontZoomFactor
                    : configuration.maxBackZoomFactor,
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

    public func setFlashMode(_ mode: AVCaptureDevice.FlashMode, fallback: AGCameraFallback? = nil) {
        do {
            try applyFlashMode(mode, fallback: policy(.flash, fallback))
            if let fallback { configuration.fallbackOverrides[.flash] = fallback }
        }
        catch { reportError(error, operation: "Flash Mode Change") }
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
        isTorchOn = try await deviceControl.setTorch(enabled: enabled, level: configuration.torchLevel, fallback: policy(.torch, fallback))
    }

    public func openTorch() async throws {
        try await setTorch(enabled: true)
    }

    public func closeTorch() async throws {
        try await setTorch(enabled: false)
    }

    public func setTorch(level: Float, fallback: AGCameraFallback? = nil) async throws {
        let fallbackOverride = fallback
        let fallback = policy(.torch, fallback)
        let level = Float(try fallback.number(Double(level), default: 1, range: 0...1, name: "Torch Level", log: log))
        isTorchOn = try await deviceControl.setTorch(enabled: level > 0, level: level, fallback: fallback)
        configuration.torchLevel = level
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
        try await focusExposure.setFocus(at: point, fallback: policy(.focusPoint, fallback))
    }

    public func setExposure(at point: CGPoint, fallback: AGCameraFallback? = nil) async throws {
        try await focusExposure.setExposure(at: point, fallback: policy(.exposurePoint, fallback))
    }

    public func setExposureBias(_ bias: Float, fallback: AGCameraFallback? = nil) async throws {
        guard !isSwitchingCamera else { throw CameraError.cameraSwitchInProgress }
        currentExposureBias = try await focusExposure.setExposureBias(bias, fallback: policy(.exposureBias, fallback))
    }

    public func setFocusAndExposure(at point: CGPoint, fallback: AGCameraFallback? = nil) async throws {
        currentExposureBias = try await focusExposure.setFocusAndExposure(at: point, focusFallback: policy(.focusPoint, fallback), exposureFallback: policy(.exposurePoint, fallback))
    }

    func focusAndResetExposure(at point: CGPoint) async throws {
        currentExposureBias = try await focusExposure.setFocusAndExposure(at: point, resetExposureBias: true, focusFallback: policy(.focusPoint), exposureFallback: policy(.exposurePoint))
    }

    public func setFocusMode(_ mode: AVCaptureDevice.FocusMode, fallback: AGFocusModeFallback? = nil) async throws {
        try await focusExposure.setFocusMode(mode, fallback: fallback ?? configuration.effectiveFocusModeFallback)
    }

    public func setExposureMode(_ mode: AVCaptureDevice.ExposureMode, fallback: AGCameraFallback? = nil) async throws {
        try await focusExposure.setExposureMode(mode, fallback: policy(.exposureMode, fallback))
    }

    public func lockExposureAndFocus(fallback: AGCameraFallback? = nil) async throws {
        try await focusExposure.lockExposureAndFocus(focusFallback: policy(.focusMode, fallback), exposureFallback: policy(.exposureMode, fallback))
    }

    public func resetFocusAndExposure(fallback: AGCameraFallback? = nil) async throws {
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

    public func setPhotoQualityPrioritization(_ prioritization: AVCapturePhotoOutput.QualityPrioritization, fallback: AGCameraFallback? = nil) {
        do {
            let resolved = try policy(.photoQuality, fallback).resolve(prioritization, alternatives: [.balanced, .speed], name: "Photo Quality", isSupported: { [.quality, .balanced, .speed].contains($0) }, log: log)
            qualitySettings.setPhotoQualityPrioritization(resolved)
            captureManager.photoQualityPrioritization = resolved
            configuration.photoQualityPrioritization = resolved
            if let fallback { configuration.fallbackOverrides[.photoQuality] = fallback }
        } catch { reportError(error, operation: "Photo Quality Change") }
    }

    public func setPhotoFormat(_ requested: AGPhotoFormat, fallback: AGCameraFallback? = nil) throws {
        let fallbackOverride = fallback
        let fallback = policy(.photoFormat, fallback)
        var format = requested
        guard !captureManager.isCapturingPhoto else {
            if fallback == .automatic { log.warning("Photo format change skipped during capture", category: "Fallback"); return }
            throw CameraError.operationFailed(operation: "Photo Format Change", reason: "A photo is being captured. Wait for it to finish before changing the photo format.")
        }
        if let capabilities, !capabilities.supportedPhotoFormats.contains(format) {
            if fallback == .disabled { throw CameraError.unsupportedSetting(name: "Photo Format", value: format.rawValue) }
            log.warning("Photo format unavailable; using automatic format", category: "Fallback")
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

    public func setVideoStabilizationMode(_ mode: AVCaptureVideoStabilizationMode, fallback: AGCameraFallback? = nil) async {
        do {
            try await qualitySettings.setVideoStabilizationMode(mode, fallback: policy(.videoStabilization, fallback))
            if let fallback { configuration.fallbackOverrides[.videoStabilization] = fallback }
        } catch { reportError(error, operation: "Video Stabilization Change") }
    }

    public func setFrameRate(fps: Int32, fallback: AGCameraFallback? = nil) async throws {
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
