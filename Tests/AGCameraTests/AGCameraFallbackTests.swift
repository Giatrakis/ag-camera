import AVFoundation
import CoreGraphics
import Foundation
import Testing
#if canImport(AGCamera)
@testable import AGCamera
#else
@testable import ag_camera
#endif

struct AGCameraFallbackTests {
    @MainActor @Test
    func globalPolicyAppliesToEverySettingIncludingFocusAndPreset() {
        let automatic = AGCameraConfiguration()
        let strict = AGCameraConfiguration(fallback: .disabled)
        for setting in AGCameraSetting.allCases {
            #expect(automatic.fallbackPolicy(for: setting) == .automatic)
            #expect(strict.fallbackPolicy(for: setting) == .disabled)
        }
        #expect(strict.effectiveFocusModeFallback == .disabled)
        #expect(strict.effectiveSessionPresetFallback == .disabled)
    }

    @MainActor @Test
    func individualOverridesWinRegardlessOfGlobalModifierOrder() {
        let manager = AGCameraManager()
        let view = AGCameraView(manager: manager)
            .defaultExposureMode(.custom, fallback: .automatic)
            .photoFormat(.heif, fallback: .disabled)
            .sessionPreset(.hd1920x1080, fallback: .presets([.hd1280x720]))
            .defaultFocusMode(.continuousAutoFocus, fallback: .automatic)
            .fallback(.disabled)
        #expect(view.configuration.fallback == .disabled)
        #expect(view.configuration.fallbackPolicy(for: .exposureMode) == .automatic)
        #expect(view.configuration.fallbackPolicy(for: .photoFormat) == .disabled)
        #expect(view.configuration.effectiveSessionPresetFallback == .presets([.hd1280x720]))
        #expect(view.configuration.effectiveFocusModeFallback == .automatic)
        #expect(view.configuration.fallbackPolicy(for: .torch) == .disabled)
        #expect(manager.configuration.fallback == .automatic)
    }

    @MainActor @Test
    func repeatingModifierWithoutPolicyRestoresGlobalInheritance() {
        let manager = AGCameraManager()
        let view = AGCameraView(manager: manager)
            .fallback(.disabled)
            .photoFormat(.heif, fallback: .automatic)
            .photoFormat(.jpeg)
            .defaultFocusMode(.continuousAutoFocus, fallback: .automatic)
            .defaultFocusMode(.autoFocus)
        #expect(view.configuration.fallbackPolicy(for: .photoFormat) == .disabled)
        #expect(view.configuration.effectiveFocusModeFallback == .disabled)
    }

    @MainActor @Test
    func invalidInitialValuesUseUsableDefaults() throws {
        var configuration = AGCameraConfiguration(defaultZoomScale: .nan,
            maxFrontZoomFactor: -1, maxBackZoomFactor: .infinity, torchLevel: 2, videoFrameRate: 0)
        try configuration.normalizeNumericSettings(log: AGCameraLog(enabled: false))
        #expect(configuration.defaultZoomScale == 1)
        #expect(configuration.maxFrontZoomFactor == 3)
        #expect(configuration.maxBackZoomFactor == 40)
        #expect(configuration.torchLevel == 1)
        #expect(configuration.videoFrameRate == 30)
    }

    @MainActor @Test
    func strictIndividualSettingRejectsInvalidValueUnderAutomaticGlobalPolicy() {
        var configuration = AGCameraConfiguration(fallbackOverrides: [.torch: .disabled], torchLevel: 2)
        #expect(throws: CameraError.self) {
            try configuration.normalizeNumericSettings(log: AGCameraLog(enabled: false))
        }
    }

    @Test
    func numericFallbackClampsAndStrictModeRejects() throws {
        #expect(try AGCameraFallback.automatic.number(10, default: 1, range: 1...4, name: "Zoom") == 4)
        #expect(try AGCameraFallback.automatic.number(.nan, default: 1, range: 0...1, name: "Torch") == 1)
        #expect(throws: CameraError.self) {
            try AGCameraFallback.disabled.number(10, default: 1, range: 1...4, name: "Zoom")
        }
    }

    @Test
    func unsupportedFormatUsesAutomaticOnlyWhenAllowed() throws {
        let format = try AGCameraFallback.automatic.resolve(AGPhotoFormat.heif,
            alternatives: [.automatic], name: "Photo Format", isSupported: { $0 == .automatic })
        #expect(format == .automatic)
        #expect(throws: CameraError.self) {
            try AGCameraFallback.disabled.resolve(AGPhotoFormat.heif,
                alternatives: [.automatic], name: "Photo Format", isSupported: { $0 == .automatic })
        }
    }

    @Test
    func requestedValueIsRetainedWhenSupported() throws {
        let codec = try AGCameraFallback.automatic.resolve(AVVideoCodecType.hevc,
            alternatives: [.h264], name: "Video Codec", isSupported: { _ in true })
        #expect(codec == .hevc)
    }

    @Test
    func frameRateFallsBackToClosestSupportedEndpointIncludingFractionalRates() throws {
        #expect(try AGCameraFallback.automatic.frameRate(60, ranges: [24...29.97]) == 29.97)
        #expect(try AGCameraFallback.automatic.frameRate(10, ranges: [24...30]) == 24)
        #expect(try AGCameraFallback.automatic.frameRate(48, ranges: [24...30, 60...120]) == 60)
        #expect(try AGCameraFallback.automatic.frameRate(45, ranges: [24...30, 60...120]) == 30)
        #expect(try AGCameraFallback.automatic.frameRate(0, ranges: [24...60]) == 30)
        #expect(try AGCameraFallback.disabled.frameRate(25, ranges: [24...30]) == 25)
    }

    @Test
    func frameRateCannotSucceedWithoutAnySupportedRange() {
        #expect(throws: CameraError.self) { try AGCameraFallback.automatic.frameRate(30, ranges: []) }
        #expect(throws: CameraError.self) { try AGCameraFallback.disabled.frameRate(60, ranges: [24...30]) }
    }

    @Test
    func pointFallbackUsesNormalizedCoordinates() throws {
        let point = try AGCameraFallback.automatic.point(CGPoint(x: -1, y: CGFloat.infinity), name: "Focus Point")
        #expect(point == CGPoint(x: 0, y: 0.5))
        #expect(throws: CameraError.self) {
            try AGCameraFallback.disabled.point(CGPoint(x: -1, y: 2), name: "Exposure Point")
        }
    }

    @Test
    func corruptPhotosStillFailWithAutomaticCropFallback() {
        #expect(throws: CameraError.self) {
            try AGPhotoAspectProcessor.crop(Data([1, 2, 3]), to: .square, fallback: .automatic)
        }
    }
}
