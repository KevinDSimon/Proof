# Contributing to Proof

Every change starts from a GitHub issue and goes through a pull request. [CLAUDE.md](CLAUDE.md) has the full conventions; they apply to people and AI agents alike.

## Workflow

1. Pick or open an issue.
2. Branch from `main` as `<issue-number>-<short-slug>`, for example `12-exposure-slider`.
3. Keep the pull request to one issue. Its description says `Closes #<issue>`, what changed and how it was tested.
4. The checks under "Checks before a pull request" pass on your Mac.
5. New behavior has a test, and docs that describe the changed behavior are updated in the same pull request.

## Requirements

A Mac with Apple silicon, macOS 27 and Xcode 27 or later.

## Checks before a pull request

GitHub doesn't check pull requests, so run these on your Mac:

```bash
swift build
```

```bash
swift test
```

```bash
xcodebuild -project App/Proof.xcodeproj -scheme Proof build
```

```bash
xcodebuild -project App/Proof.xcodeproj -scheme ProofiOS -destination 'generic/platform=iOS Simulator' build
```

The CI workflow runs the same builds and tests from a clean machine every Monday on `main`. To run it at another time, such as before a TestFlight build:

```bash
gh workflow run CI --ref main
```

## Running the tests

`ProofKit` and `ProofUI` also run on iOS. Before a pull request that changes `Sources/ProofKit`, `Sources/ProofUI`, `Tests` or `Package.swift`, run the tests on an iPhone simulator too, naming any one that Xcode has installed. `ProofKitTests` covers the engine and `ProofUITests` the app model, so a change to only the apps or the docs can skip them.

```bash
xcodebuild test -scheme Proof-Package -destination 'platform=iOS Simulator,name=iPhone 18 Pro'
```

RAW files are never committed, so the tests that render a real photo run only when `PROOF_SAMPLE_DNG` names one:

```bash
PROOF_SAMPLE_DNG=~/Pictures/L1000725.DNG swift test
```

Reference renders of that photo, with no edit and with an edit, are kept as PNGs in `Tests/ProofKitTests/References` together with a fingerprint of the photo. They are compared only when `PROOF_SAMPLE_DNG` names the same photo. After a change that is meant to alter pixels, record them again and say in the pull request which renders changed and why:

```bash
PROOF_SAMPLE_DNG=~/Pictures/L1000725.DNG PROOF_RECORD_REFERENCES=1 swift test --filter ReferenceRenderTests
```

The tests whose job is timing, such as reading, rendering and exporting that photo or a slider change at full-screen size, run only when `PROOF_TIMING` is set, so a normal run stays short. The histogram and spot source tests check their results in every run and check their times only with `PROOF_TIMING`. Run all of them on their own, one at a time, since other tests rendering at the same moment slow them down:

```bash
PROOF_SAMPLE_DNG=~/Pictures/L1000725.DNG PROOF_TIMING=1 swift test --no-parallel --filter "Timing|picksSourceOnRealPhoto|measuresSample"
```

