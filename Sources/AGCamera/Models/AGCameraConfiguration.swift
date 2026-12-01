import SwiftUI
import AVFoundation

@MainActor
public struct AGCameraConfiguration {
    public var errorPresentation: AGCameraErrorPresentation
    public var recordingAudio: AGRecordingAudioPolicy
    public var recordingLimits: AGRecordingLimits
    public var fallback: AGCameraFallback
    public var fallbackOverrides: [AGCameraSetting: AGCameraFallback]

    public func fallbackPolicy(for setting: AGCameraSetting) -> AGCameraFallback {
        fallbackOverrides[setting] ?? fallback
    }

    var effectiveFocusModeFallback: AGCameraFallback {
        fallbackPolicy(for: .focusMode) == .disabled ? .disabled : focusModeFallback
    }

    var effectiveSessionPresetFallback: AGSessionPresetFallback {
        fallbackPolicy(for: .sessionPreset) == .disabled ? .disabled : sessionPresetFallback
    }

    public var handlePermissions: Bool
    public var showDefaultControls: Bool
    public var enableTapToFocus: Bool {
        get { tapToFocusBehavior != .none }
        set {
            tapToFocusBehavior = newValue
                ? (tapToFocusBehavior == .none ? .focusAndExposure : tapToFocusBehavior)
                : .none
        }
    }
    public var tapToFocusBehavior: AGTapToFocusBehavior
    public var grid: AGCameraGrid
    public var videoGravity: AVLayerVideoGravity
    public var focusIndicator: AnyView
    public var defaultCameraPosition: AVCaptureDevice.Position
    public var defaultFlashMode: AVCaptureDevice.FlashMode
    public var defaultZoomScale: CGFloat
    public var maxFrontZoomFactor: CGFloat
    public var maxBackZoomFactor: CGFloat
    public var mirrorFrontCamera: Bool
    public var torchLevel: Float
    public var focusModeFallback: AGCameraFallback
    public var defaultFocusMode: AVCaptureDevice.FocusMode
    public var defaultExposureMode: AVCaptureDevice.ExposureMode
    public var photoQualityPrioritization: AVCapturePhotoOutput.QualityPrioritization
    public var photoFormat: AGPhotoFormat
    public var photoAspectRatio: AGPhotoAspectRatio
    public var livePhotoMode: AGLivePhotoMode
    public var sessionPreset: AVCaptureSession.Preset
    public var sessionPresetFallback: AGSessionPresetFallback
    public var videoFrameRate: Int32
    public var videoCodec: AVVideoCodecType?
    public var enableLogging: Bool

    public init(
        errorPresentation: AGCameraErrorPresentation = .alert,
        recordingAudio: AGRecordingAudioPolicy = .required,
        recordingLimits: AGRecordingLimits = .init(),
        fallback: AGCameraFallback = .automatic,
        fallbackOverrides: [AGCameraSetting: AGCameraFallback] = [:],
        handlePermissions: Bool = true,
        showDefaultControls: Bool = true,
        enableTapToFocus: Bool = true,
        tapToFocusBehavior: AGTapToFocusBehavior = .focusAndExposure,
        grid: AGCameraGrid = .none,
        videoGravity: AVLayerVideoGravity = .resizeAspectFill,
        focusIndicator: some View = AGFocusIndicatorView(),
        defaultCameraPosition: AVCaptureDevice.Position = .back,
        defaultFlashMode: AVCaptureDevice.FlashMode = .off,
        defaultZoomScale: CGFloat = 1.0,
        maxFrontZoomFactor: CGFloat = 3.0,
        maxBackZoomFactor: CGFloat = 40.0,
        mirrorFrontCamera: Bool = true,
        torchLevel: Float = 1.0,
        defaultFocusMode: AVCaptureDevice.FocusMode = .continuousAutoFocus,
        focusModeFallback: AGCameraFallback = .automatic,
        defaultExposureMode: AVCaptureDevice.ExposureMode = .continuousAutoExposure,
        photoQualityPrioritization: AVCapturePhotoOutput.QualityPrioritization = .quality,
        photoFormat: AGPhotoFormat = .automatic,
        photoAspectRatio: AGPhotoAspectRatio = .fourThree,
        livePhotoMode: AGLivePhotoMode = .off,
        sessionPreset: AVCaptureSession.Preset = .photo,
        sessionPresetFallback: AGSessionPresetFallback = .automatic,
        videoFrameRate: Int32 = 30,
        videoCodec: AVVideoCodecType? = nil,
        enableLogging: Bool = true
    ) {
        self.errorPresentation = errorPresentation
        self.recordingAudio = recordingAudio
        self.recordingLimits = recordingLimits
        self.fallback = fallback
        self.fallbackOverrides = fallbackOverrides
        self.handlePermissions = handlePermissions
        self.showDefaultControls = showDefaultControls
        self.tapToFocusBehavior = enableTapToFocus ? tapToFocusBehavior : .none
        self.grid = grid
        self.videoGravity = videoGravity
        self.focusIndicator = AnyView(focusIndicator)
        self.defaultCameraPosition = defaultCameraPosition
        self.defaultFlashMode = defaultFlashMode
        self.defaultZoomScale = defaultZoomScale
        self.maxFrontZoomFactor = maxFrontZoomFactor
        self.maxBackZoomFactor = maxBackZoomFactor
        self.mirrorFrontCamera = mirrorFrontCamera
        self.torchLevel = torchLevel
        self.defaultFocusMode = defaultFocusMode
        self.focusModeFallback = focusModeFallback
        self.defaultExposureMode = defaultExposureMode
        self.photoQualityPrioritization = photoQualityPrioritization
        self.photoFormat = photoFormat
        self.photoAspectRatio = photoAspectRatio
        self.livePhotoMode = livePhotoMode
        self.sessionPreset = sessionPreset
        self.sessionPresetFallback = sessionPresetFallback
        self.videoFrameRate = videoFrameRate
        self.videoCodec = videoCodec
        self.enableLogging = enableLogging
    }

    func normalizedDefaults(log: AGCameraLog) throws -> AGCameraConfiguration {
        var defaults = self
        try defaults.normalizeNumericSettings(log: log)
        return defaults
    }

    mutating func normalizeNumericSettings(log: AGCameraLog) throws {
        photoQualityPrioritization = try fallbackPolicy(for: .photoQuality).resolve(photoQualityPrioritization, alternatives: [.balanced, .speed], name: "Photo Quality", isSupported: { [.quality, .balanced, .speed].contains($0) }, log: log)
        maxFrontZoomFactor = CGFloat(try fallbackPolicy(for: .maxFrontZoom).positive(Double(maxFrontZoomFactor), default: 3, name: "Maximum Front Zoom", log: log))
        maxBackZoomFactor = CGFloat(try fallbackPolicy(for: .maxBackZoom).positive(Double(maxBackZoomFactor), default: 40, name: "Maximum Back Zoom", log: log))
        defaultZoomScale = CGFloat(try fallbackPolicy(for: .zoom).positive(Double(defaultZoomScale), default: 1, name: "Default Zoom", log: log))
        torchLevel = Float(try fallbackPolicy(for: .torch).number(Double(torchLevel), default: 1, range: 0...1, name: "Torch Level", log: log))
        videoFrameRate = Int32(try fallbackPolicy(for: .frameRate).positive(Double(videoFrameRate), default: 30, name: "Video Frame Rate", log: log))
    }

    public static let `default` = AGCameraConfiguration()
}
