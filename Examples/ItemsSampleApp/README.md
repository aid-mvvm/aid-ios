# Items Sample App

`Examples/ItemsSampleApp` is an iOS 16+ SwiftUI sample app using the shared items reference feature from aid-mvvm (`ItemsApp` and `ItemsStateObserver` via UniFFI) through `ClientCoreStore` and `ClientCoreNavigationView`.

It demonstrates list and detail navigation, loading, empty, error, and success states, deep links such as `aid://items/detail?id=item-2`, and byte-only transport where Rust builds `ApiRequest` values and parses `ApiResponse` bytes.

Generated bindings are not committed. To build and run tests locally on macOS with Xcode, generate sample bindings from aid-mvvm at commit `8b4be82365eee9c3debb8076350a6ed7fe113a3b` and run the sample app tests:

    bash scripts/generate-sample-bindings.sh --aid-mvvm-dir /path/to/aid-mvvm
    swift test --filter ItemsSampleAppTests

The iOS 16+ SwiftUI App entry point is `App/ItemsSampleAppMain.swift`.