The run takes about 11 minutes, most of it the export timings and the comparison of a full-size export in one pass with one in parts (#392). Run it before a pull request that changes:

- the render pipeline: an adjustment, a filter, masks, or how Core Image is used
- export
- how a photo is opened or decoded
- what is rendered while a slider is dragged or the photo is zoomed or panned

It isn't needed for interface-only changes, recipe or sidecar changes that don't affect rendering, or docs. For those, `swift test` and the run with `PROOF_SAMPLE_DNG` are enough. Close other apps that use the GPU while it runs, since they slow the renders and can make a time check fail. Say in the pull request whether the timing run was made and what it showed.

Five checks are known to fail (decision 0088, #510): the exposure drag under each of the four diffusion filters in `DiffusionTests`, and the full-screen render at 3456×2234 in `EffectsTests`. Any other failure is new.

To measure the peak memory and times of opening, editing, zooming and exporting the photo at an iPhone canvas's size (#236), set `PROOF_MEMORY`. On the Mac, where GPU memory counts toward the footprint:

```bash
PROOF_SAMPLE_DNG=~/Pictures/L1000725.DNG PROOF_MEMORY=1 swift test --no-parallel --filter MemoryTests
```

In an iPhone simulator, with the variables passed through `TEST_RUNNER_`. The simulator runs the GPU in software and leaves GPU memory out of the footprint, so its times are slower than a device's and its memory lower:

```bash
TEST_RUNNER_PROOF_SAMPLE_DNG=~/Pictures/L1000725.DNG TEST_RUNNER_PROOF_MEMORY=1 xcodebuild test -scheme Proof-Package -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:ProofKitTests/MemoryTests
```

Each test measures from a new renderer, but memory a test frees isn't always returned to the system before the next, so run one test at a time (`-only-testing:ProofKitTests/MemoryTests/export()`, or `--filter` with its name) for numbers to compare.

To compare Highlights and Shadows with Core Image's `CIHighlightShadowAdjust`, point `PROOF_COMPARE_DIR` at a folder of RAW photos. The test writes one strip per photo and method to `PROOF_COMPARE_OUTPUT`, or to a temporary folder:

```bash
PROOF_COMPARE_DIR=~/Pictures/Compare PROOF_COMPARE_OUTPUT=~/Desktop/compare swift test --filter comparisonStrips
```

## Running the app

Open `App/Proof.xcodeproj`, choose the **Proof** scheme and **My Mac**, and choose Product › Run (⌘R). Xcode resolves the `ProofKit` and `ProofUI` packages from the repository root. The app is signed to run locally, so no Apple developer team is needed. To build it without Xcode's interface:

```bash
xcodebuild -project App/Proof.xcodeproj -scheme Proof build
```

The iPad and iPhone app is the **ProofiOS** scheme. Choose an iPad or iPhone simulator and choose Product › Run. The project signs it ad hoc, so it runs in the simulator without a developer team. To run it on your own iPad or iPhone, select the ProofiOS target, open Signing & Capabilities, turn on Automatically manage signing and choose your team, and don't commit that change. Testers get builds through TestFlight; see [docs/releasing.md](docs/releasing.md). To build it without Xcode's interface:

```bash
xcodebuild -project App/Proof.xcodeproj -scheme ProofiOS -destination 'generic/platform=iOS Simulator' build
```

Release builds are signed by scripts: `scripts/release.sh` signs and notarizes the Mac `.dmg`, `scripts/mac-app-store.sh` uploads the Mac app to App Store Connect, and `scripts/testflight.sh` uploads the iPad and iPhone app. See [docs/releasing.md](docs/releasing.md).

## Repository layout

| Path | What it is |
| --- | --- |
| `App/Proof.xcodeproj` | The Mac app (SwiftUI, App Sandbox on) and the iPad and iPhone app. Both depend on the local `ProofKit` and `ProofUI` packages. |
| `App/Proof` | The Mac app's source files and entitlements, and the app icon and asset catalog both apps use |
| `App/ProofiOS` | The iPad and iPhone app's source files |
| `App/Version.xcconfig` | The app's version and build number |
| `Sources/ProofKit` | Platform-neutral engine: edit recipe, render pipeline, sidecars, XMP, LUT parsing. No AppKit, UIKit or SwiftUI. |
| `Sources/ProofUI` | The app model the Mac and iOS apps share, such as `Library`. SwiftUI, no AppKit or UIKit. |
| `Tests/ProofKitTests` | Tests for ProofKit (Swift Testing) |
| `docs/` | Architecture, edit file format, release steps, roadmap and decision records |
| `scripts/release.sh` | Builds a signed, notarized `.dmg` for a release |
| `scripts/mac-app-store.sh` | Uploads the Mac app to App Store Connect for TestFlight and the Mac App Store |
| `scripts/testflight.sh` | Uploads the iPad and iPhone app to App Store Connect for TestFlight |
| `CLAUDE.md` | Rules for AI agents working in this repo |
