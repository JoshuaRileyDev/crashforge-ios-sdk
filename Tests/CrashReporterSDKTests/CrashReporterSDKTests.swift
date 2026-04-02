import XCTest
@testable import CrashReporterSDK

final class CrashReporterSDKTests: XCTestCase {
    func testConfigBuilds() {
        let config = CrashReporterConfig(
            baseURL: URL(string: "http://localhost:3000")!,
            appId: "com.example.app",
            buildVersion: "123"
        )

        XCTAssertEqual(config.appId, "com.example.app")
        XCTAssertEqual(config.buildVersion, "123")
    }
}
