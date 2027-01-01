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

`Tests/SampleBindingsTests/ItemsFixtureConformanceTests.swift` replays every JSON fixture under `fixtures/items` (including `rejected_event_errors_sequence`) through the AIDIOS Swift wrapper (`ClientCoreStore` over a `ClientCoreBinding` wrapping the generated `ItemsApp`) and compares the result with the fixture. The fixtures are pinned to aid-mvvm v0.1.0.

Replay approach: for each fixture, a fresh `ItemsApp` is created, the initial state and initial navigation are checked, then steps are replayed in order — `event` inputs via `dispatch`, `effect_result` inputs via `submitEffectResult`, `api_response` inputs via `submitApiResponse`, and `close_screen` inputs via `close`. After each step the test compares state, effects, navigation, `ignored`, `cancelled_effects` when present, `queued` when present, and errors (including rejected events, which must throw and leave state unchanged). The generated Swift types are not `Codable`, so they are converted to JSON-compatible values using the fixture field names and tagged-enum shapes before comparison. The first differing step fails the test and is reported by fixture name and step index (and step label); fixtures are read-only and are never rewritten.

## Framework release

aid-ios is pinned to aid-mvvm v0.1.0, commit `b502b9f54057146b784304c79d673a4155e5982e`. See the [v0.1.0 release](https://github.com/aid-mvvm/aid-mvvm/releases/tag/v0.1.0). The pin is recorded in three places:

| Place | What it records |
| --- | --- |
| `.github/workflows/swift-ci.yml` | The tag checked out for CI and the commit that tag must point to. |
| `README.md` | This section, including the recorded source archive checksum. |
| `Examples/ItemsSampleApp/README.md` | The tag used for the sample app. |

The recorded SHA-256 of the v0.1.0 source archive is `3e3badb64deec623d9e18c3f617b5d72d340de710c2b7273215c9d47c2913175`. The archive is available from `https://github.com/aid-mvvm/aid-mvvm/releases/download/v0.1.0/aid-mvvm-v0.1.0-source.tar.gz`, with `SHA256SUMS` from the same download location. It extracts to `aid-mvvm-v0.1.0/` and contains the framework crates `aid-mvvm-core` and `aid-mvvm-router` under `crates/`, plus the root workspace files. It does not contain `samples/`.

### Pinning the framework in a consuming app

A consuming app's own client-core crate should depend on both `aid-mvvm-core` and `aid-mvvm-router` at the same Git tag, using Cargo git dependencies, with the `uniffi` feature enabled. Commit `Cargo.lock` so the exact framework code is recorded. Build and generate the app's own Swift bindings from that client-core. UniFFI and the other binding tool versions should match as well.

Alternatively, the app can download the source archive and `SHA256SUMS` into the same directory, verify with `shasum -a 256 -c SHA256SUMS` on macOS (`sha256sum -c SHA256SUMS` on Linux), and, if it wants, also compare the recorded checksum with the value recorded in aid-ios. Stop if verification fails, and only then extract the archive. Point both Cargo dependencies at the extracted crates directories. `SHA256SUMS` from the same release detects corruption, and recording the expected checksum independently adds protection.

Do not add a SwiftPM binary target or framework XCFramework. The consuming app generates its own bindings and ships its own Rust library.

### Local development

Developers can point `scripts/generate-sample-bindings.sh` at any local aid-mvvm checkout with `--aid-mvvm-dir` or `AID_MVVM_DIR`, including unreleased changes. Consuming apps can use local path dependencies without committing them.

### Updating the pin

Choose a new framework release, download and verify its source archive, and resolve the tag to its commit. Update the workflow tag and expected commit, update both READMEs including the recorded checksum, and compare the items fixtures with the new full framework checkout, copying them from `samples/sample-client-core/fixtures/items` into `fixtures/items` if they changed. Review the diff, then regenerate bindings in a clean output directory, removing stale `.generated/sample-bindings` before regenerating when needed, and run the existing development and test commands listed in the README and sample README. Open a pull request and confirm `swift-macos` passes. Consuming apps update both of their framework dependencies together and commit their lockfile.

## Development

These commands require Xcode on macOS:

    swift build
    swift test
    CODE_SIGNING_ALLOWED=NO xcodebuild build -quiet -scheme AIDIOS -destination 'generic/platform=iOS Simulator' -derivedDataPath .build/xcode
    bash scripts/generate-sample-bindings.sh --aid-mvvm-dir /path/to/aid-mvvm && swift test --filter SampleBindingsTests

## Continuous integration

The [Swift CI](.github/workflows/swift-ci.yml) workflow runs on pull requests and pushes to main on a GitHub-hosted macOS runner. It builds and tests the generic wrapper, builds for the iOS Simulator, and generates and tests bindings from aid-mvvm's sample-client-core.

## Contributing

We welcome contributions! Please see our [Contributing Guide](docs/CONTRIBUTING.md) for details on how to get started.

## License

[MIT License](LICENSE)
