import AVFoundation
import Testing
#if canImport(AGCamera)
@testable import AGCamera
#else
@testable import ag_camera
#endif

struct AGFocusModeFallbackTests {
    @Test(arguments: [AVCaptureDevice.FocusMode.locked, .autoFocus, .continuousAutoFocus])
    func requestedModeWinsWhenSupported(requested: AVCaptureDevice.FocusMode) throws {
        let resolved = try AGFocusModeFallback.automatic.resolve(requested) { _ in true }
        #expect(resolved == requested)
    }

    @Test
    func fixedFocusCameraFallsBackToLockedFocus() throws {
        let resolved = try AGFocusModeFallback.automatic.resolve(.continuousAutoFocus) { $0 == .locked }
        #expect(resolved == .locked)
    }

    @Test
    func continuousFocusFallsBackToSingleAutofocusBeforeLocking() throws {
        let resolved = try AGFocusModeFallback.automatic.resolve(.continuousAutoFocus) {
            $0 == .autoFocus || $0 == .locked
        }
        #expect(resolved == .autoFocus)
    }

    @Test
    func unavailableSingleAutofocusPrefersContinuousAutofocus() throws {
        let resolved = try AGFocusModeFallback.automatic.resolve(.autoFocus) {
            $0 == .continuousAutoFocus || $0 == .locked
        }
        #expect(resolved == .continuousAutoFocus)
    }

    @Test
    func unsupportedModeStillFailsWhenFallbackIsDisabled() {
        #expect(throws: CameraError.unsupportedSetting(name: "Focus Mode", value: "Continuous Autofocus")) {
            try AGFocusModeFallback.disabled.resolve(.continuousAutoFocus) { $0 == .locked }
        }
    }

    @Test
    func cameraWithNoSettableFocusModesKeepsExistingFocus() throws {
        var attempted: [AVCaptureDevice.FocusMode] = []
        let resolved = try AGFocusModeFallback.automatic.resolve(.continuousAutoFocus) {
            attempted.append($0)
            return false
        }
        #expect(resolved == nil)
        #expect(attempted == [.continuousAutoFocus, .autoFocus, .locked])
    }

    @Test
    func strictModeStillRejectsCameraWithNoSettableFocusModes() {
        #expect(throws: CameraError.unsupportedSetting(name: "Focus Mode", value: "Continuous Autofocus")) {
            try AGFocusModeFallback.disabled.resolve(.continuousAutoFocus) { _ in false }
        }
    }

    @MainActor @Test
    func focusFallbackDefaultsAndModifierOverridesArePreserved() {
        let manager = AGCameraManager()
        let view = AGCameraView(manager: manager)
            .defaultFocusMode(.continuousAutoFocus, fallback: .disabled)
        #expect(AGCameraConfiguration.default.focusModeFallback == .automatic)
        #expect(manager.configuration.focusModeFallback == .automatic)
        #expect(view.configuration.focusModeFallback == .disabled)
        #expect(view.defaultFocusMode(.autoFocus).configuration.focusModeFallback == .automatic)
        #expect(AGCameraConfiguration(focusModeFallback: .disabled).focusModeFallback == .disabled)
    }
}
