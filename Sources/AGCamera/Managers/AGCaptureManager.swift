//
//  AGCaptureManager.swift
//  ag-camera
//

import AVFoundation

@MainActor
class AGCaptureManager: NSObject {

    private let sessionManager: AGSessionManager
    private let log: AGCameraLog
    private let videoRecorder: AGVideoRecordingWriter
    private var photoCaptureCompletion: ((Result<AGPhotoCaptureResult, Error>) -> Void)?
    private var photoProcessingResult: Result<Data, Error>?
    private var livePhotoMovieResult: Result<URL, Error>?
    private var pendingLivePhotoURL: URL?
    private var photoCaptureTask: Task<AGPhotoCaptureResult, Error>?
    private var isLivePhotoCapture = false
    private var photoReadinessCoordinator: AVCapturePhotoOutputReadinessCoordinator?
    private var photoRotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var videoRecordingStartTask: Task<URL, Error>?
    private var videoRecordingStopTask: Task<URL, Error>?

    var flashMode: AVCaptureDevice.FlashMode = .off
    var photoQualityPrioritization: AVCapturePhotoOutput.QualityPrioritization = .quality
    var photoFormat: AGPhotoFormat = .automatic
    var videoCodec: AVVideoCodecType?
    var photoFormatFallback: AGCameraFallback = .automatic
    var flashFallback: AGCameraFallback = .automatic
    var photoQualityFallback: AGCameraFallback = .automatic
    var videoCodecFallback: AGCameraFallback = .automatic

    private(set) var isRecording = false
    private(set) var recordingDuration: TimeInterval = 0.0

    private var recordingTimerTask: Task<Void, Never>?
    private var recordingStartTime: Date?
    private var activeRecordingID: UUID?

    var onRecordingStateChanged: ((Bool, TimeInterval) -> Void)?
    var onRecordingLimitReached: ((UUID, AGRecordingStopReason) -> Void)?
    var onRecordingOutputSettings: ((AGRecordingOutputSettings) -> Void)?
    var onRecordingProgress: ((AGRecordingProgress) -> Void)?
    var onPhotoReadinessChanged: ((AVCapturePhotoOutput.CaptureReadiness) -> Void)?
    var recordingVideoOutput: AVCaptureVideoDataOutput { videoRecorder.videoOutput }
    var recordingAudioOutput: AVCaptureAudioDataOutput { videoRecorder.audioOutput }
    var isCapturingPhoto: Bool { photoCaptureTask != nil }

    init(sessionManager: AGSessionManager, log: AGCameraLog) {
        self.sessionManager = sessionManager
        self.log = log
        self.videoRecorder = AGVideoRecordingWriter(log: log)
        super.init()
        videoRecorder.onLimitReached = { [weak self] id, reason in
            Task { @MainActor [weak self] in self?.onRecordingLimitReached?(id, reason) }
        }

    }

    func startMonitoringPhotoReadiness() {
        updatePhotoRotationCoordinator()
        guard photoReadinessCoordinator == nil,
              let output = sessionManager.photoOutput else { return }
        let coordinator = AVCapturePhotoOutputReadinessCoordinator(photoOutput: output)
        photoReadinessCoordinator = coordinator
        coordinator.delegate = self
        onPhotoReadinessChanged?(coordinator.captureReadiness)
    }

    /// Keep a coordinator alive so capture uses physical orientation even in a portrait-locked UI.
    func updatePhotoRotationCoordinator() {
        guard let device = sessionManager.currentDevice else {
            photoRotationCoordinator = nil
            return
        }
        guard photoRotationCoordinator?.device?.uniqueID != device.uniqueID else { return }
        photoRotationCoordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
    }

