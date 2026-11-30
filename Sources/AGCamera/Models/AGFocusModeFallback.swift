import AVFoundation

/// Controls how an unsupported focus mode is handled.
public enum AGFocusModeFallback: Sendable, Equatable {
    /// Prefer the requested mode, then continuous autofocus, autofocus, and locked focus; leave fixed focus unchanged if none are settable.
    case automatic
    /// Require the requested focus mode.
    case disabled

    func resolve(
        _ requested: AVCaptureDevice.FocusMode,
        isSupported: (AVCaptureDevice.FocusMode) -> Bool,
        log: AGCameraLog? = nil
    ) throws -> AVCaptureDevice.FocusMode? {
        let alternatives: [AVCaptureDevice.FocusMode] = self == .automatic
            ? [.continuousAutoFocus, .autoFocus, .locked] : []
        var checked = Set<Int>()
        for mode in [requested] + alternatives where checked.insert(mode.rawValue).inserted {
            if isSupported(mode) {
                if mode != requested {
                    log?.warning("Focus mode \(requested.agDisplayName) unsupported; using \(mode.agDisplayName)", category: "FocusMode")
                }
                return mode
            }
        }
        if self == .automatic {
            log?.warning("No focus modes are settable; leaving the camera's existing focus unchanged", category: "FocusMode")
            return nil
        }
        throw CameraError.unsupportedSetting(name: "Focus Mode", value: requested.agDisplayName)
    }
}
