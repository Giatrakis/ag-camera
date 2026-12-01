import Foundation
import Observation
import SwiftUI

/// Owns recording transitions and all in-flight work. AVFoundation lives behind the backend.
@Observable @MainActor
final class AGRecordingCoordinator {
    private let backend: any AGRecordingBackend
    private let configurationStore: AGCameraConfigurationStore
    private let captureState: AGCameraCaptureState
    private let events: AGCameraEventHub
    private let log: AGCameraLog
    private let makeResult: (URL) async throws -> AGCaptureResult
    private var configuration: AGCameraConfiguration { configurationStore.value }
    private var isSwitchingCamera: Bool { captureState.isSwitchingCamera }
    private(set) var isRecording = false
    private(set) var isPreparingVideoRecording = false
    private(set) var isFinalizingRecording = false
    private(set) var recordingDuration: TimeInterval = 0
    private(set) var recordingProgress: AGRecordingProgress = .zero
    var lastVideoURL: URL?
    private(set) var lastStartedVideoURL: URL?
    private(set) var lastStoppedVideoURL: URL?
    var onVideoStarted: ((URL) -> Void)?
    var onVideoStopped: ((URL) -> Void)?
    @ObservationIgnored var onSnapshotChange: (() -> Void)?
    @ObservationIgnored var onPrepared: (() -> Void)?
    @ObservationIgnored var onRestored: (() -> Void)?
    @ObservationIgnored private var recordingCancellationTask: Task<Void, Never>?
    @ObservationIgnored private var recordingCompletionTask: Task<AGCaptureResult, Error>?
    private var recordingRequestID: UUID?
    private var pendingRecordingLimit: AGRecordingStopReason?
    private(set) var recordingOutput: AGRecordingOutputSettings?
    private(set) var recordingAudioEnabled = false
    private var activeRecordingLimits = AGRecordingLimits()
    var isCancellingRecording: Bool { recordingCancellationTask != nil }

    init(backend: any AGRecordingBackend, configuration: AGCameraConfigurationStore,
         captureState: AGCameraCaptureState, events: AGCameraEventHub, log: AGCameraLog,
         makeResult: @escaping (URL) async throws -> AGCaptureResult = { try await AGCaptureResult.video(url: $0) }) {
        self.backend = backend; configurationStore = configuration; self.captureState = captureState
        self.events = events; self.log = log; self.makeResult = makeResult
        backend.onRecordingStateChanged = { [weak self] recording, duration in
            guard let self else { return }
            withAnimation { self.isRecording = recording; self.recordingDuration = duration }
        }
        backend.onRecordingProgress = { [weak self] in self?.recordingProgress = $0 }
        backend.onRecordingOutputSettings = { [weak self] settings in
            guard let self, self.recordingRequestID == settings.recordingID else { return }
            self.recordingOutput = settings; self.recordingAudioEnabled = settings.includesAudio
            self.onSnapshotChange?()
        }
        backend.onRecordingLimitReached = { [weak self] id, reason in
            guard let self, self.recordingRequestID == id else { return }
            if self.isPreparingVideoRecording { self.pendingRecordingLimit = reason; return }
            guard self.backend.isRecording else { return }
            Task { @MainActor [weak self] in
                guard let self, self.recordingRequestID == id else { return }
                _ = try? await self.finishVideoRecording(reason: reason)
            }
        }
    }

