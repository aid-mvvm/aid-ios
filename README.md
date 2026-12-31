# aid-ios

aid-ios is the Swift package for the AID-MVVM framework on iOS 16 or later and macOS 13 or later. The current package is a minimal placeholder that will hold the thin Swift wrapper. Each app generates its own UniFFI Swift bindings for the Rust core.

## Development

These commands require Xcode on macOS:

```bash
swift build
swift test
CODE_SIGNING_ALLOWED=NO xcodebuild build -quiet -scheme AIDIOS -destination 'generic/platform=iOS Simulator' -derivedDataPath .build/xcode
```

## Continuous integration

The [Swift CI](.github/workflows/swift-ci.yml) workflow runs on pull requests and pushes to main on a GitHub-hosted macOS runner.

## Contributing

We welcome contributions! Please see our [Contributing Guide](docs/CONTRIBUTING.md) for details on how to get started.

## License

[MIT License](LICENSE)
