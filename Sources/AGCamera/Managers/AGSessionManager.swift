import AVFoundation

struct AGZoomState: Sendable {
    let factor: CGFloat
    let minimum: CGFloat
    let maximum: CGFloat
    let settingsError: CameraError?
}

struct AGLivePhotoState: Sendable {
    let isSupported: Bool
    let isEnabled: Bool
}

// The caller configures the output before registration; only this queue changes its session membership.
// Remove this wrapper when AVFoundation output types become Sendable.
private struct QueuedVideoDataOutput: @unchecked Sendable {
    let value: AVCaptureVideoDataOutput
}

// The session queue alone changes output membership; remove when AVFoundation outputs are Sendable.
private struct QueuedRecordingOutputs: @unchecked Sendable {
    let video: AVCaptureVideoDataOutput
    let audio: AVCaptureAudioDataOutput
}

@MainActor
final class AGSessionManager {
    private let worker: CameraSessionWorker
    private let log: AGCameraLog
    private let permissionManager: AGPermissionManager
    private var isSwitchingCamera = false

    func appliedSettings(flash: AVCaptureDevice.FlashMode, format: AGPhotoFormat, livePhoto: AGLivePhotoMode,
                         audio: Bool, output: AGRecordingOutputSettings?, captureMetadata: AGCaptureMetadata?) -> AGCameraAppliedSettings? {
        worker.appliedSettings(flash: flash, format: format, livePhoto: livePhoto, audio: audio, output: output, captureMetadata: captureMetadata)
    }

    var captureSession: AVCaptureSession { worker.captureSession }
    var videoDeviceInput: AVCaptureDeviceInput? { worker.videoDeviceInput }
    var audioDeviceInput: AVCaptureDeviceInput? { worker.audioDeviceInput }
    var photoOutput: AVCapturePhotoOutput? { worker.photoOutput }
    var livePhotoState: AGLivePhotoState { worker.livePhotoState }
    var currentDevice: AVCaptureDevice? { worker.currentDevice }
    var currentPosition: AVCaptureDevice.Position { worker.currentPosition }
    var isConfigured: Bool { worker.isConfigured }
    var currentSessionPreset: AVCaptureSession.Preset { worker.currentSessionPreset }
    var supportedSessionPresets: [AVCaptureSession.Preset] { worker.supportedSessionPresets }
    var capabilities: AGCameraCapabilities? { worker.capabilities }

    init(permissionManager: AGPermissionManager, log: AGCameraLog) {
        self.log = log
        self.permissionManager = permissionManager
        self.worker = CameraSessionWorker(log: log)
    }

    deinit {
        worker.stopSession { _ in }
    }

    func setupSession(
        for position: AVCaptureDevice.Position,
        preset: AVCaptureSession.Preset = .photo,
        fallback: AGSessionPresetFallback = .automatic,
        prepareLivePhoto: Bool = false,
        cameraFallback: AGCameraFallback = .automatic,
        livePhotoFallback: AGCameraFallback = .automatic
    ) async throws {
        guard permissionManager.isCameraAuthorized else {
            throw CameraError.permissionDenied
        }

        try await worker.setupSession(
            for: position,
            preset: preset,
            fallback: fallback,
            prepareLivePhoto: prepareLivePhoto,
            cameraFallback: cameraFallback,
            livePhotoFallback: livePhotoFallback
        )
    }

    func configureLivePhotoCapture(enabled: Bool, keepAudioInput: Bool) async throws -> AGLivePhotoState {
        try await worker.configureLivePhotoCapture(enabled: enabled, keepAudioInput: keepAudioInput)
    }

    func prepareVideoRecording(
        videoOutput: AVCaptureVideoDataOutput,
        audioOutput: AVCaptureAudioDataOutput,
        mirrorFrontCamera: Bool,
        mirrorFallback: AGCameraFallback = .automatic,
        includeAudio: Bool = true
    ) async throws {
        try await worker.prepareVideoRecording(
            videoOutput: videoOutput,
            audioOutput: audioOutput,
            mirrorFrontCamera: mirrorFrontCamera,
            mirrorFallback: mirrorFallback,
            includeAudio: includeAudio
        )
    }

    func configureVideoMirroring(for position: AVCaptureDevice.Position, mirrorFrontCamera: Bool, fallback: AGCameraFallback = .automatic) throws {
        try worker.configureVideoMirroring(for: position, mirrorFrontCamera: mirrorFrontCamera, fallback: fallback)
    }

    func startSession(completion: @escaping @Sendable (Bool) -> Void) {
        worker.startSession(completion: completion)
    }

    func stopSession(completion: @escaping @Sendable (Bool) -> Void) {
        worker.stopSession(completion: completion)
    }

    func setPhotoQualityPrioritization(_ prioritization: AVCapturePhotoOutput.QualityPrioritization) {
        worker.setPhotoQualityPrioritization(prioritization)
    }

