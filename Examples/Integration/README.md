# Complete public-API examples

These sources compile twice: as the separate `AGCameraExamples` Swift package target, and
as part of the Xcode demo application. They never use `@testable` or internal SDK objects.
Run `ag-camera-app` to select a screen from the gallery.

1. **BuiltInCameraExample** — built-in controls, capture results, Save copy, and Discard.
2. **CustomCameraExample** — custom photo/zoom buttons and an app-owned inline error/status UI.
3. **LimitedVideoExample** — optional audio, 15-second / 10 MB stop thresholds, progress,
   cancellation, explicit completion reasons, and result persistence.

`ExampleCaptureModel` owns files independently of view callbacks. A result finishing offscreen
is cleaned up, temporary captures are discarded when replaced, and saving creates an independent
copy in Documents/AGCameraExamples. Clearing a saved result does not delete the durable copy.
The model defers temporary cleanup while a save is in flight.

The app must provide NSCameraUsageDescription. Video with optional/required audio also requires
NSMicrophoneUsageDescription. The demo already supplies these keys. Saving these examples to
Documents does not require Photos permission; calling the SDK's save-to-Photos helpers does.

PublicAPICompatibility.swift is a compile-only fixture, not a runnable capture workflow. It
keeps compatibility call shapes checked without invoking commands against unavailable hardware.
For device acceptance tests, use Documentation/RELEASE_CHECKLIST.md from the repository root.
