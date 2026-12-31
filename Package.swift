// swift-tools-version: 6.0
import Foundation
import PackageDescription

let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let sampleBindingsFile = packageRoot + "/.generated/sample-bindings/SampleClientCoreBindings/sample_client_core.swift"
let libDir = packageRoot + "/.generated/sample-bindings/lib"

var targets: [Target] = [
    .target(
        name: "AIDIOS"
    ),
    .testTarget(
        name: "AIDIOSTests",
        dependencies: ["AIDIOS"]
    )
]

if FileManager.default.fileExists(atPath: sampleBindingsFile) {
    targets.append(contentsOf: [
        .target(
            name: "CSampleClientCoreFFI",
            path: ".generated/sample-bindings/CSampleClientCoreFFI",
            publicHeadersPath: "include"
        ),
        .target(
            name: "SampleClientCoreBindings",
            dependencies: ["CSampleClientCoreFFI"],
            path: ".generated/sample-bindings/SampleClientCoreBindings",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.unsafeFlags(["-L", libDir, "-lsample_client_core", "-Xlinker", "-rpath", "-Xlinker", libDir])]
        ),
        .testTarget(
            name: "SampleBindingsTests",
            dependencies: ["AIDIOS", "SampleClientCoreBindings"],
            path: "Tests/SampleBindingsTests"
        ),
        .target(
            name: "ItemsSampleApp",
            dependencies: ["AIDIOS", "SampleClientCoreBindings"],
            path: "Examples/ItemsSampleApp/Sources/ItemsSampleApp"
        ),
        .testTarget(
            name: "ItemsSampleAppTests",
            dependencies: ["ItemsSampleApp", "AIDIOS", "SampleClientCoreBindings"],
            path: "Examples/ItemsSampleApp/Tests/ItemsSampleAppTests"
        )
    ])
}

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
    targets: targets
)