    func applyVideoStabilizationMode(_ mode: AVCaptureVideoStabilizationMode, fallback: AGCameraFallback = .automatic) async throws {
        try await worker.applyVideoStabilizationMode(mode, fallback: fallback)
    }

    func setSessionPreset(_ preset: AVCaptureSession.Preset, fallback: AGSessionPresetFallback = .automatic) async throws {
        try await worker.setSessionPreset(preset, fallback: fallback)
    }

    func addVideoDataOutput(_ output: AVCaptureVideoDataOutput) async throws {
        try await worker.addVideoDataOutput(output)
    }

    func setFrameRate(fps: Int32, fallback: AGCameraFallback = .automatic) async throws {
        if fallback == .disabled { try CameraError.validatePositive(Double(fps), name: "Video Frame Rate") }
        try await performDeviceOperation(operationName: "Frame Rate Change") { [log] device, _ in
            if device.isAutoVideoFrameRateEnabled {
                if fallback == .automatic {
                    log.fallback(setting: "Video Frame Rate", requested: String(fps), applied: "Automatic", reason: "Automatic video frame rate is enabled.")
                    return
                }
                throw CameraError.operationFailed(operation: "Frame Rate Change", reason: "Automatic video frame rate is enabled. Disable it before requesting a fixed frame rate.")
            }
            let ranges = device.activeFormat.videoSupportedFrameRateRanges.map { $0.minFrameRate...$0.maxFrameRate }
            let selected = try fallback.frameRate(Double(fps), ranges: ranges, log: log)
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            let duration = CMTime(seconds: 1 / selected, preferredTimescale: 1_000_000_000)
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
        }
    }

    func performDeviceOperation<Value: Sendable>(
        operationName: String = "Camera Setting Change",
        _ operation: @escaping @Sendable (AVCaptureDevice, AVCaptureDevice.Position) throws -> Value
    ) async throws -> Value {
        try await worker.performDeviceOperation(operationName: operationName, operation)
    }

    func switchCamera(
        to newPosition: AVCaptureDevice.Position,
        zoomFactor: CGFloat,
        maximumZoomFactor: CGFloat,
        focusMode: AVCaptureDevice.FocusMode,
        focusModeFallback: AGFocusModeFallback = .automatic,
        exposureMode: AVCaptureDevice.ExposureMode,
        mirrorFrontCamera: Bool,
        cameraFallback: AGCameraFallback = .automatic,
        exposureFallback: AGCameraFallback = .automatic,
        zoomFallback: AGCameraFallback = .automatic,
        mirrorFallback: AGCameraFallback = .automatic,
        preset: AVCaptureSession.Preset = .photo,
        presetFallback: AGSessionPresetFallback = .automatic
    ) async throws -> AGZoomState {
        guard !isSwitchingCamera else { throw CameraError.cameraSwitchInProgress }
        isSwitchingCamera = true
        defer { isSwitchingCamera = false }
        return try await worker.switchCamera(
            to: newPosition,
            zoomFactor: zoomFactor,
            maximumZoomFactor: maximumZoomFactor,
            focusMode: focusMode,
            focusModeFallback: focusModeFallback,
            exposureMode: exposureMode,
            mirrorFrontCamera: mirrorFrontCamera,
            cameraFallback: cameraFallback,
            exposureFallback: exposureFallback,
            zoomFallback: zoomFallback,
            mirrorFallback: mirrorFallback,
            preset: preset,
            presetFallback: presetFallback
        )
    }
}

// The serial queue owns every mutation of the capture session graph and stored references.
// Remove @unchecked Sendable when AVFoundation provides a Sendable session abstraction.
private final class CameraSessionWorker: @unchecked Sendable {
    private let log: AGCameraLog

    let captureSession = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.agcamera.sessionQueue")

    private var storedVideoDeviceInput: AVCaptureDeviceInput?
    private var storedAudioDeviceInput: AVCaptureDeviceInput?
    private var storedPhotoOutput: AVCapturePhotoOutput?
    private var storedRecordingVideoOutput: AVCaptureVideoDataOutput?
    private var storedRecordingAudioOutput: AVCaptureAudioDataOutput?
    private var storedCurrentDevice: AVCaptureDevice?
    private var storedCurrentPosition: AVCaptureDevice.Position = .back
    private var storedIsConfigured = false

    init(log: AGCameraLog) {
        self.log = log
    }

