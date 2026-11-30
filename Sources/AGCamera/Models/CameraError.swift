import AVFoundation
import Foundation

public enum CameraError: LocalizedError, Sendable, Equatable {
    // Retained for clients that already use these cases.
    case permissionDenied
    case microphonePermissionDenied
    case cameraNotAvailable
    case setupFailed
    case captureFailed
    case livePhotoUnavailable
    case unsupportedPhotoFormat
    case recordingFailed
    case invalidConfiguration
    case cameraSwitchInProgress

    case photoLibraryPermissionDenied
    case sessionNotConfigured
    case invalidSetting(name: String, value: String, requirement: String)
    case unsupportedSetting(name: String, value: String)
    case unsupportedSessionPreset(requested: String, attempted: [String])
    case operationFailed(operation: String, reason: String)

    /// A specific heading for the built-in alert or a client's custom error UI.
    public var title: String {
        switch self {
        case .permissionDenied: return "Camera Access Denied"
        case .microphonePermissionDenied: return "Microphone Access Denied"
        case .photoLibraryPermissionDenied: return "Photo Library Access Denied"
        case .cameraNotAvailable: return "Camera Unavailable"
        case .setupFailed: return "Camera Setup Failed"
        case .captureFailed: return "Photo Capture Failed"
        case .livePhotoUnavailable: return "Live Photo Unavailable"
        case .unsupportedPhotoFormat: return "Photo Format Unavailable"
        case .recordingFailed: return "Video Recording Failed"
        case .invalidConfiguration: return "Invalid Camera Settings"
        case .cameraSwitchInProgress: return "Camera Switch in Progress"
        case .sessionNotConfigured: return "Camera Not Ready"
        case .invalidSetting(let name, _, _): return "Invalid \(name)"
        case .unsupportedSetting(let name, _): return "\(name) Unavailable"
        case .unsupportedSessionPreset: return "Session Preset Unavailable"
        case .operationFailed(let operation, _): return "\(operation) Failed"
        }
    }

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Camera access is denied. Enable camera access for this app in Settings."
        case .microphonePermissionDenied:
            return "Microphone access is denied. Enable microphone access for this app in Settings to record video or Live Photos."
        case .photoLibraryPermissionDenied:
            return "Saving to Photos is not allowed. Enable photo library access for this app in Settings, then save again."
        case .cameraNotAvailable:
            return "The selected camera is unavailable. Select another camera or try again when the camera is available."
        case .setupFailed:
            return "The camera session could not be prepared. Close the camera and try again."
        case .captureFailed:
            return "No completed photo was returned. Wait for the camera to be ready and try again."
        case .livePhotoUnavailable:
            return "Live Photo capture is unavailable with the current camera and session settings. Use a supported camera and preset, or turn Live Photos off."
        case .unsupportedPhotoFormat:
            return "The selected photo format is unavailable with the current camera and session settings. Choose an available photo format or use automatic selection."
        case .recordingFailed:
            return "The video could not be recorded. Wait for the camera to be ready and try again."
        case .invalidConfiguration:
            return "The requested camera settings could not be applied. Choose settings supported by the selected camera."
        case .cameraSwitchInProgress:
            return "The camera is switching. Wait for the switch to finish, then try again."
        case .sessionNotConfigured:
            return "The camera session has not been configured. Finish camera setup before using this control."
        case .invalidSetting(let name, let value, let requirement):
            return "\(name) is \(value). \(requirement)"
        case .unsupportedSetting(let name, let value):
            return "\(name) \(value) is not supported by the selected camera or session. Choose a supported value."
        case .unsupportedSessionPreset(let requested, let attempted):
            let alternatives = attempted.filter { $0 != requested }
            if alternatives.isEmpty {
                return "The selected camera and session outputs do not support \(requested). Choose a supported session preset or enable preset fallback."
            }
            return "The selected camera and session outputs do not support \(requested) or any attempted fallback: \(alternatives.joined(separator: ", ")). Choose another preset or camera."
        case .operationFailed(_, let reason):
            return reason
        }
    }

    /// Preserve known camera errors and retain the system's explanation for other failures.
    static func wrapping(_ error: Error, operation: String) -> CameraError {
        error as? CameraError ?? .operationFailed(operation: operation, reason: error.localizedDescription)
    }

    static func validatePositive(_ value: Double, name: String) throws {
        guard value.isFinite, value > 0 else {
            throw CameraError.invalidSetting(name: name, value: String(value), requirement: "Use a finite number greater than zero.")
        }
    }

    static func validateTorchLevel(_ value: Float) throws {
        guard value.isFinite, (0...1).contains(value) else {
            throw CameraError.invalidSetting(name: "Torch Level", value: String(value), requirement: "Use a finite number from 0 to 1.")
        }
    }
}

extension AVCaptureSession.Preset {
    var agDisplayName: String {
        switch self {
        case .photo: return "Photo"
        case .high: return "High"
        case .medium: return "Medium"
        case .low: return "Low"
        case .hd4K3840x2160: return "3840 × 2160 (4K)"
        case .hd1920x1080: return "1920 × 1080 (1080p)"
        case .hd1280x720: return "1280 × 720 (720p)"
        case .vga640x480: return "640 × 480 (VGA)"
        case .cif352x288: return "352 × 288 (CIF)"
        case .iFrame960x540: return "960 × 540 (iFrame)"
        case .iFrame1280x720: return "1280 × 720 (iFrame)"
        case .inputPriority: return "Input Priority"
        default: return rawValue
        }
    }
}

extension AVCaptureDevice.FocusMode {
    var agDisplayName: String {
        switch self {
        case .locked: return "Locked"
        case .autoFocus: return "Autofocus"
        case .continuousAutoFocus: return "Continuous Autofocus"
        @unknown default: return String(rawValue)
        }
    }
}

extension AVCaptureDevice.ExposureMode {
    var agDisplayName: String {
        switch self {
        case .locked: return "Locked"
        case .autoExpose: return "Auto Exposure"
        case .continuousAutoExposure: return "Continuous Auto Exposure"
        case .custom: return "Custom"
        @unknown default: return String(rawValue)
        }
    }
}
