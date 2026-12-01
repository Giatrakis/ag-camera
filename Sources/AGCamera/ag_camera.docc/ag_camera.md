# ``AGCamera``

Add a SwiftUI camera view or build custom controls around an observable camera manager.

## Overview

Create an ``AGCameraManager`` and pass it to ``AGCameraView``. The view displays a camera preview, manages its session while visible, and can display built-in capture controls. Set initial behavior with ``AGCameraConfiguration`` or view modifiers. Clients can hide the built-in controls and add their own SwiftUI controls without creating a UIKit preview.

The host app must provide `NSCameraUsageDescription` for preview and capture. Video recording always includes audio and requires `NSMicrophoneUsageDescription`; recording fails if microphone access is denied or audio input setup fails. Saving to Photos requires `NSPhotoLibraryAddUsageDescription`. These descriptions belong to the host app, not the package. Camera capture requires a physical iOS device.

## Start with the view

```swift
import AGCamera
import SwiftUI

struct CameraScreen: View {
    @State private var camera = AGCameraManager()
    @State private var capturedImage: UIImage?
    @State private var recordingURL: URL?

    var body: some View {
        AGCameraView(manager: camera)
            .onPhotoCapture { capturedImage = $0 }
            .onVideoStopped { recordingURL = $0 }
    }
}
```

The view requests camera permission by default, then configures and starts the session. It stops the session when removed. Captures are returned to the caller; the SDK does not save them automatically. A completed movie is stored at a temporary URL, so the host app must move or save it for long-term retention.

For custom controls, apply `.showDefaultControls(false)`, place SwiftUI buttons above the view, and call the manager's photo, recording, and switching methods. No UIKit code is required in the host app.

The built-in controls include flash and Live Photo toggles with status labels, a centered Photo/Video mode selector, capture and rotate buttons, and a recent-capture preview. The six-dot control opens a draggable Flash, Live, and Aspect sheet; `.onMoreControlsTap` replaces that action. The `ƒ` control uses `.onStyleControlsTap` for a host-provided action. Use `.onGalleryTap` to replace the recent-capture action with a host app gallery.

## Configure and control

Use ``AGCameraConfiguration`` to supply settings when constructing a manager. The view's fluent modifiers are initial-only overrides applied before the first session setup. The manager remains the source of truth for live setting changes; changing modifiers while the view is mounted does not reconfigure an active session. Methods that cannot apply a requested camera setting throw ``CameraError``; handle these errors in custom controls.

`capturePhoto()` returns encoded image data. Use ``AGPhotoFormat`` in the configuration, `.photoFormat(_:)` on the view, or `setPhotoFormat(_:)` on the manager to select JPEG or HEIF. The default `.automatic` preserves AVFoundation's choice. The active camera's `supportedPhotoFormats` lists available options. `startVideoRecording()` returns the temporary recording URL when recording begins, and `stopVideoRecording()` returns the completed movie URL. Video methods are asynchronous. `setSessionPreset(_:fallback:)` is asynchronous and falls back by default, throwing when no supported candidate exists or strict selection rejects the request. Use automatic fallback with `.sessionPreset(.hd1920x1080, fallback: .automatic)` on the view or `try await camera.setSessionPreset(.hd1920x1080, fallback: .automatic)`. Fallback defaults to `.automatic`; pass `.disabled` to require the requested preset. `.automatic` tries lower video resolutions before adaptive quality presets and `.photo`. Use `.presets([.hd1280x720, .vga640x480])` to supply ordered alternatives. Read `currentSessionPreset` for the applied preset.

Use ``AGPhotoAspectRatio`` in the configuration, `.photoAspectRatio(_:)` on the view, or `setPhotoAspectRatio(_:)` on the manager to choose 4:3, 16:9, or 1:1. The ratio crops the preview and encoded still image. Live Photo stills are cropped; their paired movies keep the camera's original dimensions.

After session setup, `AGCameraManager.capabilities` reports the active camera's supported controls, photo formats, and session presets. `isPhotoCaptureReady` combines the photo output's capture readiness with session and Live Photo state for custom shutter controls.

When using ``AGCameraManager`` without ``AGCameraView``, request camera permission first, then call `setupSession()` and `startSession()`. Call `stopSession()` when capture is no longer needed. The start and stop methods queue work; observe `isSessionRunning` for their resulting state.


Focus mode fallback defaults to `.automatic`: preserve the requested mode when supported, otherwise try continuous autofocus, autofocus, then locked focus. If none are settable, leave the camera’s existing focus unchanged. Setup and camera switches use `AGCameraConfiguration.focusModeFallback`. `.defaultFocusMode(.continuousAutoFocus, fallback: .disabled)` and `setFocusMode(_:fallback:)` allow strict selection. Fallback does not create focus-point support. Exposure settings also choose supported alternatives by default.

The global fallback policy defaults to `.automatic`. Use `.fallback(.disabled)` on the view or `AGCameraConfiguration(fallback: .disabled)` for strict behavior, and per-setting `fallback:` arguments or `fallbackOverrides` for exceptions. Automatic selection covers camera position, exposure, zoom, torch/flash, photo format and quality, aspect cropping, Live Photo availability, video frame rate/codec, stabilization, and mirroring. Presentation-only options apply directly. Permission failures, missing required hardware/audio, and unusable capture results remain errors.

Built-in error alerts use ``CameraError/title`` and the error's localized description. Specific errors identify rejected settings, preset fallback attempts, capture or recording failures, and the permission needed. System failures retain their localized explanation. Existing generic error cases remain available; clients switching over errors should also handle the new specific cases.

## Integration and recording

Use `appliedSettings` for effective device configuration and `.onFallback` to observe substitutions independently of console logging. `.errorPresentation(.callbackOnly)` lets the host app own error UI. Recording audio supports `.required` (the compatibility default), `.optional`, and `.disabled`.

Unified `AGCaptureResult` APIs provide file URLs, MIME type, size, and metadata. The host app owns those files: call `persist(to:)` for an independent durable copy and `removeFiles()` for cleanup. `.onCapture` opts existing photo capture paths into file-result delivery without changing their return types.

`AGRecordingLimits` adds duration and byte stop thresholds; buffered writes and encoding boundaries can exceed them. `recordingProgress` exposes media duration, bytes, and optional limit fractions. `.onRecordingCompletion` distinguishes user stops, duration/file-size stops, cancellation, and failure. Stop requests share finalization; cancellation discards unfinished output and is rejected after finalization begins.

## Topics

### Camera UI

- ``AGCameraView``
- ``AGCameraConfiguration``
- ``AGPhotoFormat``
- ``AGPhotoAspectRatio``

### Camera control and permissions

- ``AGCameraManager``
- ``AGPermissionManager``
- ``CameraError``

### Integration and results

- ``AGCameraAppliedSettings``
- ``AGCameraFallbackEvent``
- ``AGCameraErrorPresentation``
- ``AGCaptureResult``
- ``AGCaptureMetadata``

### Recording policies

- ``AGRecordingAudioPolicy``
- ``AGRecordingLimits``
- ``AGRecordingProgress``
- ``AGRecordingCompletion``
- ``AGRecordingStopReason``
