import Foundation

public struct CrashRuntimeMetadata: Sendable {
    public var deviceModel: String?
    public var osVersion: String?

    public init(deviceModel: String? = nil, osVersion: String? = nil) {
        self.deviceModel = deviceModel
        self.osVersion = osVersion
    }
}

public protocol CrashStateStore: Sendable {
    func didPreviousRunEndUncleanly() -> Bool
    func markCurrentRunStarted()
    func markCurrentRunEndedCleanly()
}

public struct PendingCrashReport: Codable, Sendable {
    public var timestamp: String
    public var exceptionType: String?
    public var terminationReason: String?
    public var rawReport: String
    public var frames: [CrashFrame]
    public var binaryImages: [CrashBinaryImage]
    public var metadata: [String: String]?

    public init(
        timestamp: String = ISO8601DateFormatter().string(from: Date()),
        exceptionType: String?,
        terminationReason: String?,
        rawReport: String,
        frames: [CrashFrame],
        binaryImages: [CrashBinaryImage],
        metadata: [String: String]? = nil
    ) {
        self.timestamp = timestamp
        self.exceptionType = exceptionType
        self.terminationReason = terminationReason
        self.rawReport = rawReport
        self.frames = frames
        self.binaryImages = binaryImages
        self.metadata = metadata
    }
}

public protocol PendingCrashStore: Sendable {
    func loadPendingCrash() -> PendingCrashReport?
    func savePendingCrash(_ report: PendingCrashReport)
    func clearPendingCrash()
}

public final class UserDefaultsCrashStateStore: CrashStateStore, @unchecked Sendable {
    private let defaults: UserDefaults
    private let runKey: String

    public init(defaults: UserDefaults = .standard, runKey: String = "CrashReporterSDK.runDirty") {
        self.defaults = defaults
        self.runKey = runKey
    }

    public func didPreviousRunEndUncleanly() -> Bool {
        defaults.bool(forKey: runKey)
    }

    public func markCurrentRunStarted() {
        defaults.set(true, forKey: runKey)
    }

    public func markCurrentRunEndedCleanly() {
        defaults.set(false, forKey: runKey)
    }
}

public actor CrashReporterRuntime {
    private let client: CrashReporterClient
    private let stateStore: CrashStateStore
    private let pendingCrashStore: PendingCrashStore?
    private let metadataProvider: @Sendable () -> CrashRuntimeMetadata
    private let sendSyntheticOnUncleanExit: Bool

    public init(
        client: CrashReporterClient,
        stateStore: CrashStateStore = UserDefaultsCrashStateStore(),
        pendingCrashStore: PendingCrashStore? = nil,
        metadataProvider: @escaping @Sendable () -> CrashRuntimeMetadata = { CrashRuntimeMetadata() },
        sendSyntheticOnUncleanExit: Bool = true
    ) {
        self.client = client
        self.stateStore = stateStore
        self.pendingCrashStore = pendingCrashStore
        self.metadataProvider = metadataProvider
        self.sendSyntheticOnUncleanExit = sendSyntheticOnUncleanExit
    }

    @discardableResult
    public func appDidLaunch() async -> Bool {
        let hadUncleanExit = stateStore.didPreviousRunEndUncleanly()
        stateStore.markCurrentRunStarted()

        var uploadedPending = false
        if let pending = pendingCrashStore?.loadPendingCrash() {
            let metadata = metadataProvider()
            do {
                _ = try await client.submitCrash(
                    binaryImages: pending.binaryImages,
                    frames: pending.frames,
                    incidentIdentifier: nil,
                    crashedThread: nil,
                    exceptionType: pending.exceptionType ?? "PENDING_CRASH_REPORT",
                    exceptionCodes: nil,
                    terminationReason: pending.terminationReason,
                    rawReport: pending.rawReport,
                    metadata: pending.metadata,
                    deviceModel: metadata.deviceModel,
                    osVersion: metadata.osVersion
                )
                pendingCrashStore?.clearPendingCrash()
                uploadedPending = true
            } catch {
                // Keep pending report for retry on next launch.
            }
        }

        guard hadUncleanExit else { return uploadedPending }
        guard sendSyntheticOnUncleanExit else { return true }
        guard !uploadedPending else { return true }

        let metadata = metadataProvider()
        do {
            _ = try await client.submitCrash(
                binaryImages: [],
                frames: [],
                exceptionType: "PREVIOUS_RUN_UNCLEAN_EXIT",
                terminationReason: "App did not mark previous run as clean. This usually indicates a crash or force-quit.",
                rawReport: "Synthetic report generated on next launch.",
                deviceModel: metadata.deviceModel,
                osVersion: metadata.osVersion
            )
        } catch {
            // Non-fatal: app functionality should continue if reporting fails.
        }

        return true
    }

    public func appDidEndCleanly() {
        stateStore.markCurrentRunEndedCleanly()
    }

    public func savePendingCrashReport(_ report: PendingCrashReport) {
        pendingCrashStore?.savePendingCrash(report)
    }

    @discardableResult
    public func submitRawCrashReport(
        _ report: String,
        exceptionType: String,
        frames: [CrashFrame],
        binaryImages: [CrashBinaryImage],
        incidentIdentifier: String? = nil,
        terminationReason: String? = nil
    ) async throws -> SubmitCrashResponse {
        let metadata = metadataProvider()

        return try await client.submitCrash(
            binaryImages: binaryImages,
            frames: frames,
            incidentIdentifier: incidentIdentifier,
            exceptionType: exceptionType,
            terminationReason: terminationReason,
            rawReport: report,
            deviceModel: metadata.deviceModel,
            osVersion: metadata.osVersion
        )
    }
}
