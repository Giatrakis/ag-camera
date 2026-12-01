# Stabilization release gate

Status: **not ready for a stable release until the physical-device matrix is completed**.
Local automated evidence is recorded in [VALIDATION.md](VALIDATION.md).
This document defines acceptance criteria; an unchecked box is not a test result.

## Automated gate

- [ ] Framework tests pass on the minimum supported iOS runtime available to the team.
- [x] Framework tests pass on the local simulator runtime (iOS 26.5; see validation record).
- [x] `swift build --target AGCameraExamples` succeeds for the iOS simulator SDK.
- [x] `python3 Scripts/check_public_api.py` matches the reviewed baseline.
- [x] The Xcode demo app builds, including all three public-only integration screens.
- [x] No new Swift compiler warnings in SDK or examples (Xcode tool warning recorded separately).
- [x] Required/optional/disabled audio, recording limits, cancellation, stale timers, and file persistence regression tests pass.
- [x] [Migration notes](MIGRATION.md) describe intentional API/default/behavior changes.

These checked items record the local run on 2026-12-01, not a CI run. CI is configured
to perform the framework, public-consumer, API-baseline, and demo checks. Simulator tests
use synthetic frames/audio for encoding; this does not establish hardware compatibility.
The minimum iOS version in Package.swift is a deployment target, not proof of a minimum-runtime test.

## Physical-device matrix

All rows below start **NOT RUN**. Fill in the actual model, iOS version, build commit,
operator, date, and evidence (recording/result metadata, screenshots, and fallback events).
Do not replace an older/fixed-focus camera test with another recent flagship simulator.

| Device category | Actual model / iOS | Build | Date / operator | Status / evidence |
| --- | --- | --- | --- | --- |
| Oldest supported device/OS available | — | — | — | NOT RUN |
| Front camera with fixed/non-settable focus | — | — | — | NOT RUN |
| Device with multiple rear lenses | — | — | — | NOT RUN |
| Current device and current supported OS | — | — | — | NOT RUN |
| iPad, including orientation changes | — | — | — | NOT RUN |

## Repeatable scenarios

Launch the demo gallery. Use screen 1 for built-in controls, screen 2 for custom controls/error
presentation, screen 3 for video limits/cancellation, and the advanced demo for settings.
Each scenario needs a pass/fail result on the applicable device categories above.

| ID | Steps | Expected evidence |
| --- | --- | --- |
| D01 | Fresh install; grant camera access; capture with screen 1. | Preview starts; one result per capture; metadata/dimensions match the image. |
| D02 | Deny camera access; reopen; enable access in Settings; return. | Specific denied-access error, usable recovery after permission refresh/reopen; no crash or prompt loop. |
| D03 | Select the front camera on fixed-focus hardware. | Automatic focus leaves non-settable focus unchanged; strict requested autofocus returns a specific error. |
| D04 | Request unavailable presets/modes in automatic and disabled fallback modes. | Automatic produces a fallback event and actual applied settings; strict selection fails without claiming it was applied. |
| D05 | Deny microphone access; record with optional audio, then required audio, then disabled audio. | Optional/disabled files have no audio track; required recording fails clearly. Disabled mode makes no video microphone request. |
| D06 | Grant microphone access; record with required audio, then with audio disabled. | First file has synchronized audio; second has no audio track or recording microphone input. |
| D07 | Switch front/back while recording; switch rear lenses via zoom. | One readable movie; correct orientation/mirroring; audio continuity where enabled; no duplicate completion. |
| D08 | Record to duration and byte thresholds. | Exactly one limit completion; progress updates; inspect final actual size/duration and threshold overshoot. |
| D09 | Stop and cancel repeatedly; cancel during startup/permission prompt; immediately try another recording. | One cancellation/finalization, no stale timer stopping the next recording, no orphan unfinished file. |
| D10 | Background/foreground during preview, preparation, and recording; navigate away and return. | No crash or stuck controls; record the actual completion/interruption behavior. Any unsupported recovery is documented, not silently counted as a pass. |
| D11 | Capture in portrait and both landscape directions on front/back cameras; repeat with the app UI locked to portrait, with 4:3/16:9/square, and after switching cameras. Move the phone after pressing the shutter. Include still/Live Photo and video. | Photo image callbacks, encoded Data, and upload files agree on shutter-time orientation. Inspect raw photo pixels without EXIF transformation as well as an EXIF-aware display. Verify mirroring, result dimensions, metadata, paired movie playback, and video display orientation. |
| D12 | Capture still/Live Photo; save a copy; remove temporary files; relaunch the app. | Durable copy and paired resources survive; original cleanup does not delete saved copies. |
| D13 | Request a setting change during active capture/finalization. | Supported live controls continue; unsafe pipeline changes are rejected as busy; no partial success claim. |
| D14 | Exercise low storage using a controlled test device; capture/save/finalize. | Specific failure; no successful result pointing at an unusable file; partial copies/unfinished output cleaned where the SDK owns them. |
| D15 | Subscribe to onError, onCapture, onFallback, and completion; use callback-only UI. | Main-actor delivery; no SDK alert in callback-only mode; no duplicate manager/control error notification. |

## Running the automated suite on a connected device

The test target uses the demo gallery as its host for physical iOS destinations. Simulator
runs remain tool-hosted. Configure signing for your team and select an unlocked, trusted device:

```sh
xcodebuild -project ag-camera.xcodeproj -scheme ag-camera \
  -destination 'platform=iOS,id=YOUR_DEVICE_ID' \
  -resultBundlePath /tmp/AGCameraDeviceTests.xcresult test
```

This runs the automated framework/synthetic-encoding suite in the app host. It does not navigate
the gallery, grant permissions, or execute D01–D15. Record those results independently.

## Result record template

```text
Scenario ID:
Device / OS:
Build commit (include whether working tree was dirty):
Operator / date:
Steps and input settings:
Requested preferences:
Applied settings / fallback events:
Result metadata and file validation:
Callback sequence / completion reason:
Pass / fail / blocked:
Evidence location:
Regression issue/test added if failed:
```

## Contract review before tagging

- [ ] Review the PublicAPI.json diff, including intentional additions and conformances.
- [ ] Compile both current and compatibility consumer calls without @testable imports.
- [ ] Verify callback ordering and file ownership statements against the tests and device results.
- [ ] Resolve failures or explicitly document unsupported cases and their errors.
- [ ] Update version/install examples only when a release tag actually contains these APIs.
- [ ] Record tested models/OS versions and remaining limitations in release notes.
- [ ] Only then choose and tag the next release; this checklist does not publish or tag anything.
