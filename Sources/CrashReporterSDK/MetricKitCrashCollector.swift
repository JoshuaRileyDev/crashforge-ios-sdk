import Foundation

#if canImport(MetricKit) && canImport(UIKit)
import MetricKit
import UIKit

@available(iOS 14.0, *)
public final class MetricKitCrashCollector: NSObject, MXMetricManagerSubscriber {
    private let runtime: CrashReporterRuntime

    public init(runtime: CrashReporterRuntime) {
        self.runtime = runtime
        super.init()
    }

    public func start() {
        MXMetricManager.shared.add(self)
    }

    public func stop() {
        MXMetricManager.shared.remove(self)
    }

    public func didReceive(_ payloads: [MXMetricPayload]) {
        // Not used for crash reporting, but required by MXMetricManagerSubscriber.
    }

    public func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            Task {
                do {
                    try await runtime.submitRawCrashReport(
                        String(describing: payload),
                        exceptionType: "MXDiagnosticPayload",
                        frames: [],
                        binaryImages: [],
                        incidentIdentifier: nil,
                        terminationReason: "Delivered by MetricKit"
                    )
                } catch {
                    // Keep MetricKit callback non-fatal if upload fails.
                }
            }
        }
    }
}

@available(iOS 14.0, *)
public func makeDefaultRuntime(client: CrashReporterClient) -> CrashReporterRuntime {
    CrashReporterRuntime(
        client: client,
        metadataProvider: {
            CrashRuntimeMetadata(
                deviceModel: UIDevice.current.model,
                osVersion: UIDevice.current.systemVersion
            )
        }
    )
}
#endif
