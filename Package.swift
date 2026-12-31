// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AIDIOS",
    platforms: [
        .iOS(.v16),
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "AIDIOS",
            targets: ["AIDIOS"]
        )
    ],
    targets: [
        .target(
            name: "AIDIOS"
        ),
        .testTarget(
            name: "AIDIOSTests",
            dependencies: ["AIDIOS"]
        )
    ]
)
