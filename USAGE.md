# AGCamera usage

AGCamera is a SwiftUI package for iOS 18 and later. The current SDK exposes `AGCameraView` for a ready-to-use camera screen and `AGCameraManager` for custom controls. Camera capture must be tested on a physical iOS device.

## Installation and privacy descriptions

Add this repository as a Swift package dependency in Xcode, then link the `AGCamera` product to the host app. The package uses Swift 5 language mode and a Swift 6.0 or newer toolchain.

The host app must define `NSCameraUsageDescription` for preview and capture. Video defaults to required audio. Define `NSMicrophoneUsageDescription` for required/optional video audio or Live Photos; disabled video audio does not request microphone access. Define `NSPhotoLibraryAddUsageDescription` when saving media to Photos. These keys belong in the host app's Info.plist, not in the Swift package.

## Recommended integration path

Start with the three complete, public-only examples in [Examples/Integration](Examples/Integration/README.md).
Use `.onCapture` / `AGCaptureResult` for uploads and persistence, and let the host app own
file cleanup. Read [API_CONTRACT.md](Documentation/API_CONTRACT.md) for shared fallback policy,
requested/applied settings, throwing versus compatibility setters, and allowed mutation timing.

The convenience APIs below remain available for image/Data/URL consumers; they are not removed.

## Image and URL convenience integration

```swift
import AGCamera
import SwiftUI

struct CameraScreen: View {
    @State private var camera = AGCameraManager()
    @State private var capturedImage: UIImage?
    @State private var recordingURL: URL?
    @State private var errorMessage: String?

    var body: some View {
        AGCameraView(manager: camera)
            .onPhotoCapture { capturedImage = $0 }
            .onVideoStopped { recordingURL = $0 }
            .onError { errorMessage = $0.localizedDescription }
    }
}
```

`AGCameraView` requests camera permission by default, configures the capture session, starts it while the view is visible, and stops it when the view disappears. It does not automatically save captures to Photos. The URL returned for a video is in the temporary directory; move it or save it before relying on long-term retention.

The built-in controller shows flash and Live Photo controls at the top. Tapping either cycles through its modes and briefly shows the selected state. The bottom controls contain zoom, the photo/video shutter, a recent-capture button, a centered Photo/Video selector, and camera rotation. The recent-capture button previews the most recent result kept by this view; it does not read the device's Photos library. Set `.onGalleryTap { ... }` to open a host app gallery and `.galleryThumbnail(image)` to show the host's latest media thumbnail. The six-dot button opens a draggable sheet with working Flash, Live, and Aspect controls; the remaining grid items indicate planned controls and are disabled. `.onMoreControlsTap { ... }` replaces the built-in sheet action. The `ƒ` button becomes interactive when `.onStyleControlsTap { ... }` is supplied. Portrait is shown in the mode strip but unavailable until the SDK has a Portrait capture pipeline.

`camera.capabilities` is `nil` until a session is configured. Its snapshot describes the active camera's flash, torch, Live Photo, focus, exposure, manual-control support, photo formats, codecs and file types, and session presets. It refreshes after camera switches and relevant session changes. `supportedPhotoFormats` contains the JPEG and HEIF options available for the active camera and session. It reports hardware and current session support; permission-dependent Live Photo availability remains `camera.isLivePhotoAvailable`.

`camera.photoCaptureReadiness` exposes AVFoundation's current readiness state. `camera.isPhotoCaptureReady` also checks session visibility, camera switching, and Live Photo availability when mode is On. Use it to disable a custom shutter; the built-in shutter already uses it. Readiness can briefly change during capture and processing.

```swift
Button("Capture") {
    Task { _ = try await camera.captureSelectedPhoto() }
}
.disabled(!camera.isPhotoCaptureReady)
```

The demo app has a settings button above the preview. It exposes grid, tap behavior, mirroring, zoom, focus and exposure defaults, photo quality and format, Live Photo mode, session preset, video frame rate and codec, torch power, and logging. Tap **Apply** to create a new camera manager and session with those initial settings. The torch button beside Settings tests the chosen power level.

Initial options can be supplied when creating the manager:

