//
//  AGQualitySettingsManager.swift
//  ag-camera
//

import AVFoundation

@MainActor
class AGQualitySettingsManager {

    private let sessionManager: AGSessionManager
    private var preferredVideoStabilizationMode: AVCaptureVideoStabilizationMode?
    private var stabilizationFallback: AGCameraFallback = .automatic

    var currentSessionPreset: AVCaptureSession.Preset {
        sessionManager.currentSessionPreset
    }

    var supportedSessionPresets: [AVCaptureSession.Preset] {
        sessionManager.supportedSessionPresets
    }

    init(sessionManager: AGSessionManager) {
        self.sessionManager = sessionManager
    }

    func setSessionPreset(_ preset: AVCaptureSession.Preset, fallback: AGSessionPresetFallback = .automatic) async throws {
        try await sessionManager.setSessionPreset(preset, fallback: fallback)
    }

    func setPhotoQualityPrioritization(_ prioritization: AVCapturePhotoOutput.QualityPrioritization) {
        sessionManager.setPhotoQualityPrioritization(prioritization)
    }

    func setVideoStabilizationMode(_ mode: AVCaptureVideoStabilizationMode, fallback: AGCameraFallback = .automatic) async throws {
        stabilizationFallback = fallback
        preferredVideoStabilizationMode = mode
        try await applyVideoStabilizationMode()
    }

    func applyVideoStabilizationMode(fallback: AGCameraFallback? = nil) async throws {
        guard let mode = preferredVideoStabilizationMode else { return }
        try await sessionManager.applyVideoStabilizationMode(mode, fallback: fallback ?? stabilizationFallback)
    }

    func setFrameRate(fps: Int32, fallback: AGCameraFallback = .automatic) async throws {
        try await sessionManager.setFrameRate(fps: fps, fallback: fallback)
    }
}
