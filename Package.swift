// swift-tools-version: 6.0
import Foundation
import PackageDescription

let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let sampleBindingsFile = packageRoot + "/.generated/sample-bindings/SampleClientCoreBindings/sample_client_core.swift"
let libDir = packageRoot + "/.generated/sample-bindings/lib"
let useIOSSimulator = FileManager.default.fileExists(atPath: packageRoot + "/.generated/sample-bindings/use-ios-simulator")
let iosSimulatorLibPath = packageRoot + "/.generated/sample-bindings/ios-lib/libsample_client_core.a"

var products: [Product] = [
    .library(
        name: "AIDIOS",
        targets: ["AIDIOS"]
    )
]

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
    products.append(
        .library(name: "ItemsSampleApp", targets: ["ItemsSampleApp"])
    )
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
            linkerSettings: useIOSSimulator ? [.unsafeFlags([iosSimulatorLibPath]), .linkedLibrary("c"), .linkedLibrary("resolv"), .linkedLibrary("iconv"), .linkedFramework("Security"), .linkedFramework("CoreFoundation"), .linkedFramework("SystemConfiguration")] : [.unsafeFlags(["-L", libDir, "-lsample_client_core", "-Xlinker", "-rpath", "-Xlinker", libDir])]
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
    products: products,
    targets: targets
)
