import SwiftUI
import AVFoundation

extension AGCameraView {
    private func overriding<Value>(_ keyPath: WritableKeyPath<AGCameraConfiguration, Value>, with value: Value) -> Self {
        var view = self
        view.configurationOverrides.append { $0[keyPath: keyPath] = value }
        return view
    }

    /// Default policy for every fallible setting; individual overrides take precedence.
    public func fallback(_ policy: AGCameraFallback) -> Self {
        overriding(\.fallback, with: policy)
    }

    private func setting<Value>(_ keyPath: WritableKeyPath<AGCameraConfiguration, Value>, value: Value, setting: AGCameraSetting, fallback: AGCameraFallback?) -> Self {
        var view = overriding(keyPath, with: value)
        view.configurationOverrides.append { $0.fallbackOverrides[setting] = fallback }
        return view
    }

    public func errorPresentation(_ presentation: AGCameraErrorPresentation) -> Self {
        overriding(\.errorPresentation, with: presentation)
    }

    public func recordingAudio(_ policy: AGRecordingAudioPolicy) -> Self {
        overriding(\.recordingAudio, with: policy)
    }

    public func recordingLimits(_ limits: AGRecordingLimits) -> Self {
        overriding(\.recordingLimits, with: limits)
    }

    public func onFallback(_ action: @escaping (AGCameraFallbackEvent) -> Void) -> Self {
        var view = self; view.fallbackAction = action; return view
    }

    public func onCapture(_ action: @escaping (AGCaptureResult) -> Void) -> Self {
        var view = self; view.captureResultAction = action; return view
    }

    public func onRecordingCompletion(_ action: @escaping (AGRecordingCompletion) -> Void) -> Self {
        var view = self; view.recordingCompletionAction = action; return view
    }

    public func onPhotoCapture(_ action: @escaping (UIImage) -> Void) -> Self {
        var view = self
        view.photoCaptureAction = action
        return view
    }

    public func onLivePhotoCapture(_ action: @escaping (AGLivePhotoCapture) -> Void) -> Self {
        var view = self
        view.livePhotoCaptureAction = action
        return view
    }

    public func onVideoStarted(_ action: @escaping (URL) -> Void) -> Self {
        var view = self
        view.videoStartedAction = action
        return view
    }

    public func onVideoStopped(_ action: @escaping (URL) -> Void) -> Self {
        var view = self
        view.videoStoppedAction = action
        return view
    }

    public func onCameraPositionChanged(_ action: @escaping (AVCaptureDevice.Position) -> Void) -> Self {
        var view = self
        view.cameraPositionChangedAction = action
        return view
    }

    public func onZoomChanged(_ action: @escaping (CGFloat) -> Void) -> Self {
        var view = self
        view.zoomChangedAction = action
        return view
    }

    public func onFlashModeChanged(_ action: @escaping (AVCaptureDevice.FlashMode) -> Void) -> Self {
        var view = self
        view.flashModeChangedAction = action
        return view
    }

    public func onError(_ action: @escaping (CameraError) -> Void) -> Self {
        var view = self
        view.errorAction = action
        return view
    }

    public func onGalleryTap(_ action: @escaping () -> Void) -> Self {
        var view = self
        view.galleryAction = action
        return view
    }

    public func galleryThumbnail(_ image: UIImage?) -> Self {
        var view = self
        view.galleryThumbnail = image
        return view
    }

    public func onStyleControlsTap(_ action: @escaping () -> Void) -> Self {
        var view = self
        view.styleControlsAction = action
        return view
    }

    public func onMoreControlsTap(_ action: @escaping () -> Void) -> Self {
        var view = self
        view.moreControlsAction = action
        return view
    }

    public func handlePermissions(_ enabled: Bool) -> Self {
        overriding(\.handlePermissions, with: enabled)
    }

    public func showDefaultControls(_ show: Bool) -> Self {
        overriding(\.showDefaultControls, with: show)
    }

    public func enableTapToFocus(_ enabled: Bool, fallback: AGCameraFallback? = nil) -> Self {
        if !enabled { return tapToFocusBehavior(.none, fallback: fallback) }
        let behavior = configuration.tapToFocusBehavior
        return tapToFocusBehavior(behavior == .none ? .focusAndExposure : behavior, fallback: fallback)
    }

    public func tapToFocusBehavior(_ behavior: AGTapToFocusBehavior, fallback: AGCameraFallback? = nil) -> Self {
        setting(\.tapToFocusBehavior, value: behavior, setting: .focusPoint, fallback: fallback)
            .setting(\.tapToFocusBehavior, value: behavior, setting: .exposurePoint, fallback: fallback)
    }

    public func grid(_ grid: AGCameraGrid) -> Self {
        overriding(\.grid, with: grid)
    }

