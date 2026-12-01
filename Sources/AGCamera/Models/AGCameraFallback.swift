import AVFoundation
import CoreGraphics

/// How unsupported or invalid optional camera settings are handled.
public enum AGCameraFallback: Sendable, Equatable {
    case automatic
    case disabled

    func resolve<Value: Equatable>(
        _ requested: Value, alternatives: [Value], name: String,
        isSupported: (Value) -> Bool, log: AGCameraLog? = nil
    ) throws -> Value {
        var checked: [Value] = []
        for value in [requested] + (self == .automatic ? alternatives : []) where !checked.contains(value) {
            checked.append(value)
            if isSupported(value) {
                if value != requested { log?.fallback(setting: name, requested: String(describing: requested), applied: String(describing: value), reason: "The requested value is unsupported.") }
                return value
            }
        }
        throw CameraError.unsupportedSetting(name: name, value: String(describing: requested))
    }

    func number(_ requested: Double, default defaultValue: Double, range: ClosedRange<Double>, name: String, log: AGCameraLog? = nil) throws -> Double {
        guard requested.isFinite, range.contains(requested) else {
            if self == .disabled {
                throw CameraError.invalidSetting(name: name, value: String(requested), requirement: "Use a finite value from \(range.lowerBound) to \(range.upperBound).")
            }
            let value = min(max(requested.isFinite ? requested : defaultValue, range.lowerBound), range.upperBound)
            log?.fallback(setting: name, requested: String(describing: requested), applied: String(describing: value), reason: "The requested value is unsupported.")
            return value
        }
        return requested
    }

    func positive(_ value: Double, default defaultValue: Double, name: String, log: AGCameraLog? = nil) throws -> Double {
        if value.isFinite, value > 0 { return value }
        if self == .disabled { try CameraError.validatePositive(value, name: name) }
        log?.fallback(setting: name, requested: String(value), applied: String(defaultValue), reason: "The requested value must be finite and positive.")
        return defaultValue
    }

    func exposureMode(_ requested: AVCaptureDevice.ExposureMode, on device: AVCaptureDevice, log: AGCameraLog? = nil) throws -> AVCaptureDevice.ExposureMode {
        do {
            return try resolve(requested, alternatives: [.continuousAutoExposure, .autoExpose, .locked], name: "Exposure Mode", isSupported: device.isExposureModeSupported, log: log)
        } catch {
            throw CameraError.unsupportedSetting(name: "Exposure Mode", value: requested.agDisplayName)
        }
    }

    func frameRate(_ requested: Double, ranges: [ClosedRange<Double>], log: AGCameraLog? = nil) throws -> Double {
        let valid = requested.isFinite && requested > 0
        if valid, ranges.contains(where: { $0.contains(requested) }) { return requested }
        guard self == .automatic, !ranges.isEmpty else {
            throw CameraError.unsupportedSetting(name: "Video Frame Rate", value: "\(requested) fps; supported ranges: \(ranges)")
        }
        let target = valid ? requested : 30
        let selected = ranges.map { min(max(target, $0.lowerBound), $0.upperBound) }
            .min { abs($0 - target) == abs($1 - target) ? $0 < $1 : abs($0 - target) < abs($1 - target) }!
        log?.fallback(setting: "Video Frame Rate", requested: String(requested), applied: String(selected), reason: "Selected the nearest supported frame rate.")
        return selected
    }

    func point(_ point: CGPoint, name: String) throws -> CGPoint {
        CGPoint(
            x: try number(Double(point.x), default: 0.5, range: 0...1, name: name),
            y: try number(Double(point.y), default: 0.5, range: 0...1, name: name)
        )
    }
}

/// Settings that can override the camera's global fallback policy.
public enum AGCameraSetting: String, CaseIterable, Sendable {
    case cameraPosition, flash, zoom, maxFrontZoom, maxBackZoom, torch
    case focusMode, exposureMode, focusPoint, exposurePoint, exposureBias
    case sessionPreset, photoQuality, photoFormat, photoAspectRatio, livePhoto
    case frameRate, videoCodec, videoStabilization, mirroring
}
