//
//  AGDeviceControlManager.swift
//  ag-camera
//

import AVFoundation

@MainActor
class AGDeviceControlManager {

    private let log: AGCameraLog
    private let sessionManager: AGSessionManager

    var isFlashAvailable: Bool {
        guard let device = sessionManager.currentDevice else { return false }
        return device.hasFlash && device.isFlashAvailable
    }

    init(sessionManager: AGSessionManager, log: AGCameraLog) {
        self.log = log
        self.sessionManager = sessionManager
    }

    @discardableResult
    func setTorch(enabled: Bool, level: Float = 1.0, fallback: AGCameraFallback = .automatic) async throws -> Bool {
        let level = Float(try fallback.number(Double(level), default: 1, range: 0...1, name: "Torch Level", log: log))

        let shouldEnable = enabled && level > 0
        return try await sessionManager.performDeviceOperation(operationName: "Torch") { [log] device, position in
            guard device.hasTorch else {
                if !shouldEnable { return false }
                if fallback == .automatic { log.warning("Torch unavailable; leaving it off", category: "Fallback"); return false }
                throw CameraError.operationFailed(operation: "Torch", reason: "The selected camera has no torch. Select a camera with a torch.")
            }
            guard !shouldEnable || (position == .back && device.isTorchAvailable) else {
                if fallback == .automatic { log.warning("Torch temporarily unavailable; keeping its current state", category: "Fallback"); return device.torchMode == .on }
                throw CameraError.operationFailed(operation: "Torch", reason: "The torch is currently unavailable on this camera. Select the back camera or try again when the torch is available.")
            }
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            if shouldEnable {
                try device.setTorchModeOn(level: level)
                return true
            }
            device.torchMode = .off
            return false
        }
    }

}
