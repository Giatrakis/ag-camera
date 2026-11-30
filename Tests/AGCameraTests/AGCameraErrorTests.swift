import AVFoundation
import Foundation
import Testing
#if canImport(AGCamera)
@testable import AGCamera
#else
@testable import ag_camera
#endif

struct AGCameraErrorTests {
    @Test
    func presetFailureNamesRequestedAndAttemptedPresets() {
        do {
            _ = try AGSessionPresetFallback.presets([.hd1280x720, .vga640x480, .hd1280x720])
                .resolve(.hd1920x1080) { _ in false }
            Issue.record("Unsupported presets must fail")
        } catch let error as CameraError {
            #expect(error == .unsupportedSessionPreset(
                requested: "1920 × 1080 (1080p)",
                attempted: ["1920 × 1080 (1080p)", "1280 × 720 (720p)", "640 × 480 (VGA)"]
            ))
            #expect(error.title == "Session Preset Unavailable")
            #expect(error.localizedDescription.contains("1080p"))
            #expect(error.localizedDescription.contains("720p"))
            #expect(error.localizedDescription.contains("VGA"))
            #expect(!error.localizedDescription.contains("enable preset fallback"))
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test
    func disabledFallbackSuggestsEnablingFallback() {
        do {
            _ = try AGSessionPresetFallback.disabled.resolve(.hd1920x1080) { _ in false }
            Issue.record("An unsupported preset must fail")
        } catch let error as CameraError {
            #expect(error.localizedDescription.contains("enable preset fallback"))
            #expect(!error.localizedDescription.contains("attempted fallback"))
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test
    func nativeErrorsKeepTheirExplanationAndOperation() {
        let native = NSError(domain: "TestWriter", code: 1, userInfo: [NSLocalizedDescriptionKey: "The storage device is full."])
        let error = CameraError.wrapping(native, operation: "Video Recording")
        #expect(error.title == "Video Recording Failed")
        #expect(error.localizedDescription == "The storage device is full.")
        #expect(CameraError.wrapping(error, operation: "Camera Setup") == error)
    }

    @Test
    func photoLibraryDenialDoesNotAskForCameraPermission() {
        let error = CameraError.photoLibraryPermissionDenied
        #expect(error.title == "Photo Library Access Denied")
        #expect(error.localizedDescription.contains("photo library access"))
        #expect(!error.localizedDescription.contains("camera access"))
    }

    @MainActor @Test
    func setupReportsTheSameSpecificErrorToCallerAndCallback() async {
        let manager = AGCameraManager(configuration: .init(fallback: .disabled, handlePermissions: false, defaultZoomScale: 0))
        var reported: CameraError?
        manager.onError = { reported = $0 }
        do {
            try await manager.setupSession()
            Issue.record("Invalid default zoom must fail before camera access")
        } catch let error as CameraError {
            #expect(error == .invalidSetting(name: "Default Zoom", value: "0.0", requirement: "Use a finite number greater than zero."))
            #expect(error == manager.error)
            #expect(error == reported)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test(arguments: [Double.nan, .infinity, -.infinity, 0, -1])
    func invalidNumbersExplainWhichSettingFailed(value: Double) {
        do {
            try CameraError.validatePositive(value, name: "Zoom Factor")
            Issue.record("Invalid zoom must fail")
        } catch let error as CameraError {
            #expect(error.title == "Invalid Zoom Factor")
            #expect(error.localizedDescription.contains("finite number greater than zero"))
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test(arguments: [Float.nan, .infinity, -0.1, 1.1])
    func invalidTorchLevelExplainsAllowedRange(value: Float) {
        do {
            try CameraError.validateTorchLevel(value)
            Issue.record("Invalid torch level must fail")
        } catch let error as CameraError {
            #expect(error.title == "Invalid Torch Level")
            #expect(error.localizedDescription.contains("from 0 to 1"))
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test
    func unsupportedModesHaveDistinctMessages() {
        let focus = CameraError.unsupportedSetting(name: "Focus Mode", value: AVCaptureDevice.FocusMode.continuousAutoFocus.agDisplayName)
        let exposure = CameraError.unsupportedSetting(name: "Exposure Mode", value: AVCaptureDevice.ExposureMode.custom.agDisplayName)
        #expect(focus.title != exposure.title)
        #expect(focus.localizedDescription.contains("Continuous Autofocus"))
        #expect(exposure.localizedDescription.contains("Custom"))
    }
}
