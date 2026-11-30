import AVFoundation
import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers
#if canImport(AGCamera)
@testable import AGCamera
#else
@testable import ag_camera
#endif

@MainActor
struct AGCameraViewConfigurationTests {
    @Test
    func photoCaptureIsUnavailableBeforeSessionSetup() {
        let manager = AGCameraManager()

        #expect(manager.capabilities == nil)
        #expect(manager.photoCaptureReadiness == .sessionNotRunning)
        #expect(!manager.isPhotoCaptureReady)
    }

    @Test
    func modifiersKeepConfigurationOnTheViewUntilItAppears() {
        let manager = AGCameraManager()

        let view = AGCameraView(manager: manager)
            .handlePermissions(false)
            .showDefaultControls(false)
            .defaultCameraPosition(.front)
            .defaultZoomScale(2)
            .maxFrontZoomFactor(2.5)
            .maxBackZoomFactor(8)
            .photoQuality(.speed)
            .photoFormat(.heif)
            .photoAspectRatio(.sixteenNine)
            .sessionPreset(.hd1920x1080)
            .videoFrameRate(24)
            .videoCodec(.hevc)
            .mirrorFrontCamera(false)
            .torchLevel(0.4)
            .defaultFocusMode(.locked)
            .defaultExposureMode(.locked)
            .tapToFocusBehavior(.focusOnly)
            .grid(.rule3x3)
            .enableLogging(false)

        #expect(view.configuration.handlePermissions == false)
        #expect(view.configuration.showDefaultControls == false)
        #expect(view.configuration.defaultCameraPosition == .front)
        #expect(view.configuration.defaultZoomScale == 2)
        #expect(view.configuration.maxFrontZoomFactor == 2.5)
        #expect(view.configuration.maxBackZoomFactor == 8)
        #expect(view.configuration.photoQualityPrioritization == .speed)
        #expect(view.configuration.photoFormat == .heif)
        #expect(view.configuration.photoAspectRatio == .sixteenNine)
        #expect(view.configuration.sessionPreset == .hd1920x1080)
        #expect(view.configuration.videoFrameRate == 24)
        #expect(view.configuration.videoCodec == .hevc)
        #expect(view.configuration.mirrorFrontCamera == false)
        #expect(view.configuration.torchLevel == 0.4)
        #expect(view.configuration.defaultFocusMode == .locked)
        #expect(view.configuration.defaultExposureMode == .locked)
        #expect(view.configuration.tapToFocusBehavior == .focusOnly)
        #expect(view.configuration.enableTapToFocus)
        #expect(view.configuration.grid == .rule3x3)
        #expect(view.configuration.enableLogging == false)
        #expect(manager.configuration.handlePermissions == true)
        #expect(manager.configuration.showDefaultControls == true)
        #expect(manager.configuration.defaultCameraPosition == .back)
        #expect(manager.configuration.videoCodec == nil)
        #expect(manager.configuration.photoFormat == .automatic)
        #expect(manager.configuration.enableLogging)
    }

    @Test
    func sessionPresetFallbackIsAutomaticByDefaultAndLastModifierWins() {
        let manager = AGCameraManager()
        let view = AGCameraView(manager: manager)
            .sessionPreset(.hd1920x1080, fallback: .automatic)

        #expect(AGCameraConfiguration.default.sessionPresetFallback == .automatic)
        #expect(view.configuration.sessionPresetFallback == .automatic)
        #expect(manager.configuration.sessionPresetFallback == .automatic)
        #expect(view.sessionPreset(.photo).configuration.sessionPresetFallback == .automatic)
        let custom = view.sessionPreset(.hd1920x1080, fallback: .presets([.hd1280x720]))
        #expect(custom.configuration.sessionPresetFallback == .presets([.hd1280x720]))
        #expect(AGCameraConfiguration(sessionPresetFallback: .automatic).sessionPresetFallback == .automatic)
        #expect(view.sessionPreset(.hd1920x1080, fallback: .disabled).configuration.sessionPresetFallback == .disabled)
        #expect(AGCameraView(manager: manager).sessionPreset(.hd1920x1080).configuration.sessionPresetFallback == .automatic)
    }