```swift
let configuration = AGCameraConfiguration(
    showDefaultControls: false,
    defaultCameraPosition: .back,
    defaultFlashMode: .off,
    defaultZoomScale: 1.5,
    maxFrontZoomFactor: 3,
    maxBackZoomFactor: 8,
    mirrorFrontCamera: true,
    torchLevel: 0.5,
    defaultFocusMode: .continuousAutoFocus,
    defaultExposureMode: .continuousAutoExposure,
    photoQualityPrioritization: .balanced,
    photoFormat: .heif,
    livePhotoMode: .auto,
    sessionPreset: .hd1920x1080,
    videoFrameRate: 30,
    videoCodec: .hevc,
    enableLogging: false
)
let camera = AGCameraManager(configuration: configuration)
```

The view also exposes fluent modifiers for these settings, plus `.tapToFocusBehavior(.focusOnly)`, `.grid(.rule3x3)`, and `.livePhotoMode(.auto)`. Tap behavior is `.none`, `.focusOnly`, or `.focusAndExposure`; `.enableTapToFocus(false)` disables taps. With `.focusAndExposure`, tapping the preview shows a sun beside the focus indicator. Drag up or down on the preview while it is visible to brighten or darken the image. Tapping a new point resets the adjustment to neutral 0 EV. The adjustment is exposure target bias, clamped to the selected camera's supported EV range. Grid options are `.none`, `.rule3x3`, and `.square4x4`. Configuration modifiers are initial-only overrides applied before the first session setup; they are not a way to reconfigure an active session. `.exposureBias(_:)` is a live binding modifier for custom controls. Unmodified options continue to use the manager's latest configuration at setup time. Use manager methods for other live changes. To manage camera permission yourself, use `.handlePermissions(false)` and authorize through `camera.permissionManager` first.

Photo quality accepts `.speed`, `.balanced`, or `.quality`. Photo format accepts `.automatic` (the default), `.jpeg`, or `.heif`. The active camera and session must support the selected file type and codec; check `camera.capabilities?.supportedPhotoFormats`. An unsupported photo format reports `CameraError.unsupportedPhotoFormat` at setup, on a live `setPhotoFormat(_:)` call, or at capture after a camera switch. The selected format also applies to the still resource of Live Photos. Use `.photoFormat(.heif)` on `AGCameraView` for an initial selection, or `try camera.setPhotoFormat(.heif)` to change it while running. The session preset accepts any `AVCaptureSession.Preset` supported by the current camera, including `.photo`, `.high`, `.hd1920x1080`, and `.hd4K3840x2160`. Frame rate is an integer such as 24, 30, or 60 fps; the selected camera format must support it. For video codec, use `.h264`, `.hevc`, or `nil` to leave the system default. Recordings use a `.mov` container regardless of codec. Unsupported preset, frame rate, or codec selections report `CameraError.invalidConfiguration` when applied.

Photo aspect defaults to 4:3. Set `.photoAspectRatio(.sixteenNine)` on the view for an initial choice or call `camera.setPhotoAspectRatio(.square)` while running. The built-in Aspect panel offers 4:3, 16:9, and 1:1. The selected ratio crops the preview and encoded still photo from the center. Video recordings retain their configured video dimensions. The still resource of a Live Photo is also cropped; its paired movie retains the camera's original dimensions.

The front camera is mirrored by default in the preview and captured media. Set `mirrorFrontCamera: false` to turn that off. Zoom caps are in the displayed zoom scale and are also limited by hardware support. Torch level is from `0` (off) to `1` (full power); automatic fallback clamps the level and keeps unavailable torches off. Logging is enabled by default and can be disabled per camera manager.

## Permissions

Camera access is required for preview and capture. The view requests it during setup when permission handling is enabled. Starting any video recording or enabling Live Photos requests microphone access. Live Photo On fails without microphone access; Auto falls back to a still photo. Still photo capture remains available without microphone access. Saving media requests photo library add access when needed; denial prevents saving to Photos but does not prevent capture.

```swift
let camera = AGCameraManager()
let cameraGranted = await camera.permissionManager.requestCameraPermission()
let microphoneGranted = await camera.permissionManager.requestMicrophonePermission()
let libraryGranted = await camera.permissionManager.requestPhotoLibraryPermission()
```

