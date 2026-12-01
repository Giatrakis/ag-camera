import AVFoundation

/// Compatibility spelling. Use `AGCameraFallback` for all general setting policies.
public typealias AGFocusModeFallback = AGCameraFallback

extension AGCameraFallback {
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
                    log?.fallback(setting: "Focus Mode", requested: requested.agDisplayName, applied: mode.agDisplayName, reason: "The requested focus mode is unsupported.")
                }
                return mode
            }
        }
        if self == .automatic {
            log?.fallback(setting: "Focus Mode", requested: requested.agDisplayName, applied: "Unchanged", reason: "The camera has no settable focus modes.")
            return nil
        }
        throw CameraError.unsupportedSetting(name: "Focus Mode", value: requested.agDisplayName)
    }
}
