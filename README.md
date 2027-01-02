# aid-ios

aid-ios provides the generic SwiftPM wrapper for the AID-MVVM framework on iOS 16 or later and macOS 13 or later. The wrapper provides `ClientCoreSnapshot`, `ClientCoreBinding`, `ClientCoreStore`, and `ClientCoreError`.

Each consuming app generates its own UniFFI Swift bindings from its `<prefix>-client-core` crate and compiles the generated framework Swift files (`aid_mvvm_core.swift`, `aid_mvvm_router.swift`) in the same Swift module as the app's generated Swift bindings. aid-ios does not bundle a framework binary or XCFramework.

`ClientCoreStore` uses `ObservableObject` and `@Published` for iOS 16 compatibility and delivers observer updates on the main thread.

The package also provides `ClientCoreNavigationView` and `ClientCoreNavigationAdapter`. They render the router's current navigation state: a `NavigationStack` driven by the router stack, and sheets or full-screen covers driven by modal state. User back navigation, including swipe-back, and sheet dismissal are sent to the router as events, and the view then renders the updated navigation state. On macOS, full-screen modals are presented as sheets. The adapter does not use UIKit.

## Navigation transitions

`ClientCoreNavigationView` renders the router navigation state. Apps
may supply optional resolved transition data through
`ClientCoreNavigationState.resolvedTransition`, which defaults to
`nil`. Existing apps that do not supply it keep the native
`NavigationStack` behavior.

Default push and pop keep the native `NavigationStack` animation and
interactive edge swipe-back. A canceled swipe dispatches nothing, and
a completed swipe dispatches exactly one pop. A pop rejected by a
guard leaves the router state unchanged, and the view shows the
router stack again.

The opt-in transition container is used only for non-default
transitions: slide directions, fade, scale, and replace and reset
as crossfade. The `none` transition, used for deep links and
restore, disables animations.

iOS 16 and macOS 13 remain the minimums. Zoom uses a crossfade
fallback on iOS 16 and 17 and when the zoom source is missing.

Custom transitions are registered by name with a SwiftUI transition
in `ClientCoreTransitionViewRegistry` and passed with the
`ClientCoreNavigationView` initializer that accepts a registry.
Unregistered names use the declared fallback.

Reduced motion, from `accessibilityReduceMotion`, maps transitions
except `none` to a crossfade of at most 150 ms.

Each resolved sequence animates only once, and the latest sequence
wins during interruptions.

The copied fixture `fixtures/transitions/navigation_transitions.json`
comes from aid-mvvm commit
`c85e6b3b1ed52d8acf85ec5571c491f9d735e72d`.

`ClientCoreTransitionDiagnostics` is opt-in and disabled by default.
It reports frame count, missed frames, and main-thread stalls of
50 ms or more. Frame budgets are 16.67 ms at 60 Hz and 8.33 ms at
120 Hz, with a 99% on-time target. Real-device measurement needs a
device or Instruments; CI runs on a simulator or macOS host.

## Sample app

See [Examples/ItemsSampleApp/README.md](Examples/ItemsSampleApp/README.md) for the iOS 16+ SwiftUI sample app. Swift CI also runs `ItemsSampleAppTests` against the pinned aid-mvvm sample-client-core bindings.

## Fixture conformance tests

`Tests/SampleBindingsTests/ItemsFixtureConformanceTests.swift` replays every JSON fixture under `fixtures/items` (including `rejected_event_errors_sequence`) through the AIDIOS Swift wrapper (`ClientCoreStore` over a `ClientCoreBinding` wrapping the generated `ItemsApp`) and compares the result with the fixture. The fixtures are pinned to aid-mvvm commit `207c33a69f76c899d7dfdc498fba3ef1373d9de8`.

Replay approach: for each fixture, a fresh `ItemsApp` is created, the initial state and initial navigation are checked, then steps are replayed in order — `event` inputs via `dispatch`, `effect_result` inputs via `submitEffectResult`, `api_response` inputs via `submitApiResponse`, and `close_screen` inputs via `close`. After each step the test compares state, effects, navigation, `ignored`, `cancelled_effects` when present, `queued` when present, and errors (including rejected events, which must throw and leave state unchanged). The generated Swift types are not `Codable`, so they are converted to JSON-compatible values using the fixture field names and tagged-enum shapes before comparison. The first differing step fails the test and is reported by fixture name and step index (and step label); fixtures are read-only and are never rewritten.

## Framework release

