# AGCamera

**Development stabilization beta** · iOS 18+

AGCamera provides a SwiftUI camera view and an observable camera manager. Apps can use the built-in controls or supply their own SwiftUI interface without building a UIKit camera preview.

The public API is still evolving. Test capture behavior on a physical device before shipping an app that depends on this beta.

## Features

- Photo capture with automatic, JPEG, or HEIF output; Live Photos with Off, On, and Auto modes
- Video recording with audio and front/back camera switching in a single movie
- Preview controls for zoom, focus, exposure, flash, torch, grid, and photo aspect ratio
- Device capability and capture-readiness reporting for custom controls
- Automatic fallback with structured events and applied-setting snapshots
- Host-controlled error presentation and unified capture results with explicit file ownership
- Required, optional, or disabled recording audio; duration/file-size limits, progress, and cancellation
- Configurable camera defaults and SwiftUI modifiers
- An Xcode demo in [`Examples/AGCameraDemo`](Examples/AGCameraDemo)

The built-in mode picker currently captures **Photo** and **Video**. Other mode names are visible as disabled labels while their capture implementations are in development.

## Installation

The API and examples below describe this development checkout. Add the checkout as a local
package in Xcode while evaluating this stabilization work:

```swift
.package(path: "../ag-camera")
```

For released builds, pin a tested tag from the repository. Earlier tags can expose an older
API; use the documentation at the same tag rather than assuming these changes are released.

Link the `AGCamera` product to the app target. AGCamera requires iOS 18 or later and a Swift 6 toolchain; its source uses Swift 5 language mode.

Add the privacy descriptions needed by the host app:

| Info.plist key | Used for |
| --- | --- |
| `NSCameraUsageDescription` | Preview and capture |
| `NSMicrophoneUsageDescription` | Video and Live Photos with audio |
| `NSPhotoLibraryAddUsageDescription` | Saving to Photos |

## Quick start

```swift
import AGCamera
import SwiftUI

struct CameraScreen: View {
    @State private var camera = AGCameraManager()
    @State private var capture: AGCaptureResult?

    var body: some View {
        AGCameraView(manager: camera)
            .onCapture { result in
                if let previous = capture, previous.isTemporary {
                    try? previous.removeFiles()
                }
                capture = result
            }
    }
}
```

Use unified results for uploads and persistence. The host app must persist or remove result
files explicitly. For a complete lifecycle-safe implementation with Save/Discard controls,
start with [BuiltInCameraExample](Examples/Integration/BuiltInCameraExample.swift).
UIImage/Data callbacks remain available for lightweight in-memory integrations.

`AGCameraView` requests camera access by default and manages the capture session while visible.

## Three complete integrations

| Example | What it demonstrates |
| --- | --- |
| [Built-in controls](Examples/Integration/BuiltInCameraExample.swift) | Photo/video UI, unified results, and app-owned persistence. |
| [Custom controls](Examples/Integration/CustomCameraExample.swift) | Custom capture/zoom buttons and callback-only inline error UI. |
| [Limited video](Examples/Integration/LimitedVideoExample.swift) | Optional audio, limits, progress, cancellation, and completion reasons. |

The Xcode demo opens an example gallery. The same sources compile as a separate public-only
consumer module, so an example cannot accidentally depend on SDK internals.

## Custom controls

Apply `.showDefaultControls(false)` to hide the built-in interface, then call methods on `AGCameraManager` from custom SwiftUI buttons. The manager also exposes `capabilities`, `isPhotoCaptureReady`, the current zoom and exposure values, and their supported ranges. Initial behavior can be set with `AGCameraConfiguration` or view modifiers; use manager methods for changes after the session starts.

Read the [API contract](Documentation/API_CONTRACT.md) for requested/applied settings and mutation timing. See [USAGE.md](USAGE.md) for configuration, custom-control examples, permissions, capture results, and saving. [DocC documentation](Sources/AGCamera/ag_camera.docc/ag_camera.md) covers the main public types.

## Integration controls

```swift
AGCameraView(manager: camera)
    .errorPresentation(.callbackOnly)
    .recordingAudio(.optional)
    .recordingLimits(.init(maximumDuration: 30, maximumFileSize: 20_000_000))
    .onFallback { event in print(event.setting, event.appliedValue) }
    .onCapture { result in
        // The app owns result.fileURL and any pairedVideoURL; persist or remove them explicitly.
    }
    .onRecordingCompletion { completion in
        // Finished with a reason, cancelled, or failed.
    }
```

`camera.appliedSettings` exposes effective device settings; result metadata describes actual output files. Existing photo Data and video URL APIs remain available. Limits are stop thresholds rather than hard encoded-file guarantees; check the completed file before enforcing an upload cap. See [USAGE.md](USAGE.md) for audio defaults, result cleanup, progress, and callback semantics.

## Architecture

`AGCameraManager` is the public observable facade. Internal recording, photo-capture, event, and lifecycle coordinators own their respective state and workflows. Narrow backend interfaces support deterministic race/failure tests, while `AGSessionManager` retains sole ownership of capture-session graph changes. See [USAGE.md](USAGE.md#internal-architecture) for the responsibility map.

## Demo and tests

Open `ag-camera.xcodeproj` and run the `ag-camera-app` scheme on an iPhone. The demo exercises the built-in controls and exposes configuration options through Settings. The `ag-camera` scheme runs the framework tests.

AGCamera currently provides capture and direct camera controls, not a full media browser or editing pipeline. The host app owns long-term media storage. Video may briefly hold a frame when switching cameras during recording.

## Release confidence

CI checks public-consumer compilation, the reviewed public API snapshot, framework regression
tests, and the demo build. The [release checklist](Documentation/RELEASE_CHECKLIST.md) contains
repeatable hardware scenarios and an explicitly unexecuted device matrix. No stable-release
claim is made until those physical results are recorded.

## License

AGCamera is available under the [MIT License](LICENSE).
