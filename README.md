# aid-ios

aid-ios provides the generic SwiftPM wrapper for the AID-MVVM framework on iOS 16 or later and macOS 13 or later. The wrapper provides `ClientCoreSnapshot`, `ClientCoreBinding`, `ClientCoreStore`, and `ClientCoreError`.

Each consuming app generates its own UniFFI Swift bindings from its `<prefix>-client-core` crate and compiles the generated framework Swift files (`aid_mvvm_core.swift`, `aid_mvvm_router.swift`) in the same Swift module as the app's generated Swift bindings. aid-ios does not bundle a framework binary or XCFramework.

`ClientCoreStore` uses `ObservableObject` and `@Published` for iOS 16 compatibility and delivers observer updates on the main thread.

The package also provides `ClientCoreNavigationView` and `ClientCoreNavigationAdapter`. They render the router's current navigation state: a `NavigationStack` driven by the router stack, and sheets or full-screen covers driven by modal state. User back navigation, including swipe-back, and sheet dismissal are sent to the router as events, and the view then renders the updated navigation state. On macOS, full-screen modals are presented as sheets. The adapter does not use UIKit.

## Sample app

See [Examples/ItemsSampleApp/README.md](Examples/ItemsSampleApp/README.md) for the iOS 16+ SwiftUI sample app. Swift CI also runs `ItemsSampleAppTests` against the pinned aid-mvvm sample-client-core bindings.

## Fixture conformance tests

`Tests/SampleBindingsTests/ItemsFixtureConformanceTests.swift` replays every JSON fixture under `fixtures/items` (including `rejected_event_errors_sequence`) through the AIDIOS Swift wrapper (`ClientCoreStore` over a `ClientCoreBinding` wrapping the generated `ItemsApp`) and compares the result with the fixture. The fixtures are pinned to aid-mvvm commit `bc357d60a671a27897cec9cd2936caea41413cae`. The existing CI bindings checkout may still use an earlier commit.

Replay approach: for each fixture, a fresh `ItemsApp` is created, the initial state and initial navigation are checked, then steps are replayed in order — `event` inputs via `dispatch`, `effect_result` inputs via `submitEffectResult`, `api_response` inputs via `submitApiResponse`, and `close_screen` inputs via `close`. After each step the test compares state, effects, navigation, `ignored`, `cancelled_effects` when present, `queued` when present, and errors (including rejected events, which must throw and leave state unchanged). The generated Swift types are not `Codable`, so they are converted to JSON-compatible values using the fixture field names and tagged-enum shapes before comparison. The first differing step fails the test and is reported by fixture name and step index (and step label); fixtures are read-only and are never rewritten.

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