`AGPermissionManager.requestAllPermissions()` is available when an app intentionally needs all three permissions, but it is not a prerequisite for photo capture.

## Custom controls

Hide the built-in controls and place app-specific controls above `AGCameraView`. The view continues to own preview and session lifecycle.

```swift
import AGCamera
import SwiftUI

struct CustomCameraScreen: View {
    @State private var camera = AGCameraManager()
    @State private var errorMessage: String?

    var body: some View {
        ZStack(alignment: .bottom) {
            AGCameraView(manager: camera)
                .showDefaultControls(false)

            HStack {
                Button("Capture") {
                    Task {
                        do {
                            _ = try await camera.capturePhoto()
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                }

                Button(camera.isRecording ? "Stop" : "Record") {
                    Task {
                        do {
                            if camera.isRecording {
                                _ = try await camera.stopVideoRecording()
                            } else {
                                _ = try await camera.startVideoRecording()
                            }
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                }

                Button("Switch") {
                    Task {
                        do {
                            try await camera.switchCamera()
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                }
            }
            .padding()
        }
    }
}
```

`AGCameraPreview` is an implementation detail and is not part of the public package API. Use `AGCameraView` when building a custom camera screen.

For a custom exposure slider, pass its binding to the camera view. The slider value is applied after camera setup, clamped to the device's EV range, and updated when a preview tap resets exposure or the camera changes.

```swift
@State private var camera = AGCameraManager()
@State private var exposureBias: Float = 0

var body: some View {
    VStack {
        AGCameraView(manager: camera)
            .showDefaultControls(false)
            .exposureBias($exposureBias)

        Slider("Exposure", value: $exposureBias, in: exposureRange)
            .disabled(!camera.isSessionRunning || camera.maxExposureBias <= camera.minExposureBias)
    }
}

private var exposureRange: ClosedRange<Float> {
    camera.maxExposureBias > camera.minExposureBias
        ? camera.minExposureBias...camera.maxExposureBias
        : 0...1
}
```

## Custom video processing

Configure an `AVCaptureVideoDataOutput` and its sample buffer delegate before calling `camera.addVideoDataOutput(output)`. Wait until `camera.isSessionConfigured` is true, then await the throwing method. The SDK attaches the output on its session queue; it reports `CameraError.setupFailed` if the session is not configured or cannot accept the output. Keep the output and delegate alive while processing frames.

## Capture results and saving

Photo orientation follows the device's physical orientation at shutter time, including in an app
whose interface is locked to portrait. Landscape captures stay landscape; portrait captures stay
portrait. Processing applies EXIF rotation/mirroring to the pixels before delivering `UIImage`,
encoded `Data`, or an `AGCaptureResult` file, so an upload receiver does not have to infer rotation
from EXIF. The still resource of a Live Photo follows the same processing path. Aspect crops use
the oriented dimensions; a square selection remains square. Display with `.scaledToFit()` and
upload the returned bytes/file directly; do not rotate again based on the interface orientation.
If automatic processing fallback returns the original photo after a crop/encoder failure, its
original EXIF orientation is retained and `onFallback` reports that substitution.

`capturePhoto()` always returns encoded still-image `Data` in the selected photo format. `AGPhotoFormat.fileExtension(for:)` reads the actual encoded type from those bytes, including when the format is automatic. `captureSelectedPhoto()` uses the current Live Photo mode and returns `.still(Data)` or `.live(AGLivePhotoCapture)`. `captureLivePhoto()` explicitly returns a still image and paired movie when the mode is On or Auto and Live capture is available. `AGLivePhotoCapture.photoFileExtension` identifies the still resource type for file-based previews. `startVideoRecording()` returns the temporary movie URL after recording starts. `stopVideoRecording()` returns the completed movie URL. These capture methods are asynchronous and throwing.

```swift
let photoData = try await camera.capturePhoto()

try await camera.setLivePhotoMode(.on)
let liveCapture = try await camera.captureLivePhoto()
try await camera.saveLivePhotoToLibrary(liveCapture)

let recordingURL = try await camera.startVideoRecording()
let completedURL = try await camera.stopVideoRecording()

try await camera.savePhotoToLibrary(photoData)
try await camera.saveVideoToLibrary(url: completedURL)
```

