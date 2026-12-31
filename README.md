# aid-ios

aid-ios provides the generic SwiftPM wrapper for the AID-MVVM framework on iOS 16 or later and macOS 13 or later. The wrapper provides `ClientCoreSnapshot`, `ClientCoreBinding`, `ClientCoreStore`, and `ClientCoreError`.

Each consuming app generates its own UniFFI Swift bindings from its `<prefix>-client-core` crate and compiles the generated framework Swift files (`aid_mvvm_core.swift`, `aid_mvvm_router.swift`) in the same Swift module as the app's generated Swift bindings. aid-ios does not bundle a framework binary or XCFramework.

`ClientCoreStore` uses `ObservableObject` and `@Published` for iOS 16 compatibility and delivers observer updates on the main thread.

The package also provides `ClientCoreNavigationView` and `ClientCoreNavigationAdapter`. They render the router's current navigation state: a `NavigationStack` driven by the router stack, and sheets or full-screen covers driven by modal state. User back navigation, including swipe-back, and sheet dismissal are sent to the router as events, and the view then renders the updated navigation state. On macOS, full-screen modals are presented as sheets. The adapter does not use UIKit.

## Sample app

See [Examples/ItemsSampleApp/README.md](Examples/ItemsSampleApp/README.md) for the iOS 16+ SwiftUI sample app. Swift CI also runs `ItemsSampleAppTests` against the pinned aid-mvvm sample-client-core bindings.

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
