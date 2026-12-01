import AVFoundation
import Foundation

public enum AGCameraErrorPresentation: Sendable { case alert, callbackOnly }

public enum AGRecordingAudioPolicy: Sendable {
    case required, optional, disabled

    func includesAudio(authorized: Bool) throws -> Bool {
        switch self {
        case .disabled: return false
        case .optional: return authorized
        case .required:
            guard authorized else { throw CameraError.microphonePermissionDenied }
            return true
        }
    }
}

public struct AGCameraFallbackEvent: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let setting: String
    public let requestedValue: String
    public let appliedValue: String
    public let reason: String
    public let timestamp: Date

    init(setting: String, requested: String, applied: String, reason: String) {
        id = UUID(); self.setting = setting; requestedValue = requested
        appliedValue = applied; self.reason = reason; timestamp = Date()
    }
}

/// Snapshot of actual device settings. Recording output dimensions/codec are supplied separately
/// once the writer receives frames; a session preset alone does not guarantee their values.
public struct AGCameraAppliedSettings: Equatable, Sendable {
    public let cameraPosition: AVCaptureDevice.Position
    public let sessionPreset: AVCaptureSession.Preset
    public let focusMode: AVCaptureDevice.FocusMode
    public let exposureMode: AVCaptureDevice.ExposureMode
    /// Device-configured fixed frame rate, not a measured frame counter; nil for automatic rate.
    public let videoFrameRate: Double?
    public let automaticVideoFrameRate: Bool
    public let zoomFactor: Double
    public let flashMode: AVCaptureDevice.FlashMode
    public let torchEnabled: Bool
    public let torchLevel: Float
    public let photoQualityPrioritization: AVCapturePhotoOutput.QualityPrioritization
    /// Effective request selection; `.automatic` delegates encoding to AVFoundation.
    public let photoFormat: AGPhotoFormat
    public let lastCaptureMetadata: AGCaptureMetadata?
    public let livePhotoMode: AGLivePhotoMode
    public let recordingAudioEnabled: Bool
    public let recordingWidth: Int?
    public let recordingHeight: Int?
    public let recordingCodec: String?
}

public struct AGRecordingLimits: Equatable, Sendable {
    public var maximumDuration: TimeInterval?
    /// A stop threshold, not a hard encoded-size guarantee: buffered data and final metadata
    /// can make the completed file exceed this value.
    public var maximumFileSize: Int64?

    public init(maximumDuration: TimeInterval? = nil, maximumFileSize: Int64? = nil) {
        self.maximumDuration = maximumDuration; self.maximumFileSize = maximumFileSize
    }

    func validate() throws {
        if let maximumDuration {
            try CameraError.validatePositive(maximumDuration, name: "Maximum Recording Duration")
            guard maximumDuration <= Double(Int64.max / 1_000_000_000) else {
                throw CameraError.invalidSetting(name: "Maximum Recording Duration", value: String(maximumDuration), requirement: "The duration exceeds the supported timer interval.")
            }
        }
        if let maximumFileSize, maximumFileSize <= 0 {
            throw CameraError.invalidSetting(name: "Maximum Recording File Size", value: String(maximumFileSize), requirement: "Use a number of bytes greater than zero.")
        }
    }
}

public enum AGRecordingStopReason: Sendable, Equatable { case user, durationLimit, fileSizeLimit }

public struct AGRecordingProgress: Sendable, Equatable {
    public let elapsedDuration: TimeInterval
    public let fileSize: Int64
    public let durationFraction: Double?
    public let fileSizeFraction: Double?

    static let zero = AGRecordingProgress(elapsedDuration: 0, fileSize: 0, durationFraction: nil, fileSizeFraction: nil)

    init(duration: Double, bytes: Int64, limits: AGRecordingLimits) {
        elapsedDuration = max(0, duration); fileSize = max(0, bytes)
        durationFraction = limits.maximumDuration.flatMap { $0 > 0 ? min(1, max(0, duration / $0)) : nil }
        fileSizeFraction = limits.maximumFileSize.flatMap { $0 > 0 ? min(1, max(0, Double(bytes) / Double($0))) : nil }
    }

    private init(elapsedDuration: Double, fileSize: Int64, durationFraction: Double?, fileSizeFraction: Double?) {
        self.elapsedDuration = elapsedDuration; self.fileSize = fileSize
        self.durationFraction = durationFraction; self.fileSizeFraction = fileSizeFraction
    }
}

public enum AGRecordingCompletion: Sendable, Equatable {
    case finished(AGCaptureResult, reason: AGRecordingStopReason)
    case cancelled
    case failed(CameraError)
}

struct AGCameraErrorEvent: Identifiable, Equatable {
    let id = UUID()
    let error: CameraError
}

struct AGRecordingOutputSettings: Sendable, Equatable {
    let recordingID: UUID
    let width: Int
    let height: Int
    let codec: String
    let includesAudio: Bool
}

enum AGCameraIntegrationEvent {
    case fallback(AGCameraFallbackEvent)
    case capture(AGCaptureResult)
    case recordingCompletion(AGRecordingCompletion)
    case error(AGCameraErrorEvent)
}