    private func applyPhotoRotation(to output: AVCapturePhotoOutput) {
        updatePhotoRotationCoordinator()
        guard let coordinator = photoRotationCoordinator,
              let connection = output.connection(with: .video) else { return }
        // Snapshot at shutter time. Later device movement must not reorient this capture.
        let angle = coordinator.videoRotationAngleForHorizonLevelCapture
        let rounded = ((angle / 90).rounded() * 90).truncatingRemainder(dividingBy: 360)
        let rotation = rounded < 0 ? rounded + 360 : rounded
        guard connection.isVideoRotationAngleSupported(rotation) else {
            log.warning("Photo rotation is unsupported: \(rotation) degrees", category: "CaptureManager")
            return
        }
        connection.videoRotationAngle = rotation
    }

    func capturePhoto() async throws -> Data {
        let result = try await capturePhoto(live: false)
        guard case .still(let data) = result else { throw CameraError.operationFailed(operation: "Photo Capture", reason: "A still photo was requested, but a Live Photo was returned. Try capturing again.") }
        return data
    }

    func captureLivePhoto() async throws -> AGLivePhotoCapture {
        let result = try await capturePhoto(live: true)
        guard case .live(let capture) = result else { throw CameraError.operationFailed(operation: "Live Photo Capture", reason: "A Live Photo was requested, but only a still photo was returned. Check Live Photo availability and try again.") }
        return capture
    }

    private func capturePhoto(live: Bool) async throws -> AGPhotoCaptureResult {
        guard let photoOutput = sessionManager.photoOutput else {
            throw CameraError.sessionNotConfigured
        }

        if let existingTask = photoCaptureTask {
            guard isLivePhotoCapture == live else { throw CameraError.operationFailed(operation: "Photo Capture", reason: "A different type of photo capture is already in progress. Wait for it to finish and try again.") }
            return try await existingTask.value
        }
        if live {
            guard sessionManager.livePhotoState.isEnabled else { throw CameraError.livePhotoUnavailable }
        }
        let format = try photoFormatFallback.resolve(photoFormat, alternatives: [.automatic], name: "Photo Format", isSupported: { format in
            guard let type = format.fileType, let codec = format.codec else { return true }
            return photoOutput.availablePhotoFileTypes.contains(type) && photoOutput.supportedPhotoCodecTypes(for: type).contains(codec)
        }, log: log)
        let resolvedFlash = try flashFallback.resolve(flashMode, alternatives: [.off], name: "Flash Mode", isSupported: { $0 == .off || photoOutput.supportedFlashModes.contains($0) }, log: log)
        let resolvedQuality = try photoQualityFallback.resolve(photoQualityPrioritization,
            alternatives: [.balanced, .speed], name: "Photo Quality",
            isSupported: { $0.rawValue <= photoOutput.maxPhotoQualityPrioritization.rawValue }, log: log)
        let photoSettings: AVCapturePhotoSettings
        if let fileType = format.fileType, let codec = format.codec {
            guard photoOutput.availablePhotoFileTypes.contains(fileType),
                  photoOutput.supportedPhotoCodecTypes(for: fileType).contains(codec) else {
                throw CameraError.unsupportedSetting(name: "Photo Format", value: photoFormat.rawValue)
            }
            photoSettings = AVCapturePhotoSettings(
                rawPixelFormatType: 0,
                rawFileType: nil,
                processedFormat: [AVVideoCodecKey: codec.rawValue],
                processedFileType: fileType
            )
        } else {
            photoSettings = AVCapturePhotoSettings()
        }

        let task = Task<AGPhotoCaptureResult, Error> {
            try await withCheckedThrowingContinuation { continuation in
                self.photoCaptureCompletion = { result in
                    continuation.resume(with: result)
                }
                self.photoProcessingResult = nil
                self.livePhotoMovieResult = nil

                photoSettings.photoQualityPrioritization = resolvedQuality
                if live {
                    let movieURL = FileManager.default.temporaryDirectory
                        .appendingPathComponent(UUID().uuidString)
                        .appendingPathExtension("mov")
                    self.pendingLivePhotoURL = movieURL
                    photoSettings.livePhotoMovieFileURL = movieURL
                } else {
                    self.pendingLivePhotoURL = nil
                }

                photoSettings.flashMode = resolvedFlash

                self.applyPhotoRotation(to: photoOutput)
                self.photoReadinessCoordinator?.startTrackingCaptureRequest(using: photoSettings)
                photoOutput.capturePhoto(with: photoSettings, delegate: self)
            }
        }

        photoCaptureTask = task
        isLivePhotoCapture = live

        defer {
            photoCaptureTask = nil
            isLivePhotoCapture = false
        }
        return try await task.value
    }

