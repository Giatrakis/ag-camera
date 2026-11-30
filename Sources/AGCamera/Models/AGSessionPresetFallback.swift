import AVFoundation

/// Controls what happens when the requested session preset is unsupported.
public enum AGSessionPresetFallback: Sendable, Equatable {
    /// Reject an unsupported preset.
    case disabled
    /// Try lower video resolutions, then adaptive quality presets and finally `.photo`. This is the default.
    case automatic
    /// Try only these presets, in the supplied order, after the requested preset.
    case presets([AVCaptureSession.Preset])

    // Preserve the existing capability reporting order independently of fallback policy.
    static let supportedCandidates: [AVCaptureSession.Preset] = [
        .photo, .high, .medium, .low, .hd1280x720, .hd1920x1080,
        .hd4K3840x2160, .iFrame960x540, .iFrame1280x720,
        .vga640x480, .cif352x288
    ]

    private func candidates(after requested: AVCaptureSession.Preset) -> [AVCaptureSession.Preset] {
        switch self {
        case .disabled:
            return []
        case .presets(let presets):
            return presets
        case .automatic:
            let resolutions: [AVCaptureSession.Preset]
            switch requested {
            case .hd4K3840x2160:
                resolutions = [.hd1920x1080, .hd1280x720, .vga640x480, .cif352x288]
            case .hd1920x1080:
                resolutions = [.hd1280x720, .vga640x480, .cif352x288]
            case .hd1280x720, .iFrame1280x720, .iFrame960x540:
                resolutions = [.vga640x480, .cif352x288]
            case .vga640x480:
                resolutions = [.cif352x288]
            case .cif352x288:
                resolutions = []
            case .medium:
                return [.low, .photo]
            case .low:
                return [.photo]
            case .photo:
                return [.high, .medium, .low]
            default:
                return [.high, .medium, .low, .photo]
            }
            return resolutions + [.medium, .low, .photo]
        }
    }

    func resolve(
        _ requested: AVCaptureSession.Preset,
        isSupported: (AVCaptureSession.Preset) -> Bool
    ) throws -> AVCaptureSession.Preset {
        var checked = Set<AVCaptureSession.Preset>()
        var attempted: [String] = []
        for preset in [requested] + candidates(after: requested) where checked.insert(preset).inserted {
            attempted.append(preset.agDisplayName)
            if isSupported(preset) { return preset }
        }
        throw CameraError.unsupportedSessionPreset(requested: requested.agDisplayName, attempted: attempted)
    }
}
