// Compile-only consumer fixture. These functions are deliberately not invoked: captures
// need physical hardware and permissions. This file must never use @testable or internals.
import AVFoundation
import UIKit
import SwiftUI
#if canImport(AGCamera)
import AGCamera
#else
import ag_camera
#endif

@MainActor
func legacyClientStillCompiles() {
    let legacyPolicy: AGFocusModeFallback = .automatic
    let sharedPolicy: AGCameraFallback = legacyPolicy
    let configuration = AGCameraConfiguration(focusModeFallback: sharedPolicy)
    let camera = AGCameraManager(configuration: configuration)
    let _: UIImage? = camera.capturedImage
    camera.lastCapturedPhotoData = nil
    camera.lastVideoURL = nil
    camera.configuration.enableLogging = false
    camera.setFlashMode(.off)
    camera.setPhotoQualityPrioritization(.balanced)
    camera.onPhotoCapture = { _ in }
    camera.onVideoStopped = { _ in }
    _ = AGCameraView(manager: camera)
        .defaultFocusMode(.continuousAutoFocus, fallback: legacyPolicy)
        .sessionPreset(.hd1920x1080, fallback: .presets([.hd1280x720]))
        .onPhotoCapture { _ in }.onVideoStopped { _ in }.onError { _ in }
}

@MainActor
func currentClientStillCompiles(camera: AGCameraManager) async throws {
    let _: AGCameraConfiguration = camera.requestedConfiguration
    let _: AGCameraAppliedSettings? = camera.appliedSettings
    try camera.updateFlashMode(.off)
    try camera.updatePhotoQualityPrioritization(.quality)
    try await camera.updateVideoStabilizationMode(.standard)
    try await camera.setFocusMode(.continuousAutoFocus, fallback: AGCameraFallback.automatic)
    let _: Data = try await camera.capturePhoto()
    let _: AGCaptureResult = try await camera.capturePhotoResult()
    let _: AGPhotoCaptureResult = try await camera.captureSelectedPhoto()
    let _: AGCaptureResult = try await camera.captureSelectedResult()
    let _: URL = try await camera.startVideoRecording()
    let _: AGCaptureResult = try await camera.stopVideoRecordingResult()
    try await camera.cancelVideoRecording()
}