    func startVideoRecording() async throws -> URL {
        guard !isSwitchingCamera else { throw CameraError.cameraSwitchInProgress }
        guard !isPreparingVideoRecording, !backend.isRecording, recordingCompletionTask == nil, recordingCancellationTask == nil else {
            throw CameraError.operationFailed(operation: "Video Recording Start", reason: "A recording is already starting, active, or finishing.")
        }
        let limits = configuration.recordingLimits
        try limits.validate()
        activeRecordingLimits = limits
        let requestID = UUID()
        recordingRequestID = requestID
        isPreparingVideoRecording = true
        pendingRecordingLimit = nil
        recordingProgress = .zero
        recordingOutput = nil
        defer { isPreparingVideoRecording = false }
        do {
            let audioPolicy = configuration.recordingAudio
            let authorized: Bool
            if audioPolicy == .disabled { authorized = false }
            else if configuration.handlePermissions { authorized = await backend.authorizeAudio(handlePermissions: true) }
            else { authorized = await backend.authorizeAudio(handlePermissions: false) }
            try checkRecordingRequest(requestID)
            var includeAudio = try audioPolicy.includesAudio(authorized: authorized)
            if audioPolicy == .optional && !includeAudio {
                log.fallback(setting: "Recording Audio", requested: "Optional audio", applied: "Silent video", reason: "Microphone permission is unavailable.")
            }
            do {
                try await backend.prepare(configuration: configuration, includeAudio: includeAudio)
            } catch {
                try checkRecordingRequest(requestID)
                guard audioPolicy == .optional, includeAudio else { throw error }
                log.fallback(setting: "Recording Audio", requested: "Audio", applied: "Silent video", reason: error.localizedDescription)
                includeAudio = false
                try await backend.prepare(configuration: configuration, includeAudio: false)
            }
            try checkRecordingRequest(requestID)
            recordingAudioEnabled = includeAudio
            try await backend.configure(configuration: configuration)
            try checkRecordingRequest(requestID)
            onPrepared?()
            let url = try await backend.start(configuration: configuration, includeAudio: includeAudio, limits: limits, recordingID: requestID, audioMayFallback: audioPolicy == .optional)
            try checkRecordingRequest(requestID)
            isRecording = true
            lastVideoURL = url; lastStartedVideoURL = url
            onSnapshotChange?()
            onVideoStarted?(url)
            if let reason = pendingRecordingLimit {
                pendingRecordingLimit = nil
                Task { @MainActor [weak self] in
                    guard let self, self.recordingRequestID == requestID else { return }
                    _ = try? await self.finishVideoRecording(reason: reason)
                }
            }
            return url
        } catch {
            if error is CancellationError {
                if recordingRequestID == requestID { try? await cancelVideoRecording() }
                throw error
            }
            recordingRequestID = nil
            recordingAudioEnabled = false
            onSnapshotChange?()
            let failure = events.reportError(error, operation: "Video Recording Start")
            events.publishRecordingCompletion(.failed(failure))
            throw failure
        }
    }

    private func checkRecordingRequest(_ id: UUID) throws {
        try Task.checkCancellation()
        guard recordingRequestID == id else { throw CancellationError() }
    }

    func stopVideoRecording() async throws -> URL {
        try await finishVideoRecording(reason: .user).fileURL
    }

    func stopVideoRecordingResult() async throws -> AGCaptureResult {
        try await finishVideoRecording(reason: .user)
    }

    private func finishVideoRecording(reason: AGRecordingStopReason) async throws -> AGCaptureResult {
        if let task = recordingCompletionTask { return try await task.value }
        guard recordingCancellationTask == nil else { throw CancellationError() }
        guard backend.isRecording else {
            throw CameraError.operationFailed(operation: "Video Recording Stop", reason: "There is no active recording to finish.")
        }
        let task = Task<AGCaptureResult, Error> { try await self.performFinalization(reason: reason) }
        recordingCompletionTask = task
        isFinalizingRecording = true
        return try await task.value
    }

    private func performFinalization(reason: AGRecordingStopReason) async throws -> AGCaptureResult {
        defer { recordingCompletionTask = nil; isFinalizingRecording = false }
        do {
            let url = try await backend.stop()
            let result = try await makeResult(url)
            recordingRequestID = nil
            isRecording = false
            recordingAudioEnabled = false
            await backend.restoreLivePhotos(configuration: configuration)
            onRestored?()
            lastVideoURL = result.fileURL; lastStoppedVideoURL = result.fileURL
            recordingProgress = AGRecordingProgress(duration: result.metadata.duration ?? recordingProgress.elapsedDuration,
                bytes: result.fileSize, limits: activeRecordingLimits)
            onVideoStopped?(result.fileURL)
            events.publishCapture(result)
            events.publishRecordingCompletion(.finished(result, reason: reason))
            return result
        } catch {
            recordingRequestID = nil; isRecording = false; recordingAudioEnabled = false
            let failure = events.reportError(error, operation: "Video Recording Stop")
            events.publishRecordingCompletion(.failed(failure))
            throw failure
        }
    }

    /// Cancellation discards the unfinished file. Finalization, once started, must complete.
    func cancelVideoRecording() async throws {
        if let task = recordingCancellationTask { await task.value; return }
        guard recordingCompletionTask == nil else {
            throw CameraError.operationFailed(operation: "Video Recording Cancellation", reason: "The recording is already finalizing. Wait for completion before deleting its result.")
        }
        guard recordingRequestID != nil || backend.isRecording else { return }
        recordingRequestID = nil
        pendingRecordingLimit = nil
        let task = Task { await self.performCancellation() }
        recordingCancellationTask = task
        await task.value
    }

    private func performCancellation() async {
        defer { recordingCancellationTask = nil }
        await backend.cancel()
        isRecording = false; recordingAudioEnabled = false; recordingOutput = nil
        lastVideoURL = nil; lastStartedVideoURL = nil
        recordingProgress = .zero
        onSnapshotChange?()
        events.publishRecordingCompletion(.cancelled)
    }
}
