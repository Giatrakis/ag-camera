import AVFoundation
import Testing
#if canImport(AGCamera)
@testable import AGCamera
#else
@testable import ag_camera
#endif

@MainActor
struct AGStabilizationContractTests {
    @Test
    func focusPolicyUsesTheSharedTypeWithoutBreakingTheOldSpelling() {
        let old: AGFocusModeFallback = .disabled
        let shared: AGCameraFallback = old
        #expect(shared == .disabled)
        let config = AGCameraConfiguration(fallback: .automatic, focusModeFallback: shared)
        #expect(config.effectiveFocusModeFallback == .disabled)
    }

    @Test
    func normalizationDoesNotOverwriteRequestedPreferences() throws {
        let request = AGCameraConfiguration(defaultZoomScale: -1, maxFrontZoomFactor: -1, torchLevel: 2, videoFrameRate: 0)
        let defaults = try request.normalizedDefaults(log: AGCameraLog(enabled: false))
        #expect(request.defaultZoomScale == -1)
        #expect(request.torchLevel == 2)
        #expect(request.videoFrameRate == 0)
        #expect(defaults.defaultZoomScale == 1)
        #expect(defaults.maxFrontZoomFactor == 3)
        #expect(defaults.torchLevel == 1)
        #expect(defaults.videoFrameRate == 30)
    }

    @Test
    func explicitInitialConfigurationIsStoredWithoutClaimingHardwareWasApplied() throws {
        let camera = AGCameraManager()
        let request = AGCameraConfiguration(defaultCameraPosition: .front, defaultZoomScale: 2, torchLevel: 0.5)
        try camera.configure(request)
        #expect(camera.requestedConfiguration.defaultCameraPosition == .front)
        #expect(camera.requestedConfiguration.defaultZoomScale == 2)
        #expect(camera.currentCameraPosition == .front)
        #expect(camera.appliedSettings == nil)
        #expect(!camera.isSessionConfigured)
    }

    @Test
    func checkedAndCompatibilitySettersHaveExplicitErrorContracts() throws {
        let camera = AGCameraManager()
        let invalid = AVCapturePhotoOutput.QualityPrioritization(rawValue: 999)!
        #expect(throws: CameraError.self) {
            try camera.updatePhotoQualityPrioritization(invalid, fallback: .disabled)
        }
        #expect(camera.error == nil) // The throwing caller owns this error.
        var notifications = 0
        camera.onError = { _ in notifications += 1 }
        camera.setPhotoQualityPrioritization(invalid, fallback: .disabled)
        #expect(camera.error != nil)
        #expect(notifications == 1)
        #expect(camera.requestedConfiguration.photoQualityPrioritization == .quality)
    }
}
