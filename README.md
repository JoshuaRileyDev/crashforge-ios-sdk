# CrashForge iOS SDK

CrashForge iOS SDK captures crash context on-device, stores pending crash data safely, and uploads full crash payloads to CrashForge Server on next app launch.

## Features

- Simple startup API (`CrashReporterSDK.start(...)`).
- Automatic pending crash persistence before intentional fatal test crash.
- Automatic upload of pending crash report on next launch.
- Automatic uncaught exception capture (Objective-C exception handler path).
- Optional synthetic report when previous run ended uncleanly.
- Manual helpers for testing (`submitSyntheticCrash`, `triggerFatalTestCrash`).
- Low-friction `URLSession`-based client with multipart upload helpers.

## Platform support

- iOS 15+
- macOS 12+
- Swift tools 5.9+

## Install (Swift Package Manager)

In Xcode:

1. Add package dependency.
2. Point to your `crashforge-ios-sdk` repo URL.
3. Add product `CrashReporterSDK` to your app target.

Package name and product:

- Package: `CrashReporterSDK`
- Library product: `CrashReporterSDK`

## Quick start

```swift
import CrashReporterSDK

@main
struct MyApp: App {
    init() {
        let config = CrashReporterConfig(
            baseURL: URL(string: "http://localhost:3000")!,
            appId: "com.example.MyApp",
            buildVersion: "1",
            appVersion: "1.0.0"
        )
        CrashReporterSDK.start(config: config)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
```

## Core types

- `CrashReporterConfig`
  - Server connection + app identity for every upload.
- `CrashReporterClient`
  - Low-level upload and submit methods.
- `CrashReporterRuntime`
  - App launch/exit lifecycle and pending report retry behavior.
- `CrashReporterSDK`
  - High-level singleton facade for most apps.
- `MetricKitCrashCollector`
  - MetricKit integration surface (where available).

## Automatic lifecycle behavior

When `CrashReporterSDK.start(...)` is called:

1. SDK marks current run as started (dirty flag).
2. SDK checks for pending stored crash report and attempts upload.
3. If upload succeeds, pending report is cleared.
4. SDK installs uncaught exception handler.
5. SDK registers clean-shutdown lifecycle hooks (UIKit paths).
6. If previous run looked unclean and no pending report was uploaded, SDK can emit a synthetic diagnostic crash event.

## Crash submission API

### Submit explicit crash payload

```swift
let client = CrashReporterClient(config: config)
let response = try await client.submitCrash(
    binaryImages: [
        CrashBinaryImage(name: "MyApp", uuid: nil, loadAddress: "0x100000000", path: nil)
    ],
    frames: [
        CrashFrame(index: 0, imageName: "MyApp", address: "0x100001234", symbol: "myFunction")
    ],
    exceptionType: "MANUAL_TEST",
    terminationReason: "Manual verification"
)
print(response.crashId)
```

### Upload dSYM

```swift
let dsymResponse = try await client.uploadDSYM(zipFileURL: dsymZipURL)
print(dsymResponse.message)
```

### Upload source archive (zip mode)

```swift
let sourceResponse = try await client.uploadSourceArchive(zipFileURL: sourceZipURL)
print(sourceResponse.message)
```

## Testing helpers

### Trigger fatal test crash

```swift
CrashReporterSDK.triggerFatalTestCrash()
```

This records a pending report immediately, then calls `fatalError`.
On next app launch, SDK attempts upload of the full pending report.

### Submit synthetic crash without app termination

```swift
let result = try await CrashReporterSDK.submitSyntheticCrash()
print(result.crashId)
```

## Integration notes

- `appId` should usually match your bundle identifier (`PRODUCT_BUNDLE_IDENTIFIER`).
- `buildVersion` should match `CFBundleVersion` for server-side dSYM/build matching.
- In production, use HTTPS server URL.
- The server must already have matching dSYM uploaded for symbolication quality.

## Error handling

The client throws:

- `CrashReporterError.invalidResponse`
- `CrashReporterError.badStatusCode(Int, String)`

Recommendation:

- Treat reporting failures as non-fatal.
- Keep app functionality independent from telemetry upload health.

## Server compatibility

This SDK is built for CrashForge Server `v1` API endpoints:

- `POST /v1/dsyms`
- `POST /v1/sources`
- `POST /v1/crashes`

## Local development

Run tests:

```bash
swift test
```

If developing in a monorepo with the server:

- Start server at `http://localhost:3000`
- Point `CrashReporterConfig.baseURL` to that URL
- Use the sample app to validate end-to-end flow

## Release checklist

1. Bump package semantic version tag.
2. Update changelog/release notes.
3. Verify `swift test` passes.
4. Validate with a real app target on simulator/device.
5. Tag and publish release for SPM consumers.
