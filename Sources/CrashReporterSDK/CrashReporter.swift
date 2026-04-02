import Foundation

#if canImport(UIKit)
import UIKit
#endif
#if canImport(MachO)
import MachO
#endif

private final class FilePendingCrashStore: PendingCrashStore, @unchecked Sendable {
    private let fileURL: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let lock = NSLock()

    init(appId: String, buildVersion: String) {
        let safeApp = appId.replacingOccurrences(of: "/", with: "_")
        let safeBuild = buildVersion.replacingOccurrences(of: "/", with: "_")

        let baseDir: URL
        if let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            baseDir = appSupport
        } else {
            baseDir = URL(fileURLWithPath: NSTemporaryDirectory())
        }

        let sdkDir = baseDir
            .appendingPathComponent("CrashReporterSDK", isDirectory: true)
            .appendingPathComponent(safeApp, isDirectory: true)
        try? FileManager.default.createDirectory(at: sdkDir, withIntermediateDirectories: true, attributes: nil)
        self.fileURL = sdkDir.appendingPathComponent("pending-\(safeBuild).json")
    }

    func loadPendingCrash() -> PendingCrashReport? {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return try? decoder.decode(PendingCrashReport.self, from: data)
    }

    func savePendingCrash(_ report: PendingCrashReport) {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? encoder.encode(report) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }

    func clearPendingCrash() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: fileURL)
    }
}

private final class ExceptionRecorder: @unchecked Sendable {
    private let store: PendingCrashStore
    private let appBinaryName: String

    init(store: PendingCrashStore, appBinaryName: String) {
        self.store = store
        self.appBinaryName = appBinaryName
    }

    func record(exception: NSException) {
        let symbols = exception.callStackSymbols
        let frames = parseCallStackSymbols(symbols, fallbackImage: appBinaryName)
        let report = PendingCrashReport(
            exceptionType: exception.name.rawValue,
            terminationReason: exception.reason,
            rawReport: symbols.joined(separator: "\n"),
            frames: frames,
            binaryImages: collectBinaryImages(for: frames, fallbackAppBinary: appBinaryName),
            metadata: ["captureMode": "uncaught_exception"]
        )
        store.savePendingCrash(report)
    }

    func recordTestCrash(message: String) {
        let symbols = Thread.callStackSymbols
        let frames = parseCallStackSymbols(symbols, fallbackImage: appBinaryName)
        let report = PendingCrashReport(
            exceptionType: "FATAL_TEST_CRASH",
            terminationReason: message,
            rawReport: symbols.joined(separator: "\n"),
            frames: frames,
            binaryImages: collectBinaryImages(for: frames, fallbackAppBinary: appBinaryName),
            metadata: ["captureMode": "pre_fatal_error_test"]
        )
        store.savePendingCrash(report)
    }
}

private var sharedExceptionRecorder: ExceptionRecorder?

private func crashReporterUncaughtExceptionHandler(_ exception: NSException) {
    sharedExceptionRecorder?.record(exception: exception)
}

private func parseCallStackSymbols(_ symbols: [String], fallbackImage: String) -> [CrashFrame] {
    var frames: [CrashFrame] = []
    frames.reserveCapacity(symbols.count)

    for (index, line) in symbols.enumerated() {
        let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        if tokens.count >= 3, tokens[2].hasPrefix("0x") {
            frames.append(
                CrashFrame(
                    index: index,
                    imageName: tokens[1].isEmpty ? fallbackImage : tokens[1],
                    address: tokens[2],
                    symbol: tokens.count >= 4 ? tokens[3] : nil
                )
            )
        } else {
            frames.append(
                CrashFrame(
                    index: index,
                    imageName: fallbackImage,
                    address: "0x0",
                    symbol: line
                )
            )
        }
    }

    return frames
}

private func collectBinaryImages(for frames: [CrashFrame], fallbackAppBinary: String) -> [CrashBinaryImage] {
    let neededImages = Set(frames.map(\.imageName))
    let loaded = loadedBinaryImages()
    let filtered = loaded.filter { neededImages.contains($0.name) }
    if !filtered.isEmpty {
        return filtered
    }

    if let appImage = loaded.first(where: { $0.name == fallbackAppBinary }) {
        return [appImage]
    }

    return [CrashBinaryImage(name: fallbackAppBinary, uuid: nil, loadAddress: nil, path: Bundle.main.executablePath)]
}