    public func videoGravity(_ gravity: AVLayerVideoGravity) -> Self {
        overriding(\.videoGravity, with: gravity)
    }

    public func defaultCameraPosition(_ position: AVCaptureDevice.Position, fallback: AGCameraFallback? = nil) -> Self {
        setting(\.defaultCameraPosition, value: position, setting: .cameraPosition, fallback: fallback)
    }

    public func defaultFlashMode(_ mode: AVCaptureDevice.FlashMode, fallback: AGCameraFallback? = nil) -> Self {
        setting(\.defaultFlashMode, value: mode, setting: .flash, fallback: fallback)
    }

    public func defaultZoomScale(_ scale: CGFloat, fallback: AGCameraFallback? = nil) -> Self {
        setting(\.defaultZoomScale, value: scale, setting: .zoom, fallback: fallback)
    }

    public func maxFrontZoomFactor(_ factor: CGFloat, fallback: AGCameraFallback? = nil) -> Self {
        setting(\.maxFrontZoomFactor, value: factor, setting: .maxFrontZoom, fallback: fallback)
    }

    public func maxBackZoomFactor(_ factor: CGFloat, fallback: AGCameraFallback? = nil) -> Self {
        setting(\.maxBackZoomFactor, value: factor, setting: .maxBackZoom, fallback: fallback)
    }

    public func mirrorFrontCamera(_ enabled: Bool, fallback: AGCameraFallback? = nil) -> Self {
        setting(\.mirrorFrontCamera, value: enabled, setting: .mirroring, fallback: fallback)
    }

    public func torchLevel(_ level: Float, fallback: AGCameraFallback? = nil) -> Self {
        setting(\.torchLevel, value: level, setting: .torch, fallback: fallback)
    }

    /// Prefer the requested focus mode, falling back to a supported mode by default.
    public func defaultFocusMode(_ mode: AVCaptureDevice.FocusMode, fallback: AGFocusModeFallback? = nil) -> Self {
        setting(\.defaultFocusMode, value: mode, setting: .focusMode,
                fallback: fallback.map { $0 == .disabled ? .disabled : .automatic })
            .overriding(\.focusModeFallback, with: fallback ?? .automatic)
    }

    public func defaultExposureMode(_ mode: AVCaptureDevice.ExposureMode, fallback: AGCameraFallback? = nil) -> Self {
        setting(\.defaultExposureMode, value: mode, setting: .exposureMode, fallback: fallback)
    }

    public func photoQuality(_ prioritization: AVCapturePhotoOutput.QualityPrioritization, fallback: AGCameraFallback? = nil) -> Self {
        setting(\.photoQualityPrioritization, value: prioritization, setting: .photoQuality, fallback: fallback)
    }

    public func photoFormat(_ format: AGPhotoFormat, fallback: AGCameraFallback? = nil) -> Self {
        setting(\.photoFormat, value: format, setting: .photoFormat, fallback: fallback)
    }

    public func photoAspectRatio(_ ratio: AGPhotoAspectRatio, fallback: AGCameraFallback? = nil) -> Self {
        setting(\.photoAspectRatio, value: ratio, setting: .photoAspectRatio, fallback: fallback)
    }

    public func livePhotoMode(_ mode: AGLivePhotoMode, fallback: AGCameraFallback? = nil) -> Self {
        setting(\.livePhotoMode, value: mode, setting: .livePhoto, fallback: fallback)
    }

    /// Prefer `preset`; optionally use the first supported preset if it is unavailable.
    public func sessionPreset(_ preset: AVCaptureSession.Preset, fallback: AGSessionPresetFallback? = nil) -> Self {
        setting(\.sessionPreset, value: preset, setting: .sessionPreset,
                fallback: fallback.map { $0 == .disabled ? .disabled : .automatic })
            .overriding(\.sessionPresetFallback, with: fallback ?? .automatic)
    }

    public func videoFrameRate(_ fps: Int32, fallback: AGCameraFallback? = nil) -> Self {
        setting(\.videoFrameRate, value: fps, setting: .frameRate, fallback: fallback)
    }

    public func videoCodec(_ codec: AVVideoCodecType?, fallback: AGCameraFallback? = nil) -> Self {
        setting(\.videoCodec, value: codec, setting: .videoCodec, fallback: fallback)
    }

    public func enableLogging(_ enabled: Bool) -> Self {
        overriding(\.enableLogging, with: enabled)
    }

    public func exposureBias(_ value: Binding<Float>) -> Self {
        var view = self
        view.exposureBiasBinding = value
        return view
    }

    public func focusIndicator<V: View>(_ indicator: V) -> Self {
        overriding(\.focusIndicator, with: AnyView(indicator))
    }
}
