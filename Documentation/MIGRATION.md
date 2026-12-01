# Stabilization beta migration notes

These changes apply to the development checkout. Existing convenience callbacks and
setter entry points remain available; use the examples from the same checkout.

## Shared fallback policy

Focus now uses `AGCameraFallback`, like the other general settings. Existing
`AGFocusModeFallback` source continues to compile through a type alias. Session presets
keep their specialized policy because they support ordered preset alternatives.
Automatic remains the default; explicit disabled fallback still rejects unsupported
settings. This is source compatibility, not a binary compatibility guarantee: rebuild
clients against this version.

## Configuration and runtime controls

`requestedConfiguration` exposes requested preferences. Normalizing startup defaults
no longer replaces the original requests. Use `appliedSettings` for effective hardware
values, including the new torch-level and photo-quality fields.

Call `try camera.configure(configuration)` before setup to replace initial preferences.
It rejects changes during or after setup. Assigning the older `configuration` property
still stores preferences but does not apply them to running hardware. Use individual
runtime setters after setup.

For app-owned error handling, prefer these new throwing forms:

```swift
try camera.updateFlashMode(.auto)
try camera.updatePhotoQualityPrioritization(.balanced)
try await camera.updateVideoStabilizationMode(.auto)
```

Their older `set…` forms remain available and publish failures through `error`/`onError`.
Handle thrown errors from your own commands with `do`/`catch`; see
[API_CONTRACT.md](API_CONTRACT.md) for callback semantics.

Session-preset, frame-rate, photo-quality, and stabilization changes now reject a busy
capture pipeline. Apply them while idle. Camera switching rejects recording preparation,
finalization, and cancellation; switching during active recording remains supported.
These guards apply even when capability fallback is automatic.

## Examples and compatibility checks

Photo capture now snapshots physical device rotation at the shutter. Processed photos normalize
EXIF rotation/mirroring into upright pixels for image callbacks and exported data/files. Consumers
that previously applied their own rotation workaround should remove it. Non-upright images may
be reencoded even when their aspect ratio already matches. Format and photo metadata, including
the Live Photo pairing identifier, are retained. Automatic crop/encoder fallback can still return
the original bytes with their original EXIF orientation and a fallback notification.

The demo opens a gallery containing three complete integration screens and the existing
advanced demo. [Examples/Integration](../Examples/Integration/README.md) demonstrates
built-in controls, custom error UI, optional recording audio, limits, cancellation,
and temporary-file ownership. The files also compile as a separate public-only consumer.

CI checks the public declaration baseline. Review intentional contract changes and
these notes before updating it. The release acceptance matrix remains separate from
automated build/API checks.
