# Stabilization validation record

Date: 2026-12-01. Tested checkout: base commit `5d0ee37` plus the uncommitted
stabilization changes described in [MIGRATION.md](MIGRATION.md). These results do
not describe a published release tag or a GitHub Actions run.

Toolchain: Swift 6.4.2, iOS/iOS Simulator SDK 27.2. The package targets iOS 18;
the minimum runtime was not tested.

## Executed checks

| Check | Result | Evidence |
| --- | --- | --- |
| Framework suite, iPhone 17 simulator / iOS 26.5 | PASS: 86 tests in 11 suites | `/tmp/ag-camera-stabilize-host-aware-simulator.log`; Xcode result bundle referenced at the end of that log |
| Framework suite, physical iPhone 18 Pro Max / iOS 27.2 | PASS: 86 tests in 11 suites | `/tmp/ag-camera-stabilize-device-hosted-2.log`; `/tmp/ag-camera-device-hosted-validation-2.xcresult` |
| Public-only Swift package consumer | PASS: `AGCameraExamples` builds for arm64 iOS simulator | `/tmp/ag-camera-stabilize-client-verified.log` |
| Demo gallery and all integration screens | PASS: generic iOS simulator build | `/tmp/ag-camera-stabilize-demo-verified.log` |
| Public API baseline | PASS: 423 owned public symbols and recorded conformances match | `python3 Scripts/check_public_api.py` |
| API gate negative check | PASS: an intentionally altered temporary baseline was rejected | Temporary baseline only; repository baseline was unchanged |

The framework suite includes policy/configuration, callback, audio-policy, limits,
cancellation, persistence, and synthetic media encoding regressions. The physical-device
run uses the demo as its test host. It does **not** operate the camera or execute the
manual scenarios in [RELEASE_CHECKLIST.md](RELEASE_CHECKLIST.md).

The final simulator demo and consumer builds have no Swift compiler warnings. Xcode
emits its App Intents metadata-extraction warning because the app/framework does not
depend on AppIntents; this is a build-tool warning, not a camera or Swift diagnostic.

The stabilization example-only change adds an unknown-case handler to the recording completion
switch. Both consumer and simulator demo builds include that change; the stabilization
framework test runs precede it. The later photo-orientation fix is validated separately below.

The `/tmp` evidence is local and temporary. CI is configured to upload its own framework
`.xcresult` artifact when it runs; no CI result is asserted here. Archive local evidence
and record a committed revision before using this record for a release decision.

## Photo-orientation follow-up

Also executed on 2026-12-01, on the same toolchain and base commit plus working-tree changes:

| Check | Result | Evidence |
| --- | --- | --- |
| Final framework suite, iPhone 17 simulator / iOS 26.5 | PASS: 91 tests in 11 suites | `/tmp/ag-camera-photo-orientation-final-simulator.log`; `/tmp/ag-camera-photo-orientation-final-simulator.xcresult` |
| Final framework suite, physical iPhone 18 Pro Max / iOS 27.2 | PASS: 91 tests in 11 suites | `/tmp/ag-camera-photo-orientation-final-device.log`; `/tmp/ag-camera-photo-orientation-final-device.xcresult` |
| Public-only consumer build | PASS | `/tmp/ag-camera-photo-orientation-final-client.log` |
| Public API baseline | PASS: unchanged | `python3 Scripts/check_public_api.py` |

Added regressions check all eight EXIF rotation/mirroring variants with portrait and landscape
source pixels against UIKit's displayed image, both landscape directions for JPEG and HEIC,
aspect cropping, encoded-file dimensions/metadata, unchanged upright data, EXIF/TIFF and Live
Photo pairing metadata, and still/Live Photo coordinator callbacks with upload-file consistency.
The coordinator fixtures also cover a grayscale image, which requires an RGB render color space.

These are synthetic-image tests, including the physical-device run. They do not prove the
camera's rotation-sensor behavior or perform an actual Live Photo capture. D11 still requires
manual shutter-time verification on real cameras. The demo builds as a dependency of the
framework suite; no new SDK/example Swift compiler warnings were reported in the final builds.

## Remaining release work

Manual scenarios D01–D15 are **NOT RUN**, including camera permissions, actual hardware
capture, fixed-focus front cameras, older devices, lens switching during capture,
background recovery, and iPad orientation. A recent phone's automated-suite pass does
not establish those behaviors. Minimum-runtime validation also remains outstanding.

No stable release was tagged or published. Complete and record the release matrix before
claiming stable hardware coverage.
