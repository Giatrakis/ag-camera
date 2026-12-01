import AVFoundation
import CoreGraphics

struct AGExposureBiasState: Sendable {
    let current: Float
    let minimum: Float
    let maximum: Float
}

@MainActor
final class AGFocusExposureManager {
    private let log: AGCameraLog
    private let sessionManager: AGSessionManager

    init(sessionManager: AGSessionManager, log: AGCameraLog) {
        self.log = log
        self.sessionManager = sessionManager
    }

    func configureDefaultModes(
        focusMode: AVCaptureDevice.FocusMode,
        focusModeFallback: AGFocusModeFallback = .automatic,
        exposureMode: AVCaptureDevice.ExposureMode,
        exposureFallback: AGCameraFallback = .automatic
    ) async throws {
        try await sessionManager.performDeviceOperation(operationName: "Focus and Exposure Setup") { [log] device, _ in
            let focus = try focusModeFallback.resolve(focusMode, isSupported: device.isFocusModeSupported, log: log)
            let exposure = try exposureFallback.exposureMode(exposureMode, on: device, log: log)
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if let focus { device.focusMode = focus }
            device.exposureMode = exposure
        }
    }

    func setFocus(at point: CGPoint, fallback: AGCameraFallback = .automatic) async throws {
        try await sessionManager.performDeviceOperation(operationName: "Focus Point Change") { [log] device, _ in
            guard device.isFocusPointOfInterestSupported else {
                if fallback == .automatic { log.fallback(setting: "Focus Point", requested: String(describing: point), applied: "Unchanged", reason: "The camera has no focus point control."); return }
                throw CameraError.unsupportedSetting(name: "Focus Point", value: "Tap to focus")
            }
            let point = try fallback.point(point, name: "Focus Point")
            let mode = try (fallback == .automatic ? AGFocusModeFallback.automatic : .disabled)
                .resolve(.autoFocus, isSupported: device.isFocusModeSupported, log: log)
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.focusPointOfInterest = point
            if let mode { device.focusMode = mode }
        }
    }

    func setFocusMode(_ mode: AVCaptureDevice.FocusMode, fallback: AGFocusModeFallback = .automatic) async throws {
        try await sessionManager.performDeviceOperation(operationName: "Focus Mode Change") { [log] device, _ in
            guard let resolved = try fallback.resolve(mode, isSupported: device.isFocusModeSupported, log: log) else { return }
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.focusMode = resolved
        }
    }

    func setExposure(at point: CGPoint, fallback: AGCameraFallback = .automatic) async throws {
        try await sessionManager.performDeviceOperation(operationName: "Exposure Point Change") { [log] device, _ in
            guard device.isExposurePointOfInterestSupported else {
                if fallback == .automatic { log.fallback(setting: "Exposure Point", requested: String(describing: point), applied: "Unchanged", reason: "The camera has no exposure point control."); return }
                throw CameraError.unsupportedSetting(name: "Exposure Point", value: "Tap to expose")
            }
            let point = try fallback.point(point, name: "Exposure Point")
            let mode = try fallback.exposureMode(.autoExpose, on: device, log: log)
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.exposurePointOfInterest = point
            device.exposureMode = mode
        }
    }

    func setExposureMode(_ mode: AVCaptureDevice.ExposureMode, fallback: AGCameraFallback = .automatic) async throws {
        try await sessionManager.performDeviceOperation(operationName: "Exposure Mode Change") { [log] device, _ in
            let resolved = try fallback.exposureMode(mode, on: device, log: log)
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.exposureMode = resolved
        }
    }

    func exposureBiasState() async throws -> AGExposureBiasState {
        try await sessionManager.performDeviceOperation(operationName: "Exposure Readout") { device, _ in
            AGExposureBiasState(current: device.exposureTargetBias, minimum: device.minExposureTargetBias, maximum: device.maxExposureTargetBias)
        }
    }

