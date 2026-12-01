# Public API contract for the stabilization beta

This is the reviewed development contract. It does not claim that every API below exists
in an earlier release tag. The implementation and examples are evaluated from the same checkout.

## One general fallback policy

Use `AGCameraFallback.automatic` or `.disabled` for general settings. Omitted per-setting
policies inherit the global configuration policy (automatic by default). Explicit setting
overrides take precedence. `AGFocusModeFallback` is a source-compatible alias of the shared
policy; existing focus calls remain valid. Session presets retain `AGSessionPresetFallback`
because they additionally support ordered `.presets([...])` alternatives.

Successful fallback is observable through onFallback and appliedSettings. It does not promise
that the requested value was applied. A fixed-focus camera with no settable focus mode is
left unchanged in automatic mode. Permission failures and unusable results remain errors.

## Requested preferences versus applied settings

- `configure(_:)` stores initial preferences before setup. It throws during/after setup; it does
  not imply hardware has been configured. Constructing a new manager is the way to replace an
  entire initial configuration after setup.
- `requestedConfiguration` is a read-only snapshot of initial/default and persistent capture
  preferences. Startup normalization uses a separate copy and does not overwrite these requests.
- `configuration` remains writable for source compatibility. Writing it alone does not apply
  settings to a configured session. New client code should use configure before setup and
  explicit runtime setters afterward.
- `appliedSettings` is a point-in-time hardware snapshot, initially nil. Torch level and photo-quality priority expose the effective hardware/output values. Its configured FPS is
  not a measured frame counter. Completed result metadata describes actual encoded output.
- Transient operations such as setZoom or setFocusMode do not rewrite defaultZoomScale or
  defaultFocusMode for future camera switches. Read the corresponding applied setting.
- Initial-only SwiftUI modifiers are applied before setup. Updating them on a mounted view
  is not an implicit reconfiguration transaction.

## Runtime mutation and failure handling

New custom controls should handle failures from throwing operations using do/catch. The
following throwing forms are provided for operations whose older signatures cannot be
changed without breaking client code:

| Preferred throwing form | Compatibility notification form |
| --- | --- |
| `try camera.updateFlashMode(...)` | `camera.setFlashMode(...)` |
| `try camera.updatePhotoQualityPrioritization(...)` | `camera.setPhotoQualityPrioritization(...)` |
| `try await camera.updateVideoStabilizationMode(...)` | `await camera.setVideoStabilizationMode(...)` |

The compatibility forms report failures through manager.error / onError instead of throwing.
Existing throwing capture/setup workflows may also publish their errors; the built-in view
uses event IDs to avoid reporting the same failure twice. Standalone callers must always
handle thrown failures; onError is not a replacement for do/catch around their own commands.
Setters that only store valid enum preferences (such as photo aspect ratio and video codec)
remain nonthrowing. Video codec support is checked when creating the next recording writer.

| Operation | Timing contract |
| --- | --- |
| configure / initial modifiers | Before setup begins; configure rejects later use. |
| Session preset, FPS, photo quality, stabilization | Idle pipeline: no setup, switch, still capture, preparation, recording, or finalization. Busy rejection is independent of fallback policy. |
| Zoom, focus, exposure, torch/flash | Live controls use device capability/fallback checks; hardware must exist and permissions/setup must be valid. |
| Photo format | Applies to future photos. During a photo capture, automatic mode keeps the current format; strict mode throws. |
| Video codec, recording audio/limits | Next recording; limits/audio are snapshotted for the recording attempt. Codec support is resolved at writer startup. |
| Camera switching | Supported during recording; rejected during preparation, finalization, or cancellation. Duplicate in-flight switches remain guarded. |
| Stop / cancel | Shared finalization/cleanup; cancellation is rejected after finalization starts. |

Unsupported capabilities are eligible for fallback. Busy operations, permission failures,
invalid recording-limit arguments, disk failures, and unusable capture results are not
silently converted into successful operations.

## Capture, callbacks, and ownership

Use AGCaptureResult / onCapture for uploads and persistence. Use UIImage/Data callbacks for
lightweight UI/in-memory consumers. Neither path is removed or deprecated in this beta.
Unified photo APIs and result subscribers opt into photo-file creation; data-only consumers
do not allocate extra result files by default.

Photo capture snapshots physical device rotation at shutter time. Photo processing normalizes
rotation/mirroring into upright pixels before image/data/result delivery, and crops in those
oriented dimensions. Upload files and image callbacks therefore agree on landscape/portrait
dimensions without a second UI-orientation transform. The same applies to the Live Photo still
resource. Automatic crop/encoder fallback may return original bytes with their original EXIF
orientation; fallback events identify when normalization could not be retained.

Callbacks run on the main actor. Legacy image/Live Photo callbacks run before unified photo
result delivery. Successful video completion publishes the legacy stop callback, then the
unified capture result, then the recording completion. A cancelled recording has no successful
capture result. Concurrent stops share finalization and completion; a stale limit cannot stop
a later recording.

The app owns result cleanup. Persist makes independent copies; removeFiles affects only that
result. Temporary resources may be purged by the OS. Use an application-owned durable directory
for saved copies. File-size/duration limits trigger stopping, not strict encoded-byte guarantees.
The completed result is authoritative for upload caps and media properties.

## Compatibility gate

`Examples/Integration` compiles as a separate consumer module and inside the demo app. It uses
public imports only. PublicAPICompatibility.swift checks current and older call shapes without
running hardware commands. Framework tests exercise semantics and synthetic media encoding.

PublicAPI.json is generated from module-owned public symbol declarations and conformances.
CI compares it with `python3 Scripts/check_public_api.py`. After intentionally changing the
contract, review the impact and migration notes, then use `--update` and review the resulting
diff. The snapshot is a declaration gate, not a proof of ABI compatibility or behavioral
compatibility. Toolchain changes can require a reviewed baseline refresh.

Physical-device release acceptance is tracked in RELEASE_CHECKLIST.md. A simulator pass is
never substituted for an unexecuted hardware scenario.