private func loadedBinaryImages() -> [CrashBinaryImage] {
    #if canImport(MachO)
    var results: [CrashBinaryImage] = []
    let count = _dyld_image_count()
    results.reserveCapacity(Int(count))

    for i in 0..<count {
        guard let cPath = _dyld_get_image_name(i) else { continue }
        let path = String(cString: cPath)
        let name = URL(fileURLWithPath: path).lastPathComponent

        var loadAddress: String?
        if let header = _dyld_get_image_header(i) {
            let raw = UInt(bitPattern: header)
            loadAddress = String(format: "0x%llx", UInt64(raw))
        }

        results.append(
            CrashBinaryImage(
                name: name,
                uuid: nil,
                loadAddress: loadAddress,
                path: path
            )
        )
    }

    return results
    #else
    return []
    #endif
}

public final class CrashReporterSDK: @unchecked Sendable {
    public static let shared = CrashReporterSDK()

    private var runtime: CrashReporterRuntime?
    private var client: CrashReporterClient?
    private var exceptionRecorder: ExceptionRecorder?
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var started = false
    private let lock = NSLock()

    private init() {}

    public static func start(config: CrashReporterConfig, sendSyntheticOnUncleanExit: Bool = true) {
        shared.startInternal(config: config, sendSyntheticOnUncleanExit: sendSyntheticOnUncleanExit)
    }

    public static func triggerFatalTestCrash(message: String = "Intentional crash for crash pipeline testing") -> Never {
        shared.exceptionRecorder?.recordTestCrash(message: message)
        fatalError(message)
    }

    public static func submitSyntheticCrash() async throws -> SubmitCrashResponse {
        guard let runtime = shared.runtime else {
            throw CrashReporterError.invalidResponse
        }

        return try await runtime.submitRawCrashReport(
            "Manually generated synthetic report for wiring test.",
            exceptionType: "SYNTHETIC_TEST",
            frames: [
                CrashFrame(index: 0, imageName: currentAppBinaryName(), address: "0x100000000", symbol: "testSymbol")
            ],
            binaryImages: [
                CrashBinaryImage(name: currentAppBinaryName(), uuid: nil, loadAddress: "0x100000000", path: Bundle.main.executablePath)
            ],
            terminationReason: "Manual test"
        )
    }

    public static func markAppEndedCleanly() {
        guard let runtime = shared.runtime else { return }
        Task {
            await runtime.appDidEndCleanly()
        }
    }

    private func startInternal(config: CrashReporterConfig, sendSyntheticOnUncleanExit: Bool) {
        lock.lock()
        if started {
            lock.unlock()
            return
        }

        let client = CrashReporterClient(config: config)
        let pendingStore = FilePendingCrashStore(appId: config.appId, buildVersion: config.buildVersion)
        let runtimeMetadata: CrashRuntimeMetadata
        #if canImport(UIKit)
        if Thread.isMainThread {
            runtimeMetadata = CrashRuntimeMetadata(
                deviceModel: UIDevice.current.model,
                osVersion: UIDevice.current.systemVersion
            )
        } else {
            var metadata = CrashRuntimeMetadata()
            DispatchQueue.main.sync {
                metadata = CrashRuntimeMetadata(
                    deviceModel: UIDevice.current.model,
                    osVersion: UIDevice.current.systemVersion
                )
            }
            runtimeMetadata = metadata
        }
        #else
        runtimeMetadata = CrashRuntimeMetadata()
        #endif

        let runtime = CrashReporterRuntime(
            client: client,
            pendingCrashStore: pendingStore,
            metadataProvider: { runtimeMetadata },
            sendSyntheticOnUncleanExit: sendSyntheticOnUncleanExit
        )

        let recorder = ExceptionRecorder(store: pendingStore, appBinaryName: currentAppBinaryName())

        self.client = client
        self.runtime = runtime
        self.exceptionRecorder = recorder
        sharedExceptionRecorder = recorder
        NSSetUncaughtExceptionHandler(crashReporterUncaughtExceptionHandler)
        started = true
        lock.unlock()

        #if canImport(UIKit)
        registerLifecycleObservers()
        #endif

        Task {
            _ = await runtime.appDidLaunch()
        }
    }

    #if canImport(UIKit)
    private func registerLifecycleObservers() {
        let center = NotificationCenter.default
        let background = center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { _ in
            CrashReporterSDK.markAppEndedCleanly()
        }

        let terminate = center.addObserver(
            forName: UIApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { _ in
            CrashReporterSDK.markAppEndedCleanly()
        }

        lifecycleObservers.append(background)
        lifecycleObservers.append(terminate)
    }
    #endif
}

private func currentAppBinaryName() -> String {
    if let executable = Bundle.main.executableURL?.lastPathComponent, !executable.isEmpty {
        return executable
    }

    if let bundleName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String, !bundleName.isEmpty {
        return bundleName
    }

    return "AppBinary"
}