    @Test
    func presetSelectionAlwaysPrefersRequestedPreset() throws {
        for policy: AGSessionPresetFallback in [.disabled, .automatic, .presets([.photo])] {
            let preset = try policy.resolve(.hd1920x1080) { _ in true }
            #expect(preset == .hd1920x1080)
        }
    }

    @Test
    func automaticPresetSelectionPrefersLowerVideoResolution() throws {
        let preset = try AGSessionPresetFallback.automatic.resolve(.hd1920x1080) {
            [.photo, .high, .medium, .hd4K3840x2160, .hd1280x720].contains($0)
        }
        #expect(preset == .hd1280x720)
        let photo = try AGSessionPresetFallback.automatic.resolve(.hd1920x1080) { $0 == .photo }
        #expect(photo == .photo)
    }

    @Test
    func automaticPresetSelectionUsesDocumentedOrder() throws {
        let cases: [(AVCaptureSession.Preset, [AVCaptureSession.Preset])] = [
            (.hd4K3840x2160, [.hd1920x1080, .hd1280x720, .vga640x480, .cif352x288, .medium, .low, .photo]),
            (.hd1920x1080, [.hd1280x720, .vga640x480, .cif352x288, .medium, .low, .photo]),
            (.hd1280x720, [.vga640x480, .cif352x288, .medium, .low, .photo]),
            (.iFrame1280x720, [.vga640x480, .cif352x288, .medium, .low, .photo]),
            (.iFrame960x540, [.vga640x480, .cif352x288, .medium, .low, .photo]),
            (.vga640x480, [.cif352x288, .medium, .low, .photo]),
            (.cif352x288, [.medium, .low, .photo]),
            (.medium, [.low, .photo]), (.low, [.photo]),
            (.photo, [.high, .medium, .low]), (.high, [.medium, .low, .photo]),
            (.inputPriority, [.high, .medium, .low, .photo])
        ]
        for (requested, expected) in cases {
            var attempted: [AVCaptureSession.Preset] = []
            #expect(throws: CameraError.self) {
                try AGSessionPresetFallback.automatic.resolve(requested) {
                    attempted.append($0)
                    return false
                }
            }
            #expect(attempted == [requested] + expected)
        }
    }

    @Test
    func customPresetSelectionHonorsOrderAndSkipsDuplicates() throws {
        var attempted: [AVCaptureSession.Preset] = []
        let policy = AGSessionPresetFallback.presets([.hd1920x1080, .vga640x480, .vga640x480, .hd1280x720])
        let preset = try policy.resolve(.hd1920x1080) {
            attempted.append($0)
            return $0 == .hd1280x720
        }
        #expect(preset == .hd1280x720)
        #expect(attempted == [.hd1920x1080, .vga640x480, .hd1280x720])
    }

    @Test
    func disabledAndCustomPoliciesDoNotUseUnlistedPresets() {
        for policy: AGSessionPresetFallback in [.disabled, .presets([]), .presets([.hd1280x720])] {
            #expect(throws: CameraError.self) {
                try policy.resolve(.hd1920x1080) { $0 == .photo }
            }
        }
        #expect(throws: CameraError.self) {
            try AGSessionPresetFallback.automatic.resolve(.hd1920x1080) { _ in false }
        }
    }

    @Test
    func photoFormatSelectionUpdatesCaptureConfiguration() throws {
        #expect(AGPhotoFormat.automatic.fileType == nil)
        #expect(AGPhotoFormat.automatic.codec == nil)
        #expect(AGPhotoFormat.jpeg.fileType == .jpg)
        #expect(AGPhotoFormat.jpeg.codec == .jpeg)
        #expect(AGPhotoFormat.heif.fileType == .heic)
        #expect(AGPhotoFormat.heif.codec == .hevc)

        let manager = AGCameraManager()
        try manager.setPhotoFormat(.heif)
        #expect(manager.photoFormat == .heif)
        #expect(manager.configuration.photoFormat == .heif)
    }

    @Test(arguments: [(UTType.jpeg, "jpg"), (UTType.heic, "heic")])
    func encodedPhotoFileExtensionMatchesImageData(type: UTType, expectedExtension: String) throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        }
        let cgImage = try #require(image.cgImage)
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, cgImage, nil)
        #expect(CGImageDestinationFinalize(destination))
        #expect(AGPhotoFormat.fileExtension(for: data as Data) == expectedExtension)
    }

    @Test
    func callbackModifierDoesNotMutateManagerDuringViewConstruction() {
        let manager = AGCameraManager()

        let view = AGCameraView(manager: manager)
            .onPhotoCapture { _ in }

        #expect(view.photoCaptureAction != nil)
        #expect(manager.onPhotoCapture == nil)
    }

    @Test
    func viewOverridesPreserveLaterManagerSettings() {
        let manager = AGCameraManager()
        let view = AGCameraView(manager: manager)
            .showDefaultControls(false)
            .defaultZoomScale(2)

        manager.configuration.videoFrameRate = 60
        manager.configuration.defaultZoomScale = 1.5

        #expect(view.configuration.videoFrameRate == 60)
        #expect(view.configuration.defaultZoomScale == 2)
        #expect(view.configuration.showDefaultControls == false)
        #expect(manager.configuration.defaultZoomScale == 1.5)
    }

    @Test
    func tapBehaviorHasOneSourceOfTruth() {
        var configuration = AGCameraConfiguration(tapToFocusBehavior: .focusOnly)
        #expect(configuration.enableTapToFocus)

        configuration.enableTapToFocus = false
        #expect(configuration.tapToFocusBehavior == .none)

        configuration.enableTapToFocus = true
        #expect(configuration.tapToFocusBehavior == .focusAndExposure)

        let manager = AGCameraManager()
        let view = AGCameraView(manager: manager)
            .tapToFocusBehavior(.focusOnly)
            .enableTapToFocus(true)
        #expect(view.configuration.tapToFocusBehavior == .focusOnly)
    }

    @Test
    func terminalPhotoResultCompletesAfterEarlyFailure() {
        let result = AGCaptureManager.resolvedPhotoResult(
            processingResult: nil,
            captureError: nil
        )
        if case .failure(let error as CameraError) = result {
            #expect(error == .operationFailed(operation: "Photo Capture", reason: "The camera finished capture without returning processed photo data. Try capturing again."))
        } else {
            Issue.record("An early photo failure must explain the missing processed data")
        }

        let photo = Data([1, 2, 3])
        let success = AGCaptureManager.resolvedPhotoResult(
            processingResult: .success(photo),
            captureError: nil
        )
        if case .success(let data) = success {
            #expect(data == photo)
        } else {
            Issue.record("Processed photo data must survive the terminal callback")
        }
    }

    @Test
    func livePhotoResultRequiresACompletedStillAndMovie() {
        let photoData = Data([1, 2, 3])
        let movieURL = URL(fileURLWithPath: "/tmp/live-photo-test.mov")
        let complete = AGCaptureManager.resolvedLivePhotoResult(
            photoResult: .success(photoData),
            movieResult: .success(movieURL)
        )
        if case .success(let capture) = complete {
            #expect(capture.photoData == photoData)
            #expect(capture.pairedVideoURL == movieURL)
        } else {
            Issue.record("A completed Live Photo must contain both resources")
        }

        let incomplete = AGCaptureManager.resolvedLivePhotoResult(
            photoResult: .success(photoData),
            movieResult: nil
        )
        if case .failure(let error as CameraError) = incomplete {
            #expect(error == .operationFailed(operation: "Live Photo Capture", reason: "The paired Live Photo video was not returned. Try capturing again or turn Live Photos off."))
        } else {
            Issue.record("A missing paired movie must fail the capture")
        }
    }

    @Test
    func loggingCanBeDisabledForOneCameraInstance() {
        let quietCamera = AGCameraManager(configuration: .init(enableLogging: false))
        let otherCamera = AGCameraManager()

        #expect(quietCamera.log.isEnabled == false)
        #expect(otherCamera.log.isEnabled)

        quietCamera.setLoggingEnabled(true)
        #expect(quietCamera.log.isEnabled)
        #expect(quietCamera.configuration.enableLogging)
        #expect(otherCamera.configuration.enableLogging)
    }

    @Test
    func invalidFrameRateFailsBeforeCameraAccess() async {
        let manager = AGCameraManager()

        do {
            try await manager.setFrameRate(fps: 0, fallback: .disabled)
            Issue.record("Zero frame rate must be rejected")
        } catch let error as CameraError {
            #expect(error == .invalidSetting(name: "Video Frame Rate", value: "0.0", requirement: "Use a finite number greater than zero."))
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }
}