    func appliedSettings(flash: AVCaptureDevice.FlashMode, format: AGPhotoFormat, livePhoto: AGLivePhotoMode,
                         audio: Bool, output: AGRecordingOutputSettings?, captureMetadata: AGCaptureMetadata?) -> AGCameraAppliedSettings? {
        queue.sync {
            guard let device = storedCurrentDevice, storedIsConfigured else { return nil }
            let seconds = device.activeVideoMinFrameDuration.seconds
            return AGCameraAppliedSettings(cameraPosition: storedCurrentPosition, sessionPreset: captureSession.sessionPreset,
                focusMode: device.focusMode, exposureMode: device.exposureMode,
                videoFrameRate: !device.isAutoVideoFrameRateEnabled && seconds.isFinite && seconds > 0 ? 1 / seconds : nil,
                automaticVideoFrameRate: device.isAutoVideoFrameRateEnabled,
                zoomFactor: Double(device.videoZoomFactor * device.displayVideoZoomFactorMultiplier),
                flashMode: flash, torchEnabled: device.torchMode == .on, torchLevel: device.torchLevel,
                photoQualityPrioritization: storedPhotoOutput?.maxPhotoQualityPrioritization ?? .balanced, photoFormat: format,
                lastCaptureMetadata: captureMetadata, livePhotoMode: livePhoto,
                recordingAudioEnabled: audio, recordingWidth: output?.width, recordingHeight: output?.height, recordingCodec: output?.codec)
        }
    }

    var videoDeviceInput: AVCaptureDeviceInput? { queue.sync { storedVideoDeviceInput } }
    var audioDeviceInput: AVCaptureDeviceInput? { queue.sync { storedAudioDeviceInput } }
    var photoOutput: AVCapturePhotoOutput? { queue.sync { storedPhotoOutput } }
    var livePhotoState: AGLivePhotoState { queue.sync { livePhotoStateOnQueue() } }
    var currentDevice: AVCaptureDevice? { queue.sync { storedCurrentDevice } }
    var currentPosition: AVCaptureDevice.Position { queue.sync { storedCurrentPosition } }
    var isConfigured: Bool { queue.sync { storedIsConfigured } }
    var currentSessionPreset: AVCaptureSession.Preset { queue.sync { captureSession.sessionPreset } }
    var capabilities: AGCameraCapabilities? { queue.sync { capabilitiesOnQueue() } }
    var supportedSessionPresets: [AVCaptureSession.Preset] {
        queue.sync { supportedSessionPresetsOnQueue() }
    }

    private func supportedSessionPresetsOnQueue() -> [AVCaptureSession.Preset] {
        AGSessionPresetFallback.supportedCandidates.filter { captureSession.canSetSessionPreset($0) }
    }

    private func capabilitiesOnQueue() -> AGCameraCapabilities? {
        guard storedIsConfigured, let device = storedCurrentDevice,
              let output = storedPhotoOutput else { return nil }
        return AGCameraCapabilities(
            position: storedCurrentPosition,
            supportsFlash: device.hasFlash && output.supportedFlashModes.contains(.on),
            supportsTorch: device.hasTorch,
            supportsLivePhoto: output.isLivePhotoCaptureSupported,
            supportsFocusPoint: device.isFocusPointOfInterestSupported,
            supportsExposurePoint: device.isExposurePointOfInterestSupported,
            supportsManualFocus: device.isLockingFocusWithCustomLensPositionSupported,
            supportsCustomExposure: device.isExposureModeSupported(.custom),
            supportsWhiteBalanceLock: device.isLockingWhiteBalanceWithCustomDeviceGainsSupported,
            supportedPhotoCodecs: output.availablePhotoCodecTypes,
            supportedPhotoFileTypes: output.availablePhotoFileTypes,
            supportedPhotoFormats: AGPhotoFormat.allCases.filter { format in
                guard let fileType = format.fileType, let codec = format.codec else { return true }
                return output.availablePhotoFileTypes.contains(fileType)
                    && output.supportedPhotoCodecTypes(for: fileType).contains(codec)
            },
            supportedSessionPresets: supportedSessionPresetsOnQueue()
        )
    }