    func startVideoRecording(includeAudio: Bool = true, limits: AGRecordingLimits = .init(), recordingID: UUID = UUID(), audioMayFallback: Bool = false) async throws -> URL {
        if let existingTask = videoRecordingStartTask {
            return try await existingTask.value
        }
        guard !isRecording else {
            throw CameraError.operationFailed(operation: "Video Recording Start", reason: "Video recording is already active. Stop the current recording before starting another.")
        }
        guard recordingVideoOutput.connection(with: .video) != nil,
              !includeAudio || recordingAudioOutput.connection(with: .audio) != nil else {
            throw CameraError.operationFailed(operation: "Video Recording Start", reason: "The video or microphone connection is missing. Finish recording setup and try again.")
        }
        activeRecordingID = recordingID
        let task = Task<URL, Error> {
            try await videoRecorder.start(codec: videoCodec, fallback: videoCodecFallback, includeAudio: includeAudio, limits: limits, recordingID: recordingID, audioMayFallback: audioMayFallback)
        }

        videoRecordingStartTask = task

        do {
            let result = try await task.value
            videoRecordingStartTask = nil
            isRecording = true
            recordingStartTime = Date()
            recordingDuration = 0
            onRecordingStateChanged?(true, 0)
            if let settings = await videoRecorder.outputSettings() { onRecordingOutputSettings?(settings) }
            startRecordingDurationTracking()
            log.info("Recording started at: \(result)", category: "CaptureManager")
            return result
        } catch {
            videoRecordingStartTask = nil
            if error is CancellationError { throw error }
            throw CameraError.wrapping(error, operation: "Video Recording Start")
        }
    }

    func stopVideoRecording() async throws -> URL {
        if let existingTask = videoRecordingStopTask {
            return try await existingTask.value
        }
        guard isRecording else { throw CameraError.operationFailed(operation: "Video Recording Stop", reason: "There is no active video recording to stop. Start a recording first.") }
        let task = Task<URL, Error> { try await videoRecorder.stop() }

        videoRecordingStopTask = task

        do {
            let result = try await task.value
            videoRecordingStopTask = nil
            finishRecordingDurationTracking()
            log.info("Recording stopped at: \(result)", category: "CaptureManager")
            return result
        } catch {
            videoRecordingStopTask = nil
            finishRecordingDurationTracking()
            throw CameraError.wrapping(error, operation: "Video Recording Stop")
        }
    }

    func cancelVideoRecording() async {
        let pending = videoRecordingStartTask
        pending?.cancel()
        await videoRecorder.cancel()
        _ = await pending?.result
        videoRecordingStartTask = nil
        finishRecordingDurationTracking()
    }

    func setRecordingVideoPaused(_ paused: Bool) async {
        await videoRecorder.setVideoPaused(paused)
    }

    private func finishRecordingDurationTracking() {
        recordingTimerTask?.cancel()
        recordingTimerTask = nil
        activeRecordingID = nil
        recordingStartTime = nil
        isRecording = false
        recordingDuration = 0
        onRecordingStateChanged?(false, 0)
    }

    private func updateRecordingDuration() async {
        guard recordingStartTime != nil, let id = activeRecordingID else { return }
        let progress = await videoRecorder.progress()
        guard isRecording, activeRecordingID == id else { return }
        recordingDuration = progress.elapsedDuration
        onRecordingProgress?(progress)
        onRecordingStateChanged?(isRecording, recordingDuration)
    }

