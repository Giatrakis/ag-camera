import AVFoundation
import Foundation

/// Only the operations and signals needed by the recording workflow. Test implementations
/// can suspend individual operations to exercise cancellation and finalization races.
@MainActor
protocol AGRecordingBackend: AnyObject {
    var isRecording: Bool { get }
    var onRecordingStateChanged: ((Bool, TimeInterval) -> Void)? { get set }
    var onRecordingProgress: ((AGRecordingProgress) -> Void)? { get set }
    var onRecordingOutputSettings: ((AGRecordingOutputSettings) -> Void)? { get set }
    var onRecordingLimitReached: ((UUID, AGRecordingStopReason) -> Void)? { get set }
    func authorizeAudio(handlePermissions: Bool) async -> Bool
    func prepare(configuration: AGCameraConfiguration, includeAudio: Bool) async throws
    func configure(configuration: AGCameraConfiguration) async throws
    func start(configuration: AGCameraConfiguration, includeAudio: Bool, limits: AGRecordingLimits,
               recordingID: UUID, audioMayFallback: Bool) async throws -> URL
    func stop() async throws -> URL
    func cancel() async
    func restoreLivePhotos(configuration: AGCameraConfiguration) async
}

@MainActor
final class AGCameraRecordingBackend: AGRecordingBackend {
    private let session: AGSessionManager
    private let capture: AGCaptureManager
    private let permissions: AGPermissionManager
    private let quality: AGQualitySettingsManager

    init(session: AGSessionManager, capture: AGCaptureManager, permissions: AGPermissionManager, quality: AGQualitySettingsManager) {
        self.session = session; self.capture = capture; self.permissions = permissions; self.quality = quality
    }

    var isRecording: Bool { capture.isRecording }
    var onRecordingStateChanged: ((Bool, TimeInterval) -> Void)? {
        get { capture.onRecordingStateChanged } set { capture.onRecordingStateChanged = newValue }
    }
    var onRecordingProgress: ((AGRecordingProgress) -> Void)? {
        get { capture.onRecordingProgress } set { capture.onRecordingProgress = newValue }
    }
    var onRecordingOutputSettings: ((AGRecordingOutputSettings) -> Void)? {
        get { capture.onRecordingOutputSettings } set { capture.onRecordingOutputSettings = newValue }
    }
    var onRecordingLimitReached: ((UUID, AGRecordingStopReason) -> Void)? {
        get { capture.onRecordingLimitReached } set { capture.onRecordingLimitReached = newValue }
    }

    func authorizeAudio(handlePermissions: Bool) async -> Bool {
        if handlePermissions { return await permissions.requestMicrophonePermission() }
        return permissions.isMicrophoneAuthorized
    }

    func prepare(configuration: AGCameraConfiguration, includeAudio: Bool) async throws {
        try await session.prepareVideoRecording(videoOutput: capture.recordingVideoOutput, audioOutput: capture.recordingAudioOutput,
            mirrorFrontCamera: configuration.mirrorFrontCamera, mirrorFallback: configuration.fallbackPolicy(for: .mirroring), includeAudio: includeAudio)
    }

    func configure(configuration: AGCameraConfiguration) async throws {
        try await quality.applyVideoStabilizationMode(fallback: configuration.fallbackPolicy(for: .videoStabilization))
        try await quality.setFrameRate(fps: configuration.videoFrameRate, fallback: configuration.fallbackPolicy(for: .frameRate))
    }

    func start(configuration: AGCameraConfiguration, includeAudio: Bool, limits: AGRecordingLimits,
               recordingID: UUID, audioMayFallback: Bool) async throws -> URL {
        capture.configureFallbacks(configuration)
        capture.videoCodec = configuration.videoCodec
        return try await capture.startVideoRecording(includeAudio: includeAudio, limits: limits,
            recordingID: recordingID, audioMayFallback: audioMayFallback)
    }

    func stop() async throws -> URL { try await capture.stopVideoRecording() }
    func cancel() async { await capture.cancelVideoRecording() }

    func restoreLivePhotos(configuration: AGCameraConfiguration) async {
        _ = try? await session.configureLivePhotoCapture(enabled: configuration.livePhotoMode != .off && permissions.isMicrophoneAuthorized, keepAudioInput: false)
    }
}