    func setExposureBias(_ bias: Float, fallback: AGCameraFallback = .automatic) async throws -> Float {
        return try await sessionManager.performDeviceOperation(operationName: "Exposure Compensation") { [log] device, _ in
            guard device.exposureMode != .custom else {
                if fallback == .automatic { log.fallback(setting: "Exposure Bias", requested: String(bias), applied: String(device.exposureTargetBias), reason: "Custom exposure mode does not support exposure compensation."); return device.exposureTargetBias }
                throw CameraError.operationFailed(operation: "Exposure Compensation", reason: "Exposure compensation cannot be changed while custom exposure is active. Select an automatic exposure mode first.")
            }
            let resolved = Float(try fallback.number(Double(bias), default: 0,
                range: Double(device.minExposureTargetBias)...Double(device.maxExposureTargetBias), name: "Exposure Bias", log: log))
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.setExposureTargetBias(resolved, completionHandler: nil)
            return resolved
        }
    }

    func setFocusAndExposure(at point: CGPoint, resetExposureBias: Bool = false,
                             focusFallback: AGCameraFallback = .automatic, exposureFallback: AGCameraFallback = .automatic) async throws -> Float {
        try await sessionManager.performDeviceOperation(operationName: "Focus and Exposure Change") { [log] device, _ in
            let canFocus = device.isFocusPointOfInterestSupported
            let canExpose = device.isExposurePointOfInterestSupported
            if !canFocus && focusFallback == .disabled { throw CameraError.unsupportedSetting(name: "Focus Point", value: "Tap to focus") }
            if !canExpose && exposureFallback == .disabled { throw CameraError.unsupportedSetting(name: "Exposure Point", value: "Tap to expose") }
            let focusPoint = try focusFallback.point(point, name: "Focus Point")
            let exposurePoint = try exposureFallback.point(point, name: "Exposure Point")
            let focus = canFocus ? try (focusFallback == .automatic ? AGFocusModeFallback.automatic : .disabled)
                .resolve(.autoFocus, isSupported: device.isFocusModeSupported, log: log) : device.focusMode
            let exposure = canExpose ? try exposureFallback.exposureMode(.autoExpose, on: device, log: log) : device.exposureMode
            if !canFocus || !canExpose { log.fallback(setting: "Focus/Exposure Points", requested: String(describing: point), applied: "Supported controls only", reason: "One or more point controls are unavailable.") }
            if resetExposureBias && exposure == .custom && exposureFallback == .disabled {
                throw CameraError.unsupportedSetting(name: "Exposure Bias", value: "Reset in custom exposure mode")
            }
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if canFocus {
                device.focusPointOfInterest = focusPoint
                if let focus { device.focusMode = focus }
            }
            if canExpose { device.exposurePointOfInterest = exposurePoint; device.exposureMode = exposure }
            if resetExposureBias && exposure != .custom {
                let bias = min(max(0, device.minExposureTargetBias), device.maxExposureTargetBias)
                device.setExposureTargetBias(bias, completionHandler: nil)
                return bias
            }
            return device.exposureTargetBias
        }
    }

    func lockExposureAndFocus(focusFallback: AGCameraFallback = .automatic, exposureFallback: AGCameraFallback = .automatic) async throws {
        try await sessionManager.performDeviceOperation(operationName: "Focus and Exposure Lock") { [log] device, _ in
            let focus: AVCaptureDevice.FocusMode?
            if device.isFocusModeSupported(.locked) { focus = .locked }
            else if focusFallback == .automatic {
                focus = nil
                log.fallback(setting: "Focus Lock", requested: "Locked", applied: device.focusMode.agDisplayName, reason: "Focus lock is unsupported.")
            } else { throw CameraError.unsupportedSetting(name: "Focus Lock", value: "Locked") }
            let exposure = try exposureFallback.resolve(AVCaptureDevice.ExposureMode.locked, alternatives: [device.exposureMode], name: "Exposure Lock", isSupported: device.isExposureModeSupported, log: log)
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if let focus { device.focusMode = focus }
            device.exposureMode = exposure
        }
    }

    func resetFocusAndExposure(focusFallback: AGFocusModeFallback = .automatic, exposureFallback: AGCameraFallback = .automatic) async throws {
        try await configureDefaultModes(focusMode: .continuousAutoFocus, focusModeFallback: focusFallback,
                                        exposureMode: .continuousAutoExposure, exposureFallback: exposureFallback)
    }
}