    private func startRecordingDurationTracking() {
        recordingTimerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled, let self else { break }
                await self.updateRecordingDuration()
            }
        }
    }

    static func resolvedPhotoResult(
        processingResult: Result<Data, Error>?,
        captureError: Error?
    ) -> Result<Data, Error> {
        if let captureError { return .failure(CameraError.wrapping(captureError, operation: "Photo Capture")) }
        return processingResult?.mapError { CameraError.wrapping($0, operation: "Photo Processing") }
            ?? .failure(CameraError.operationFailed(operation: "Photo Capture", reason: "The camera finished capture without returning processed photo data. Try capturing again."))
    }

    static func resolvedLivePhotoResult(
        photoResult: Result<Data, Error>,
        movieResult: Result<URL, Error>?
    ) -> Result<AGLivePhotoCapture, Error> {
        switch (photoResult, movieResult) {
        case (.success(let data), .some(.success(let movieURL))):
            return .success(AGLivePhotoCapture(photoData: data, pairedVideoURL: movieURL))
        case (.failure(let error), _):
            return .failure(CameraError.wrapping(error, operation: "Live Photo Capture"))
        case (_, .some(.failure(let error))):
            return .failure(CameraError.wrapping(error, operation: "Live Photo Capture"))
        default:
            return .failure(CameraError.operationFailed(operation: "Live Photo Capture", reason: "The paired Live Photo video was not returned. Try capturing again or turn Live Photos off."))
        }
    }
}

extension AGCaptureManager: AVCapturePhotoCaptureDelegate {

    nonisolated func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        let imageData = photo.fileDataRepresentation()
        DispatchQueue.main.async {
            if let error {
                self.photoProcessingResult = .failure(error)
            } else if let imageData {
                self.photoProcessingResult = .success(imageData)
            } else {
                self.photoProcessingResult = .failure(CameraError.operationFailed(operation: "Photo Processing", reason: "The camera could not produce encoded photo data. Choose another photo format and try again."))
            }
        }
    }

    nonisolated func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingLivePhotoToMovieFileAt outputFileURL: URL,
        duration: CMTime,
        photoDisplayTime: CMTime,
        resolvedSettings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        DispatchQueue.main.async {
            self.livePhotoMovieResult = error.map { .failure($0) } ?? .success(outputFileURL)
        }
    }

    nonisolated func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        let requestID = resolvedSettings.uniqueID
        DispatchQueue.main.async {
            self.photoReadinessCoordinator?.stopTrackingCaptureRequest(using: requestID)
            guard let completion = self.photoCaptureCompletion else { return }
            self.photoCaptureCompletion = nil
            let photoResult = Self.resolvedPhotoResult(
                processingResult: self.photoProcessingResult,
                captureError: error
            )
            let result: Result<AGPhotoCaptureResult, Error>
            if self.isLivePhotoCapture {
                result = Self.resolvedLivePhotoResult(
                    photoResult: photoResult,
                    movieResult: self.livePhotoMovieResult
                ).map(AGPhotoCaptureResult.live)
            } else {
                result = photoResult.map(AGPhotoCaptureResult.still)
            }
            if case .failure = result, let movieURL = self.pendingLivePhotoURL {
                try? FileManager.default.removeItem(at: movieURL)
            }
            self.photoProcessingResult = nil
            self.livePhotoMovieResult = nil
            self.pendingLivePhotoURL = nil
            completion(result)
        }
    }
}

extension AGCaptureManager: AVCapturePhotoOutputReadinessCoordinatorDelegate {
    nonisolated func readinessCoordinator(
        _ coordinator: AVCapturePhotoOutputReadinessCoordinator,
        captureReadinessDidChange captureReadiness: AVCapturePhotoOutput.CaptureReadiness
    ) {
        DispatchQueue.main.async {
            self.onPhotoReadinessChanged?(captureReadiness)
        }
    }
}