The start URL and completed URL refer to the recording file. `saveVideoToLibrary(url:)` removes the temporary file after a successful save. The manager does not save photos or videos automatically.

Live Photo mode defaults to Off. The built-in photo button uses Off, On, or Auto. Auto tries a Live Photo when the current device, format, microphone authorization, and session support it; otherwise it captures a still photo. AVFoundation does not expose the system Camera app's Auto decision, so the SDK's Auto policy is support-based rather than scene-based. `setLivePhotoMode(_:)` changes mode while the view is running; first-time activation may briefly reconfigure the preview. `isLivePhotoSupported` and `isLivePhotoAvailable` describe the active camera. `.onLivePhotoCapture` delivers paired results, and `AGLivePhotoView(capture:)` displays them with the system Live Photo interaction. A Live Photo result owns a temporary paired movie; save it, move it, or remove it when no longer needed.

Video and audio sample outputs and the microphone input are prepared when recording first starts, so the first recording can take longer to begin than later recordings. `switchCamera()` can be called while recording. Audio remains in the same movie file; video may briefly hold the last frame while the camera input changes. Recording does not stop or create separate clips during a switch. Microphone gaps during a switch are filled with silence to preserve audio/video timing. The movie currently stores uncompressed PCM audio, which can increase file size compared with AAC.

With the `.photo` session preset, AVFoundation may deliver preview-sized video sample buffers. Use an explicit video preset such as `.hd1920x1080` when the recorded resolution matters.

## Requested and effective configuration

`AGCameraFallback` is the shared general policy; `AGFocusModeFallback` remains a compatibility
alias. Session presets keep their ordered-list policy. `camera.requestedConfiguration` preserves
the requested/default preferences, while `camera.appliedSettings` reports effective hardware
settings. Automatic startup normalization no longer rewrites the request.

