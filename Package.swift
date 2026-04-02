// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CrashReporterSDK",
    platforms: [
        .iOS(.v15),
        .macOS(.v12)
    ],
    products: [
        .library(name: "CrashReporterSDK", targets: ["CrashReporterSDK"])
    ],
    targets: [
        .target(name: "CrashReporterSDK"),
        .testTarget(name: "CrashReporterSDKTests", dependencies: ["CrashReporterSDK"])
    ]
)