aid-ios is pinned to aid-mvvm commit `207c33a69f76c899d7dfdc498fba3ef1373d9de8` ([commit](https://github.com/aid-mvvm/aid-mvvm/commit/207c33a69f76c899d7dfdc498fba3ef1373d9de8)). This commit follows v0.1.1 and contains the shared demo tour; neither v0.1.0 nor v0.1.1 contains the demo tour. The pin is recorded in these places:

| Place | What it records |
| --- | --- |
| `.github/workflows/swift-ci.yml` | The pinned commit checked out for CI. CI verifies the resolved commit and compares the committed fixtures and validator with that checkout. |
| `.github/workflows/ios-demo-capture.yml` | The pinned commit checked out for demo capture. |
| `README.md` | This section. |
| `Examples/ItemsSampleApp/README.md` | The pinned commit used for the sample app. |

### Pinning the framework in a consuming app

A consuming app's own client-core crate should depend on both `aid-mvvm-core` and `aid-mvvm-router` at the same exact commit, using Cargo git dependencies with `rev = "207c33a69f76c899d7dfdc498fba3ef1373d9de8"` and the `uniffi` feature enabled. A later verified release containing that commit may be used instead. Commit `Cargo.lock` so the exact framework code is recorded. Build and generate the app's own Swift bindings from that client-core. UniFFI and the other binding tool versions should match as well.

Do not add a SwiftPM binary target or framework XCFramework. The consuming app generates its own bindings and ships its own Rust library.

### Local development

Developers can point `scripts/generate-sample-bindings.sh` at any local aid-mvvm checkout with `--aid-mvvm-dir` or `AID_MVVM_DIR`, including unreleased changes. Consuming apps can use local path dependencies without committing them.

### Updating the pin

Choose a new verified commit or release. Update both workflows and both READMEs to the new pin, copy `fixtures/items`, `fixtures/demo/demo_tour.json`, and `scripts/validate_demo_media.py` from `samples/sample-client-core` in the new framework checkout, and update `PINNED_COMMIT` in `scripts/capture_ios_demo.py`. Review the diff, then regenerate bindings in a clean output directory, removing stale `.generated/sample-bindings` before regenerating when needed, and run the existing development and test commands listed in the README and sample README. Open a pull request and confirm `swift-macos` passes. Consuming apps update both of their framework dependencies together and commit their lockfile.

## Demo tour capture

Requirements: macOS with Xcode 26 and an iOS 26 simulator runtime that supports iPhone 17, Rust through rustup (1.100.1), git, Python 3.9+, and FFmpeg and FFprobe (`brew install ffmpeg`).

From the repository root, run:

```sh
bash scripts/capture-ios-demo.sh --aid-mvvm-dir /path/to/aid-mvvm
```

The framework checkout must be at the pinned commit `207c33a69f76c899d7dfdc498fba3ef1373d9de8`. Clone and check it out into a separate directory:

```sh
git clone https://github.com/aid-mvvm/aid-mvvm /path/to/aid-mvvm
git -C /path/to/aid-mvvm checkout 207c33a69f76c899d7dfdc498fba3ef1373d9de8
```

If `--aid-mvvm-dir` and `AID_MVVM_DIR` are both omitted, the script uses or creates `.generated/aid-mvvm` at the pinned commit.

Options: `--output-dir` (default `demo-capture/`) and `--diagnostics-dir` (default `.generated/ios-capture-diagnostics/`). Rerun the same command to capture again; it replaces previous output only if the directory contains its `.aid-demo-capture` marker, or is empty.

The script builds the Rust library for the iOS Simulator, generates `.generated/ios/ItemsSampleApp.xcodeproj`, creates a fresh iPhone 17 simulator, overrides the status bar to 9:41 with full battery, and deletes that simulator afterward. XCUITest drives all eight iOS scenes of `fixtures/demo/demo_tour.json`.

Output: `ios-{scene}-{checkpoint}-light.png` and `-dark.png` for every checkpoint, `ios-demo-tour.mp4`, and `manifest.json` with SHA-256 checksums. The video is an actual simulator recording in light appearance, retimed to 32 seconds. Desktop scenes are macOS-only and skipped. The app follows system appearance.

Existing tests that render views with `ImageRenderer` on macOS remain:

```sh
swift test --filter ItemsSampleAppTests
```

Validate the capture:

```sh
python3 scripts/validate_demo_media.py demo-capture/manifest.json --tour fixtures/demo/demo_tour.json --media-dir demo-capture
```

### GitHub Actions

After the workflow is on the default branch, run "iOS Demo Capture" manually from Actions with a chosen branch, or:

```sh
gh workflow run ios-demo-capture.yml --repo aid-mvvm/aid-ios --ref <branch>
```

On a pull request from the same repository, adding the `demo-capture` label also starts one capture (remove and re-add it to rerun); this works before the workflow is on the default branch. Ordinary pull requests do not run the full capture. Download the `ios-demo-capture` artifact, retained for 7 days:

```sh
gh run download <run-id> --repo aid-mvvm/aid-ios --name ios-demo-capture --dir demo-capture
```

### Durable storage

Media are artifacts and are never committed. After reviewing all screenshots and the video, and only after obtaining separate approval to publish, a maintainer manually uploads the reviewed media and manifest as public GitHub Release assets:

```sh
gh release create ios-demo-tour-<id> demo-capture/*.png demo-capture/ios-demo-tour.mp4 demo-capture/manifest.json --repo aid-mvvm/aid-ios --target <capturing-commit> --title "iOS demo tour" --notes "Reviewed iOS demo tour media" --prerelease
```

Optionally, before creating the final release, add `https` `url` fields (`https://github.com/aid-mvvm/aid-ios/releases/download/<tag>/<filename>`) to each asset in `manifest.json` and revalidate it. No workflow publishes media or has write permissions.

## Development

These commands require Xcode on macOS:

    swift build
    swift test
    CODE_SIGNING_ALLOWED=NO xcodebuild build -quiet -scheme AIDIOS -destination 'generic/platform=iOS Simulator' -derivedDataPath .build/xcode
    bash scripts/generate-sample-bindings.sh --aid-mvvm-dir /path/to/aid-mvvm && swift test --filter SampleBindingsTests

## Continuous integration

The [Swift CI](.github/workflows/swift-ci.yml) workflow runs on pull requests and pushes to main on a GitHub-hosted `macos-26` runner. It builds and tests the generic wrapper, builds for the iOS Simulator, and generates and tests bindings from aid-mvvm's sample-client-core. A lightweight `ubuntu-latest` demo-capture-checks job checks the capture tooling without running the full capture. The separate manual [iOS Demo Capture](.github/workflows/ios-demo-capture.yml) workflow runs the full capture on `macos-26`; see [Demo tour capture](#demo-tour-capture).

## Contributing

We welcome contributions! Please see our [Contributing Guide](docs/CONTRIBUTING.md) for details on how to get started.

## License

[MIT License](LICENSE)