Use `try camera.configure(configuration)` before setup. After setup, use runtime setters rather
than assigning the legacy writable `configuration` property. Checked throwing forms are available
for `updateFlashMode`, `updatePhotoQualityPrioritization`, and `updateVideoStabilizationMode`;
the older nonthrowing `set...` forms remain notification-based compatibility wrappers. Consult the
[mutation timing table](Documentation/API_CONTRACT.md#runtime-mutation-and-failure-handling) before
changing session presets, frame rate, quality, or stabilization during a capture.

## Camera controls

`AGCameraManager` exposes `switchCamera()`, `setFlashMode(_:)`, `toggleFlash()`, `setTorch(enabled:)`, `setTorch(level:)`, `setZoom(factor:)`, `setFocus(at:)`, `setExposure(at:)`, `setFocusAndExposure(at:)`, and `setExposureBias(_:)`. Focus and exposure points are normalized device points in the range 0...1. `AGCameraView` converts taps on its preview into device points. `currentExposureBias`, `minExposureBias`, and `maxExposureBias` expose the active camera's EV value and limits; `setExposureBias(_:)` clamps requested values to those limits by default, or rejects out-of-range values with fallback disabled. The manager also exposes `setPhotoQualityPrioritization(_:)`, `setSessionPreset(_:)`, `setFrameRate(fps:)`, `setVideoCodec(_:)`, and `setLoggingEnabled(_:)`. Session presets and frame rates fall back automatically by default; with fallback disabled, unsupported requests throw a specific error. Codec support is checked when recording starts.

Zoom, focus, exposure, torch, frame rate, and session preset setters are `async throws` so camera-device configuration runs off the main actor. Call them with `try await` from custom controls. Video stabilization is also asynchronous (`await camera.setVideoStabilizationMode(_:)`). Flash mode, photo quality, codec, and logging setters remain synchronous.

`minZoomFactor`, `maxZoomFactor`, and `currentZoomFactor` use the camera's display zoom scale. `availableZoomLevels` provides button stops derived from the active device's minimum zoom, virtual-camera lens switch points, and native-resolution zoom factors, limited by the configured maximum. The built-in zoom control fills its available width, centers the selected stop, and applies a new stop when scrolling settles. Tapping the selected 1× stop cycles through 1.2×, 1.5×, and 1× when supported, briefly showing 28 MM, 35 MM, and 24 MM respectively with a fade transition. These focal-length labels are fixed UI presets; they are not read from the camera hardware. Pinch zoom and `setZoom(factor:)` also accept values between stops; requested values outside the supported range are clamped. Available stops can change when the camera, session preset, or frame rate changes.

`outputType` and `setOutputType(_:)` select the built-in photo or video button. Both capture methods remain available to custom controls regardless of that selection.

```swift
try await camera.setSessionPreset(.hd1920x1080)
```

Session presets use automatic fallback by default when the requested preset is unsupported:

```swift
AGCameraView(manager: camera)
    .sessionPreset(.hd1920x1080, fallback: .automatic)

// Or configure it directly:
let configuration = AGCameraConfiguration(
    sessionPreset: .hd1920x1080,
    sessionPresetFallback: .automatic
)

// Runtime changes support the same option:
try await camera.setSessionPreset(.hd1920x1080, fallback: .automatic)
```

`fallback` defaults to `.automatic`. Pass `.disabled` to require the requested preset. The requested preset always wins when supported. `.presets([...])` tries only the listed alternatives, in order, and fails if none work:

```swift
AGCameraView(manager: camera)
    .sessionPreset(.hd1920x1080, fallback: .presets([.hd1280x720, .vga640x480]))
    // Use fallback: .disabled to require the requested preset.
```

`.automatic` follows these rules:

- For fixed video resolutions, try smaller standard resolutions in order: 4K → 1080p → 720p → VGA → CIF, starting below the requested resolution. The iFrame presets fall back to VGA, then CIF. Then try `.medium`, `.low`, and finally `.photo`.
- For `.photo`, try `.high`, `.medium`, then `.low`.
- For `.medium`, try `.low`, then `.photo`; for `.low`, try `.photo`.
- For `.high` and other presets, try `.high` (if different from the request), `.medium`, `.low`, then `.photo`.

Adaptive presets do not guarantee a particular resolution, and `.photo` can change video dimensions. Use an explicit list when exact video sizes matter. Each candidate is checked once against the current session. Use `camera.currentSessionPreset` after setup to read the actual preset; `configuration.sessionPreset` retains the requested preference. Fallback choices are logged when logging is enabled. If no candidate is supported, configuration still fails.

Support is checked with the selected camera and session outputs attached. Fallback handles an unsupported preset only; the shared `invalidConfiguration` error can also indicate invalid numeric settings or unsupported focus/exposure modes. It does not retry those errors, change the requested frame rate, or guarantee support after switching cameras or adding recording outputs.

`setupSession()` is required before using the manager without `AGCameraView`. Call `requestCameraPermission()` first, then `setupSession()` and `startSession()`. Call `stopSession()` when capture is no longer needed. The start and stop methods queue session work; observe `isSessionRunning` for the resulting state.

Focus modes also fall back automatically during setup, camera switches, runtime mode changes, and focus reset. The requested mode wins when supported; otherwise the SDK tries `.continuousAutoFocus`, `.autoFocus`, then `.locked`. If locked focus is supported, fixed-focus cameras use it. If no focus mode is settable, automatic fallback skips the focus change and leaves the existing hardware focus unchanged. Successful fallbacks are logged and do not show an alert. The requested default remains in `configuration.defaultFocusMode` for later camera switches.

```swift
// Automatic fallback is the default.
AGCameraView(manager: camera)
    .defaultFocusMode(.continuousAutoFocus)
    .sessionPreset(.hd1920x1080)

// Require exact settings instead.
AGCameraView(manager: camera)
    .defaultFocusMode(.continuousAutoFocus, fallback: .disabled)
    .sessionPreset(.hd1920x1080, fallback: .disabled)

try await camera.setFocusMode(.continuousAutoFocus) // automatic fallback
try await camera.setFocusMode(.continuousAutoFocus, fallback: .disabled)
```

Direct configuration uses `focusModeFallback: .automatic` (the default) or `.disabled`. Focus fallback does not add tap-to-focus support to a camera without focus-point support. Exposure modes also select supported alternatives by default. Strict focus selection still fails when the requested mode is unsupported. Missing exposure modes or session presets still produce specific errors when no usable fallback exists.

## Fallback for camera settings

The default global policy is `.automatic`. Capability-dependent modifiers and runtime setters inherit it unless an explicit policy is supplied. Pure presentation options such as grid style, control visibility, logging, and video gravity apply directly and do not need fallback.

```swift
AGCameraView(manager: camera)
    .sessionPreset(.hd1920x1080)
    .defaultExposureMode(.custom)
    .photoFormat(.heif)
    .videoFrameRate(60)
    .torchLevel(1)

// Strict globally, with one automatic exception:
AGCameraView(manager: camera)
    .fallback(.disabled)
    .photoFormat(.heif, fallback: .automatic)

// Automatic globally, but require a specific codec:
AGCameraView(manager: camera)
    .videoCodec(.hevc, fallback: .disabled)

let strictConfiguration = AGCameraConfiguration(fallback: .disabled)
let configuration = AGCameraConfiguration(
    fallbackOverrides: [.photoFormat: .disabled, .frameRate: .automatic]
)

try await camera.setExposureMode(.custom, fallback: .disabled)
try await camera.setFrameRate(fps: 60, fallback: .automatic)
try await camera.setTorch(level: 1, fallback: .disabled)
```

Per-setting overrides win over the global policy regardless of modifier order. Repeating a setting modifier without a `fallback` argument clears its override so it inherits the global policy again. Existing focus/session policies still support `.disabled` and ordered session `.presets([...])` alternatives. Runtime setters inherit configured policies; explicit policies for persistent capture settings are retained for later captures.

| Setting | Automatic behavior |
| --- | --- |
| Camera position | Use another available camera when the requested position is absent. |
| Session preset | Try the documented lower-resolution and adaptive presets; re-evaluate when switching cameras. |
| Focus/exposure modes | Keep the request when supported; otherwise choose supported automatic modes, then locked mode. |
| Focus/exposure points | Clamp coordinates to 0...1; skip a point control that the camera does not support. |
| Exposure bias | Clamp to the device range; retain the current bias in custom exposure mode. |
| Zoom and zoom limits | Replace invalid values with defaults; clamp the applied zoom to camera limits. |
| Torch and flash | Clamp torch level to 0...1; keep an unavailable torch off/current, and use flash off when unsupported. |
| Photo format/quality | Use automatic format or a supported lower quality. |
| Photo aspect ratio | If cropping or encoding fails after decoding a valid photo, return the original photo. Corrupt photo data still fails. |
| Live Photo mode | Continue with still photos if Live Photos or their audio setup are unavailable. |
| Video frame rate | Select the nearest supported frame rate, including fractional endpoints; preserve automatic frame rate when enabled. |
| Video codec | Try the system's recommended codec, H.264, then HEVC, checking actual writer support. |
| Stabilization | Select supported standard stabilization or turn stabilization off. |
| Front-camera mirroring | Apply the request where supported; otherwise keep the connection's existing mirroring. |

Successful capability fallbacks do not raise an alert. Strict throwing setters return a specific error; existing nonthrowing setters such as flash, photo quality, and stabilization report strict failures through `manager.error` / `.onError`. Stabilization is validated when a recording connection is available. The SDK does not report a failed capture as successful: denied camera/Photos access, missing required recording audio, unavailable capture hardware, storage failures, and unusable photo/video results remain errors. `captureSelectedPhoto()` can return a still photo when Live Photos are unavailable; `captureLivePhoto()` requires an actual paired Live Photo and can still fail.

## Error alerts

Built-in alerts use `CameraError.title` for the heading and `localizedDescription` for the explanation. Custom interfaces can use the same properties in `.onError` or when catching a thrown `CameraError`.

Errors distinguish unsupported session presets (including the requested resolution and attempted fallbacks), invalid setting values, unsupported focus/exposure modes and photo formats, unavailable torch, unsupported frame rates, missing session inputs/outputs, incomplete photo data, recording state and encoding failures, and denied camera/microphone/Photos permissions. When a system API fails, its localized explanation is retained with the operation that failed.

`CameraError` now includes `invalidSetting`, `unsupportedSetting`, `unsupportedSessionPreset`, `sessionNotConfigured`, `photoLibraryPermissionDenied`, and `operationFailed`. The previous generic cases remain available for existing clients, but known failures use the specific cases. Update exhaustive error switches to handle the new cases. A successful preset fallback is logged and does not show an error alert.

## Integration events and applied settings

`camera.appliedSettings` is a point-in-time device snapshot, initially `nil`. It refreshes after SDK setting changes and can be refreshed explicitly with `camera.refreshAppliedSettings()`. It contains the effective camera, preset, focus/exposure modes, zoom, flash/torch, and Live Photo selection. `videoFrameRate` is the device-configured fixed rate; it is `nil` when `automaticVideoFrameRate` is enabled. It is not a measured frame counter. A preset does not guarantee output dimensions. `recordingWidth`, `recordingHeight`, and `recordingCodec` become available after the writer receives its first frame and describe the last writer output. Actual completed-file dimensions, codec, frame rate, and audio tracks are in capture metadata.

```swift
AGCameraView(manager: camera)
    .onFallback { event in
        print(event.setting, event.requestedValue, event.appliedValue, event.reason)
    }
```

Standalone managers expose `onFallback` and `lastFallback`. Events are delivered on the main actor even when `.enableLogging(false)` is used. They identify supported substitutions, clamping, and skipped optional controls; a successful fallback is not an error. Observing events does not require console logging.

## Host-controlled error UI

`.errorPresentation(.alert)` preserves the built-in alerts. `.callbackOnly` disables SDK alerts while preserving `.onError` and `manager.error` so the app can present its own interface. This also covers errors caught by the built-in camera controls. Repeated independent failures are delivered separately; a failure already reported by a manager operation is not delivered twice by its built-in control.

```swift
AGCameraView(manager: camera)
    .errorPresentation(.callbackOnly)
    .onError { error in
        // Update the host app's alert, banner, or inline error state.
        print(error.title, error.localizedDescription)
    }
```

## Recording audio

`.recordingAudio(.required)` is the default, preserving the previous audio requirement. `.optional` records audio when permission and microphone setup are available, otherwise records silent video and emits a fallback event. If initial microphone samples never arrive, optional audio also falls back to video-only startup after a short grace period. `.disabled` never requests microphone access for video, removes the recording microphone input, and writes no audio track. Live Photos have their own audio requirement and may separately request access.

With `handlePermissions: false`, the SDK reads the existing authorization status instead of requesting recording permission. The host app must obtain/update permissions itself. Do not remove the microphone usage description if the app still uses required/optional audio or Live Photos.

```swift
AGCameraView(manager: camera)
    .recordingAudio(.optional)
```

## Unified capture results and file ownership

Use `capturePhotoResult()`, `captureLivePhotoResult()`, `captureSelectedResult()`, or `stopVideoRecordingResult()` for `AGCaptureResult`. View `.onCapture` and manager `onCapture` receive unified results; subscribing also enables photo-result creation for captures made through the existing Data/Live Photo APIs and built-in controls. Without a result subscriber, the existing photo APIs do not create extra photo files. Video finalization publishes unified results in addition to the existing URL callback.

A result includes `kind`, a primary `fileURL`, optional `pairedVideoURL`, MIME type, combined `fileSize`, and `metadata`. Image dimensions refer to encoded pixels, with ImageIO orientation supplied separately. Video dimensions account for the track transform. Video metadata includes duration, nominal frame rate, codec FourCC, and whether an audio track exists. `imageMetadataPropertyList` retains the image properties, including EXIF/GPS when present, as a binary property list. Live Photo results include independent copies of both resources so deleting the old `AGLivePhotoCapture.pairedVideoURL` does not break the unified result. Their image metadata describes the still resource.

```swift
let photo = try await camera.capturePhotoResult()
let documents = URL.documentsDirectory
let saved = try await photo.persist(to: documents)
try photo.removeFiles()       // Explicitly remove the temporary resources.
// saved.fileURL remains usable; persist copies rather than moves.
```

The host app owns cleanup. Results are not automatically deleted when another capture occurs or a view disappears. Temporary files can be purged by the operating system; use an appropriate application directory for durable copies. `persist(to:)` returns an independent result, never overwrites an existing capture, and cleans partial copies if copying fails. `removeFiles()` removes only that result's resources. Existing callbacks and return types remain available. `lastCaptureResult` and `appliedSettings.lastCaptureMetadata` expose the latest unified result and metadata.

## Recording limits, progress, and cancellation

```swift
AGCameraView(manager: camera)
    .recordingAudio(.optional)
    .recordingLimits(.init(maximumDuration: 30, maximumFileSize: 20_000_000))
    .onRecordingCompletion { completion in
        switch completion {
        case .finished(let result, let reason):
            // reason: .user, .durationLimit, or .fileSizeLimit
            print(result.fileURL, reason)
        case .cancelled:
            break
        case .failed(let error):
            print(error.localizedDescription)
        @unknown default:
            break
        }
    }
```

Limits default to unlimited and are snapshotted when recording starts. A nonpositive/nonfinite duration, duration beyond the representable timer interval, or nonpositive byte threshold is rejected before recording starts. Progress is observable through `recordingProgress`: elapsed media time, bytes currently on disk, and optional clamped duration/file-size fractions. Duration limits use both sample timestamps and a timer after recording begins. File-size checks occur approximately every 100 ms while recording is active. These are stop thresholds: frame/audio packet boundaries, buffered writes, and final movie metadata can exceed the requested thresholds, especially file size. Applications with a hard upload cap must check the completed result's actual size/duration and, if needed, transcode or reject it.

Manual stops and automatic limits share one finalization task. Concurrent stop requests receive the same result and emit one completion. `isFinalizingRecording` distinguishes finalization from active recording, and a new recording cannot start until finalization ends. The first finalization request determines the completion reason.

`try await camera.cancelVideoRecording()` cancels startup or an active recording and discards the unfinished file. It emits `.cancelled`, not a successful capture. Concurrent cancellation requests share cleanup. A system permission prompt may remain visible until the user responds, but the cancelled request will not start recording afterward. Cancelling an already-finalizing movie is rejected; let it complete, then explicitly remove its result. A failed start/stop emits `.failed` as well as an error. Invalid limit arguments are rejected before a recording attempt exists and do not emit a recording completion.

## Internal architecture

`AGCameraManager` remains the public observable facade. Apps keep the same methods, callbacks, and writable legacy properties. Computed facade properties forward to observable component state, so SwiftUI observation continues to track changes without maintaining duplicate state copies.

| Internal component | Responsibility |
| --- | --- |
| `AGRecordingCoordinator` | Recording transitions, audio policy, limits, progress, finalization, cancellation, and request generations. |
| `AGPhotoCaptureCoordinator` | Still/Live Photo workflows, aspect processing, optional result creation, and legacy/unified callback ordering. |
| `AGCameraEventHub` | Error/fallback/capture/completion state, subscriptions, and synchronous main-actor event delivery. |
| `AGCameraLifecycleCoordinator` | Session KVO observations, foreground/background visibility, start deduplication, and stale completion rejection. |
| `AGCameraConfigurationStore` / `AGCameraCaptureState` | Single shared owners of configuration and selected capture context. |
| Existing settings managers | Zoom, focus/exposure, device controls, quality, permissions, and media-library operations. |

The coordinators use narrow internal backend interfaces (`AGRecordingBackend`, `AGPhotoCaptureBackend`, `AGSessionLifecycleBackend`). The production adapters reuse the existing managers. Tests can suspend authorization, stop, restoration, and cancellation without camera hardware. AVFoundation graph mutation still belongs exclusively to `AGSessionManager` and its serial worker; coordinators do not create or mutate capture-session inputs/outputs.

Recording finalization remains shared through restoration and callback delivery. No new recording may begin during that interval. Cancellation cleanup and its completion notification are also shared; repeatedly cancelling a pending permission request does not emit duplicate completions.

## Current scope

The SDK currently supports still photos with JPEG/HEIF selection, Live Photos, video recording, a SwiftUI preview with built-in controls, and direct camera settings. It does not provide a media browser, editing pipeline, or automatic persistence. `AGCameraView` displays camera errors in an alert; the host app owns saved media.