    func setupSession(
        for position: AVCaptureDevice.Position,
        preset: AVCaptureSession.Preset,
        fallback: AGSessionPresetFallback,
        prepareLivePhoto: Bool,
        cameraFallback: AGCameraFallback,
        livePhotoFallback: AGCameraFallback
    ) async throws {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                let startedAt = ProcessInfo.processInfo.systemUptime
                defer {
                    self.log.timing(
                        "Session configuration",
                        elapsed: ProcessInfo.processInfo.systemUptime - startedAt,
                        category: "SessionWorker"
                    )
                }
                guard !self.storedIsConfigured else {
                    continuation.resume()
                    return
                }

                let originalPreset = self.captureSession.sessionPreset
                self.captureSession.beginConfiguration()

                do {
                    try self.replaceVideoInput(for: position, fallback: cameraFallback)
                    if prepareLivePhoto {
                        do { try self.setupAudioInput() }
                        catch {
                            if livePhotoFallback == .disabled { throw error }
                            self.log.fallback(setting: "Live Photo Audio", requested: "Enabled", applied: "Disabled", reason: error.localizedDescription)
                        }
                    }
                    try self.setupPhotoOutput()
                    // Preset support must be evaluated against the actual camera and outputs.
                    self.captureSession.sessionPreset = try self.resolveSessionPresetOnQueue(preset, fallback: fallback)
                    if prepareLivePhoto, self.storedAudioDeviceInput != nil, let output = self.storedPhotoOutput,
                       output.isLivePhotoCaptureSupported {
                        output.isLivePhotoCaptureEnabled = true
                    } else if prepareLivePhoto, let input = self.storedAudioDeviceInput {
                        self.captureSession.removeInput(input)
                        self.storedAudioDeviceInput = nil
                    }

                    self.storedCurrentPosition = self.storedCurrentDevice?.position ?? position
                    self.storedIsConfigured = true
                    self.captureSession.commitConfiguration()
                    continuation.resume()
                } catch {
                    self.removePartialConfiguration()
                    if self.captureSession.canSetSessionPreset(originalPreset) {
                        self.captureSession.sessionPreset = originalPreset
                    }
                    self.captureSession.commitConfiguration()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func prepareVideoRecording(
        videoOutput: AVCaptureVideoDataOutput, audioOutput: AVCaptureAudioDataOutput,
        mirrorFrontCamera: Bool, mirrorFallback: AGCameraFallback = .automatic, includeAudio: Bool = true
    ) async throws {
        let outputs = QueuedRecordingOutputs(video: videoOutput, audio: audioOutput)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                guard self.storedIsConfigured else { continuation.resume(throwing: CameraError.sessionNotConfigured); return }
                let oldAudioInput = self.storedAudioDeviceInput
                let oldAudioOutput = self.storedRecordingAudioOutput
                let oldVideoOutput = self.storedRecordingVideoOutput
                let oldSuspended = self.storedPhotoOutput?.isLivePhotoCaptureSuspended
                self.captureSession.beginConfiguration()
                var open = true
                do {
                    if includeAudio {
                        try self.setupAudioInput()
                        try self.setupRecordingAudioOutput(outputs.audio)
                    } else {
                        if let input = self.storedAudioDeviceInput { self.captureSession.removeInput(input); self.storedAudioDeviceInput = nil }
                        if let output = self.storedRecordingAudioOutput { self.captureSession.removeOutput(output); self.storedRecordingAudioOutput = nil }
                        if self.storedPhotoOutput?.isLivePhotoCaptureEnabled == true { self.storedPhotoOutput?.isLivePhotoCaptureSuspended = true }
                    }
                    try self.setupRecordingVideoOutput(outputs.video)
                    self.captureSession.commitConfiguration(); open = false
                    guard self.storedRecordingVideoOutput?.connection(with: .video) != nil,
                          !includeAudio || self.storedRecordingAudioOutput?.connection(with: .audio) != nil else {
                        throw CameraError.operationFailed(operation: "Recording Setup", reason: "A required video or audio capture connection is missing.")
                    }
                    try self.configureVideoMirroringOnQueue(for: self.storedCurrentPosition, mirrorFrontCamera: mirrorFrontCamera, fallback: mirrorFallback)
                    continuation.resume()
                } catch {
                    if !open { self.captureSession.beginConfiguration() }
                    if self.storedRecordingVideoOutput !== oldVideoOutput {
                        if let output = self.storedRecordingVideoOutput { self.captureSession.removeOutput(output) }
                        self.storedRecordingVideoOutput = oldVideoOutput
                    }
                    if self.storedRecordingAudioOutput !== oldAudioOutput {
                        if let output = self.storedRecordingAudioOutput { self.captureSession.removeOutput(output) }
                        self.storedRecordingAudioOutput = nil
                        if let output = oldAudioOutput, self.captureSession.canAddOutput(output) {
                            self.captureSession.addOutput(output); self.storedRecordingAudioOutput = output
                        }
                    }
                    if self.storedAudioDeviceInput !== oldAudioInput {
                        if let input = self.storedAudioDeviceInput { self.captureSession.removeInput(input) }
                        self.storedAudioDeviceInput = nil
                        if let input = oldAudioInput, self.captureSession.canAddInput(input) {
                            self.captureSession.addInput(input); self.storedAudioDeviceInput = input
                        }
                    }
                    if let oldSuspended, self.storedPhotoOutput?.isLivePhotoCaptureEnabled == true {
                        self.storedPhotoOutput?.isLivePhotoCaptureSuspended = oldSuspended
                    }
                    self.captureSession.commitConfiguration()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func configureLivePhotoCapture(enabled: Bool, keepAudioInput: Bool) async throws -> AGLivePhotoState {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<AGLivePhotoState, Error>) in
            queue.async {
                guard self.storedIsConfigured, let output = self.storedPhotoOutput else {
                    continuation.resume(throwing: CameraError.sessionNotConfigured)
                    return
                }
                self.captureSession.beginConfiguration()
                let hadAudioInput = self.storedAudioDeviceInput != nil
                do {
                    if enabled {
                        try self.setupAudioInput()
                        if output.isLivePhotoCaptureSupported {
                            output.isLivePhotoCaptureEnabled = true
                            output.isLivePhotoCaptureSuspended = false
                        } else if !keepAudioInput,
                                  let input = self.storedAudioDeviceInput {
                            self.captureSession.removeInput(input)
                            self.storedAudioDeviceInput = nil
                        }
                    } else {
                        if output.isLivePhotoCaptureEnabled {
                            output.isLivePhotoCaptureSuspended = true
                        }
                        if !keepAudioInput, let input = self.storedAudioDeviceInput {
                            self.captureSession.removeInput(input)
                            self.storedAudioDeviceInput = nil
                        }
                    }
                    self.captureSession.commitConfiguration()
                    continuation.resume(returning: self.livePhotoStateOnQueue())
                } catch {
                    if !hadAudioInput, !keepAudioInput,
                       let input = self.storedAudioDeviceInput {
                        self.captureSession.removeInput(input)
                        self.storedAudioDeviceInput = nil
                    }
                    self.captureSession.commitConfiguration()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func livePhotoStateOnQueue() -> AGLivePhotoState {
        guard let output = storedPhotoOutput else {
            return AGLivePhotoState(isSupported: false, isEnabled: false)
        }
        return AGLivePhotoState(
            isSupported: output.isLivePhotoCaptureSupported,
            isEnabled: output.isLivePhotoCaptureEnabled
                && !output.isLivePhotoCaptureSuspended
                && storedAudioDeviceInput != nil
        )
    }

    func startSession(completion: @escaping @Sendable (Bool) -> Void) {
        queue.async {
            if self.storedIsConfigured && !self.captureSession.isRunning {
                let startedAt = ProcessInfo.processInfo.systemUptime
                self.captureSession.startRunning()
                self.log.timing(
                    "Session startRunning",
                    elapsed: ProcessInfo.processInfo.systemUptime - startedAt,
                    category: "SessionWorker"
                )
            }
            completion(self.captureSession.isRunning)
        }
    }

    func stopSession(completion: @escaping @Sendable (Bool) -> Void) {
        queue.async {
            if self.captureSession.isRunning {
                self.captureSession.stopRunning()
            }
            completion(self.captureSession.isRunning)
        }
    }

    func setPhotoQualityPrioritization(_ prioritization: AVCapturePhotoOutput.QualityPrioritization) {
        queue.sync {
            self.storedPhotoOutput?.maxPhotoQualityPrioritization = prioritization
        }
    }

    func applyVideoStabilizationMode(_ mode: AVCaptureVideoStabilizationMode, fallback: AGCameraFallback) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                guard let connection = self.storedRecordingVideoOutput?.connection(with: .video),
                      let device = self.storedCurrentDevice else {
                    continuation.resume()
                    return
                }
                do {
                    let resolved = try fallback.resolve(mode, alternatives: [.standard, .off], name: "Video Stabilization", isSupported: {
                        $0 == .off || (connection.isVideoStabilizationSupported && ($0 == .auto || device.activeFormat.isVideoStabilizationModeSupported($0)))
                    }, log: self.log)
                    connection.preferredVideoStabilizationMode = resolved
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    func configureVideoMirroring(for position: AVCaptureDevice.Position, mirrorFrontCamera: Bool, fallback: AGCameraFallback = .automatic) throws {
        try queue.sync {
            try configureVideoMirroringOnQueue(for: position, mirrorFrontCamera: mirrorFrontCamera, fallback: fallback)
        }
    }

    private func resolveSessionPresetOnQueue(
        _ preset: AVCaptureSession.Preset,
        fallback: AGSessionPresetFallback
    ) throws -> AVCaptureSession.Preset {
        do {
            let resolved = try fallback.resolve(preset) {
                self.captureSession.canSetSessionPreset($0)
            }
            if resolved != preset {
                log.fallback(setting: "Session Preset", requested: preset.agDisplayName, applied: resolved.agDisplayName, reason: "The requested preset is unsupported by the current camera and outputs.")
            }
            return resolved
        } catch {
            log.error("Session preset \(preset.rawValue) unsupported for current inputs/outputs (fallback: \(fallback))", category: "SessionWorker")
            throw error
        }
    }

    func setSessionPreset(_ preset: AVCaptureSession.Preset, fallback: AGSessionPresetFallback) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    let resolved = try self.resolveSessionPresetOnQueue(preset, fallback: fallback)
                    self.captureSession.beginConfiguration()
                    self.captureSession.sessionPreset = resolved
                    self.captureSession.commitConfiguration()
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func addVideoDataOutput(_ output: AVCaptureVideoDataOutput) async throws {
        let queuedOutput = QueuedVideoDataOutput(value: output)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                let output = queuedOutput.value
                guard self.storedIsConfigured else {
                    continuation.resume(throwing: CameraError.sessionNotConfigured)
                    return
                }
                guard !self.captureSession.outputs.contains(where: { $0 === output }) else {
                    continuation.resume()
                    return
                }

                self.captureSession.beginConfiguration()
                guard self.captureSession.canAddOutput(output) else {
                    self.captureSession.commitConfiguration()
                    continuation.resume(throwing: CameraError.operationFailed(operation: "Video Output Setup", reason: "The current camera session cannot add the requested video output. Remove incompatible outputs or choose another preset."))
                    return
                }
                self.captureSession.addOutput(output)
                self.captureSession.commitConfiguration()
                continuation.resume()
            }
        }
    }

    func performDeviceOperation<Value: Sendable>(
        operationName: String = "Camera Setting Change",
        _ operation: @escaping @Sendable (AVCaptureDevice, AVCaptureDevice.Position) throws -> Value
    ) async throws -> Value {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Value, Error>) in
            queue.async {
                guard let device = self.storedCurrentDevice else {
                    continuation.resume(throwing: CameraError.sessionNotConfigured)
                    return
                }
                do {
                    continuation.resume(returning: try operation(device, self.storedCurrentPosition))
                } catch {
                    continuation.resume(throwing: CameraError.wrapping(error, operation: operationName))
                }
            }
        }
    }

    func switchCamera(
        to newPosition: AVCaptureDevice.Position,
        zoomFactor: CGFloat,
        maximumZoomFactor: CGFloat,
        focusMode: AVCaptureDevice.FocusMode,
        focusModeFallback: AGFocusModeFallback = .automatic,
        exposureMode: AVCaptureDevice.ExposureMode,
        mirrorFrontCamera: Bool,
        cameraFallback: AGCameraFallback = .automatic,
        exposureFallback: AGCameraFallback = .automatic,
        zoomFallback: AGCameraFallback = .automatic,
        mirrorFallback: AGCameraFallback = .automatic,
        preset: AVCaptureSession.Preset = .photo,
        presetFallback: AGSessionPresetFallback = .automatic
    ) async throws -> AGZoomState {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<AGZoomState, Error>) in
            queue.async {
                let startedAt = ProcessInfo.processInfo.systemUptime
                defer {
                    self.log.timing(
                        "Camera switch",
                        elapsed: ProcessInfo.processInfo.systemUptime - startedAt,
                        category: "SessionWorker"
                    )
                }
                guard self.storedIsConfigured else {
                    continuation.resume(throwing: CameraError.sessionNotConfigured)
                    return
                }

                do {
                    let camera = try self.selectCamera(for: newPosition, fallback: cameraFallback)
                    if zoomFallback == .disabled {
                        try CameraError.validatePositive(Double(zoomFactor), name: "Zoom Factor")
                        try CameraError.validatePositive(Double(maximumZoomFactor), name: "Maximum Zoom")
                    }
                    let resolvedFocusMode = try focusModeFallback.resolve(focusMode, isSupported: camera.isFocusModeSupported, log: self.log)
                    let resolvedExposureMode = try exposureFallback.exposureMode(exposureMode, on: camera, log: self.log)
                    let replacement = try AVCaptureDeviceInput(device: camera)

                    let previousInput = self.storedVideoDeviceInput
                    let previousPreset = self.captureSession.sessionPreset
                    self.captureSession.beginConfiguration()
                    do {
                        // Adaptive quality allows connecting a lower-capability replacement camera.
                        for bridge in [AVCaptureSession.Preset.high, .photo] where self.captureSession.canSetSessionPreset(bridge) {
                            self.captureSession.sessionPreset = bridge
                            break
                        }
                        try self.replaceVideoInput(with: replacement)
                        self.captureSession.sessionPreset = try self.resolveSessionPresetOnQueue(preset, fallback: presetFallback)
                    } catch {
                        if let previousInput { try? self.replaceVideoInput(with: previousInput) }
                        if self.captureSession.canSetSessionPreset(previousPreset) { self.captureSession.sessionPreset = previousPreset }
                        self.captureSession.commitConfiguration()
                        throw error
                    }
                    self.storedCurrentPosition = camera.position
                    self.captureSession.commitConfiguration()
                    let zoomState: AGZoomState
                    do {
                        zoomState = try self.configureDevice(
                            factor: zoomFactor,
                            maximumZoomFactor: maximumZoomFactor,
                            focusMode: resolvedFocusMode,
                            exposureMode: resolvedExposureMode,
                            on: camera,
                            zoomFallback: zoomFallback
                        )
                    } catch {
                        self.log.warning(
                            "Camera switched, but device settings could not be applied: \(error.localizedDescription)",
                            category: "SessionWorker"
                        )
                        let currentState = self.zoomState(for: camera, maximumZoomFactor: maximumZoomFactor)
                        zoomState = AGZoomState(
                            factor: currentState.factor,
                            minimum: currentState.minimum,
                            maximum: currentState.maximum,
                            settingsError: CameraError.wrapping(error, operation: "Camera Settings Update")
                        )
                    }
                    try self.configureVideoMirroringOnQueue(
                        for: camera.position,
                        mirrorFrontCamera: mirrorFrontCamera,
                        fallback: mirrorFallback
                    )
                    continuation.resume(returning: zoomState)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func replaceVideoInput(for position: AVCaptureDevice.Position, fallback: AGCameraFallback = .automatic) throws {
        let camera = try selectCamera(for: position, fallback: fallback)
        let replacement = try AVCaptureDeviceInput(device: camera)
        try replaceVideoInput(with: replacement)
    }

    private func replaceVideoInput(with replacement: AVCaptureDeviceInput) throws {
        let previous = storedVideoDeviceInput

        if let previous {
            captureSession.removeInput(previous)
        }

        guard captureSession.canAddInput(replacement) else {
            if let previous, captureSession.canAddInput(previous) {
                captureSession.addInput(previous)
            } else {
                storedVideoDeviceInput = nil
                storedCurrentDevice = nil
                storedIsConfigured = false
            }
            throw CameraError.operationFailed(operation: "Camera Input Setup", reason: "The session cannot use the selected camera input. Choose another camera or a compatible session preset.")
        }

        captureSession.addInput(replacement)
        storedVideoDeviceInput = replacement
        storedCurrentDevice = replacement.device
    }

    private static func validateModes(
        focusMode: AVCaptureDevice.FocusMode?,
        exposureMode: AVCaptureDevice.ExposureMode,
        on device: AVCaptureDevice
    ) throws {
        if let focusMode, !device.isFocusModeSupported(focusMode) {
            throw CameraError.unsupportedSetting(name: "Focus Mode", value: focusMode.agDisplayName)
        }
        guard device.isExposureModeSupported(exposureMode) else {
            throw CameraError.unsupportedSetting(name: "Exposure Mode", value: exposureMode.agDisplayName)
        }
    }

    private func configureDevice(
        factor: CGFloat,
        maximumZoomFactor: CGFloat,
        focusMode: AVCaptureDevice.FocusMode?,
        exposureMode: AVCaptureDevice.ExposureMode,
        on device: AVCaptureDevice,
        zoomFallback: AGCameraFallback = .automatic
    ) throws -> AGZoomState {
        let multiplier = device.displayVideoZoomFactorMultiplier
        try CameraError.validatePositive(Double(factor), name: "Zoom Factor")
        try CameraError.validatePositive(Double(maximumZoomFactor), name: "Maximum Zoom")
        try CameraError.validatePositive(Double(multiplier), name: "Camera Zoom Multiplier")
        try Self.validateModes(focusMode: focusMode, exposureMode: exposureMode, on: device)

        let limits = zoomState(for: device, maximumZoomFactor: maximumZoomFactor)
        let appliedZoom = CGFloat(try zoomFallback.number(Double(factor), default: 1,
            range: Double(limits.minimum)...Double(limits.maximum), name: "Zoom Factor", log: log))

        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        device.videoZoomFactor = appliedZoom / multiplier
        if let focusMode { device.focusMode = focusMode }
        device.exposureMode = exposureMode
        return AGZoomState(
            factor: device.videoZoomFactor * multiplier,
            minimum: limits.minimum,
            maximum: limits.maximum,
            settingsError: nil
        )
    }

    private func zoomState(for device: AVCaptureDevice, maximumZoomFactor: CGFloat) -> AGZoomState {
        let displayMultiplier = device.displayVideoZoomFactorMultiplier
        let multiplier = displayMultiplier.isFinite && displayMultiplier > 0 ? displayMultiplier : 1
        let minimum = device.minAvailableVideoZoomFactor * multiplier
        let maximum = max(minimum, min(maximumZoomFactor, device.maxAvailableVideoZoomFactor * multiplier))
        return AGZoomState(
            factor: device.videoZoomFactor * multiplier,
            minimum: minimum,
            maximum: maximum,
            settingsError: nil
        )
    }

    private func configureVideoMirroringOnQueue(
        for position: AVCaptureDevice.Position,
        mirrorFrontCamera: Bool,
        fallback: AGCameraFallback = .automatic
    ) throws {
        let shouldMirror = position == .front && mirrorFrontCamera
        if let connection = storedRecordingVideoOutput?.connection(with: .video),
           let device = storedCurrentDevice {
            let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
            let angle = coordinator.videoRotationAngleForHorizonLevelCapture
            let rightAngle = ((angle / 90).rounded() * 90).truncatingRemainder(dividingBy: 360)
            let rotation = rightAngle < 0 ? rightAngle + 360 : rightAngle
            if connection.isVideoRotationAngleSupported(rotation) {
                connection.videoRotationAngle = rotation
                log.info("Recording rotation: \(rotation) degrees for \(position.rawValue)", category: "SessionWorker")
            } else {
                log.warning("Recording rotation is unsupported: \(rotation) degrees", category: "SessionWorker")
            }
        }
        let outputs: [AVCaptureOutput?] = [storedPhotoOutput, storedRecordingVideoOutput]
        for output in outputs.compactMap({ $0 }) {
            guard let connection = output.connection(with: .video) else { continue }
            guard connection.isVideoMirroringSupported else {
                if connection.isVideoMirrored != shouldMirror {
                    if fallback == .disabled { throw CameraError.unsupportedSetting(name: "Video Mirroring", value: String(shouldMirror)) }
                    log.fallback(setting: "Video Mirroring", requested: String(shouldMirror), applied: String(connection.isVideoMirrored), reason: "Mirroring is unsupported by this connection.")
                }
                continue
            }
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = shouldMirror
        }
    }

    private func setupPhotoOutput() throws {
        guard storedPhotoOutput == nil else { return }
        let output = AVCapturePhotoOutput()
        guard captureSession.canAddOutput(output) else {
            throw CameraError.operationFailed(operation: "Photo Output Setup", reason: "The session cannot add a photo output. Choose a compatible session preset.")
        }
        captureSession.addOutput(output)
        storedPhotoOutput = output
    }

    private func setupRecordingVideoOutput(_ output: AVCaptureVideoDataOutput) throws {
        guard storedRecordingVideoOutput == nil else { return }
        guard captureSession.canAddOutput(output) else {
            throw CameraError.operationFailed(operation: "Video Output Setup", reason: "The session cannot add a recording video output. Choose a compatible preset or remove conflicting outputs.")
        }
        captureSession.addOutput(output)
        storedRecordingVideoOutput = output
    }

    private func setupRecordingAudioOutput(_ output: AVCaptureAudioDataOutput) throws {
        guard storedRecordingAudioOutput == nil else { return }
        guard captureSession.canAddOutput(output) else {
            throw CameraError.operationFailed(operation: "Audio Output Setup", reason: "The session cannot add a recording audio output. Reopen the camera and try again.")
        }
        captureSession.addOutput(output)
        storedRecordingAudioOutput = output
    }

    private func setupAudioInput() throws {
        guard storedAudioDeviceInput == nil else { return }
        guard let audioDevice = AVCaptureDevice.default(for: .audio) else {
            throw CameraError.operationFailed(operation: "Microphone Setup", reason: "No microphone is available on this device. Connect a microphone or capture without audio.")
        }
        let input = try AVCaptureDeviceInput(device: audioDevice)
        guard captureSession.canAddInput(input) else {
            throw CameraError.operationFailed(operation: "Microphone Setup", reason: "The session cannot add the microphone input. Reopen the camera and try again.")
        }
        captureSession.addInput(input)
        storedAudioDeviceInput = input
    }

    private func removePartialConfiguration() {
        if let output = storedPhotoOutput { captureSession.removeOutput(output) }
        if let output = storedRecordingVideoOutput { captureSession.removeOutput(output) }
        if let output = storedRecordingAudioOutput { captureSession.removeOutput(output) }
        if let input = storedAudioDeviceInput { captureSession.removeInput(input) }
        if let input = storedVideoDeviceInput { captureSession.removeInput(input) }
        storedPhotoOutput = nil
        storedRecordingVideoOutput = nil
        storedRecordingAudioOutput = nil
        storedAudioDeviceInput = nil
        storedVideoDeviceInput = nil
        storedCurrentDevice = nil
        storedIsConfigured = false
    }

    private func selectCamera(for position: AVCaptureDevice.Position, fallback: AGCameraFallback) throws -> AVCaptureDevice {
        let selected = try fallback.resolve(position, alternatives: [.back, .front], name: "Camera Position", isSupported: { self.getCamera(for: $0) != nil }, log: log)
        guard let camera = getCamera(for: selected) else { throw CameraError.cameraNotAvailable }
        return camera
    }

    private func getCamera(for position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        if position == .front {
            return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
        }
        let types: [AVCaptureDevice.DeviceType] = [
            .builtInTripleCamera,
            .builtInDualWideCamera,
            .builtInDualCamera,
            .builtInWideAngleCamera
        ]
        for type in types {
            if let device = AVCaptureDevice.default(type, for: .video, position: position) {
                return device
            }
        }
        return nil
    }
}
