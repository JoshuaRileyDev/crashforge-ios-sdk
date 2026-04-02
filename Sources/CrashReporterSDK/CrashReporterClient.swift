import Foundation

public struct CrashReporterConfig: Sendable {
    public var baseURL: URL
    public var appId: String
    public var buildVersion: String
    public var appVersion: String?
    public var session: URLSession
    
    public init(
        baseURL: URL,
        appId: String,
        buildVersion: String,
        appVersion: String? = nil,
        session: URLSession = .shared
    ) {
        self.baseURL = baseURL
        self.appId = appId
        self.buildVersion = buildVersion
        self.appVersion = appVersion
        self.session = session
    }
}

public struct CrashBinaryImage: Codable, Sendable {
    public var name: String
    public var uuid: String?
    public var loadAddress: String?
    public var path: String?

    public init(name: String, uuid: String? = nil, loadAddress: String? = nil, path: String? = nil) {
        self.name = name
        self.uuid = uuid
        self.loadAddress = loadAddress
        self.path = path
    }
}

public struct CrashFrame: Codable, Sendable {
    public var index: Int
    public var imageName: String
    public var address: String
    public var symbol: String?

    public init(index: Int, imageName: String, address: String, symbol: String? = nil) {
        self.index = index
        self.imageName = imageName
        self.address = address
        self.symbol = symbol
    }
}

public struct CrashPayload: Codable, Sendable {
    public var appId: String
    public var buildVersion: String
    public var appVersion: String?
    public var deviceModel: String?
    public var osVersion: String?
    public var timestamp: String
    public var incidentIdentifier: String?
    public var crashedThread: Int?
    public var exceptionType: String?
    public var exceptionCodes: String?
    public var terminationReason: String?
    public var rawReport: String?
    public var binaryImages: [CrashBinaryImage]
    public var frames: [CrashFrame]
    public var metadata: [String: String]?

    public init(
        appId: String,
        buildVersion: String,
        appVersion: String? = nil,
        deviceModel: String? = nil,
        osVersion: String? = nil,
        timestamp: String = ISO8601DateFormatter().string(from: Date()),
        incidentIdentifier: String? = nil,
        crashedThread: Int? = nil,
        exceptionType: String? = nil,
        exceptionCodes: String? = nil,
        terminationReason: String? = nil,
        rawReport: String? = nil,
        metadata: [String: String]? = nil,
        binaryImages: [CrashBinaryImage],
        frames: [CrashFrame]
    ) {
        self.appId = appId
        self.buildVersion = buildVersion
        self.appVersion = appVersion
        self.deviceModel = deviceModel
        self.osVersion = osVersion
        self.timestamp = timestamp
        self.incidentIdentifier = incidentIdentifier
        self.crashedThread = crashedThread
        self.exceptionType = exceptionType
        self.exceptionCodes = exceptionCodes
        self.terminationReason = terminationReason
        self.rawReport = rawReport
        self.metadata = metadata
        self.binaryImages = binaryImages
        self.frames = frames
    }
}

public struct UploadDSYMResponse: Codable, Sendable {
    public var message: String
}

public struct UploadSourceResponse: Codable, Sendable {
    public var message: String
}

public struct SubmitCrashResponse: Codable, Sendable {
    public var message: String
    public var crashId: String
}

public enum CrashReporterError: Error {
    case invalidResponse
    case badStatusCode(Int, String)
}

public final class CrashReporterClient: @unchecked Sendable {
    private let config: CrashReporterConfig
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(config: CrashReporterConfig) {
        self.config = config
    }

    public func uploadDSYM(zipData: Data, filename: String = "app.dSYM.zip") async throws -> UploadDSYMResponse {
        let endpoint = makeEndpoint("/v1/dsyms")
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"

        let boundary = "Boundary-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = makeMultipartBody(
            boundary: boundary,
            fields: [
                "appId": config.appId,
                "buildVersion": config.buildVersion
            ],
            fileFieldName: "dsym",
            filename: filename,
            fileData: zipData,
            mimeType: "application/zip"
        )

        let (data, response) = try await config.session.data(for: request)
        try validate(response: response, data: data)
        return try decoder.decode(UploadDSYMResponse.self, from: data)
    }

    public func uploadDSYM(zipFileURL: URL) async throws -> UploadDSYMResponse {
        let data = try Data(contentsOf: zipFileURL)
        return try await uploadDSYM(zipData: data, filename: zipFileURL.lastPathComponent)
    }

    public func uploadSourceArchive(zipData: Data, filename: String = "source.zip") async throws -> UploadSourceResponse {
        let endpoint = makeEndpoint("/v1/sources")
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"

        let boundary = "Boundary-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = makeMultipartBody(
            boundary: boundary,
            fields: [
                "appId": config.appId,
                "buildVersion": config.buildVersion
            ],
            fileFieldName: "sources",
            filename: filename,
            fileData: zipData,
            mimeType: "application/zip"
        )

        let (data, response) = try await config.session.data(for: request)
        try validate(response: response, data: data)
        return try decoder.decode(UploadSourceResponse.self, from: data)
    }

    public func uploadSourceArchive(zipFileURL: URL) async throws -> UploadSourceResponse {
        let data = try Data(contentsOf: zipFileURL)
        return try await uploadSourceArchive(zipData: data, filename: zipFileURL.lastPathComponent)
    }

    public func submitCrash(payload: CrashPayload) async throws -> SubmitCrashResponse {
        let endpoint = makeEndpoint("/v1/crashes")
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(payload)

        let (data, response) = try await config.session.data(for: request)
        try validate(response: response, data: data)
        return try decoder.decode(SubmitCrashResponse.self, from: data)
    }

    public func submitCrash(
        binaryImages: [CrashBinaryImage],
        frames: [CrashFrame],
        incidentIdentifier: String? = nil,
        crashedThread: Int? = nil,
        exceptionType: String? = nil,
        exceptionCodes: String? = nil,
        terminationReason: String? = nil,
        rawReport: String? = nil,
        metadata: [String: String]? = nil,
        deviceModel: String? = nil,
        osVersion: String? = nil
    ) async throws -> SubmitCrashResponse {
        let payload = CrashPayload(
            appId: config.appId,
            buildVersion: config.buildVersion,
            appVersion: config.appVersion,
            deviceModel: deviceModel,
            osVersion: osVersion,
            incidentIdentifier: incidentIdentifier,
            crashedThread: crashedThread,
            exceptionType: exceptionType,
            exceptionCodes: exceptionCodes,
            terminationReason: terminationReason,
            rawReport: rawReport,
            metadata: metadata,
            binaryImages: binaryImages,
            frames: frames
        )

        return try await submitCrash(payload: payload)
    }

    private func validate(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw CrashReporterError.invalidResponse
        }

        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? "<empty body>"
            throw CrashReporterError.badStatusCode(http.statusCode, body)
        }
    }

    private func makeEndpoint(_ path: String) -> URL {
        let normalizedPath = path.hasPrefix("/") ? path : "/\(path)"
        guard let endpoint = URL(string: normalizedPath, relativeTo: config.baseURL)?.absoluteURL else {
            preconditionFailure("Invalid endpoint path: \(path)")
        }
        return endpoint
    }

    private func makeMultipartBody(
        boundary: String,
        fields: [String: String],
        fileFieldName: String,
        filename: String,
        fileData: Data,
        mimeType: String
    ) -> Data {
        var data = Data()
        let crlf = "\r\n"

        for (key, value) in fields {
            data.append("--\(boundary)\(crlf)")
            data.append("Content-Disposition: form-data; name=\"\(key)\"\(crlf)\(crlf)")
            data.append("\(value)\(crlf)")
        }

        data.append("--\(boundary)\(crlf)")
        data.append("Content-Disposition: form-data; name=\"\(fileFieldName)\"; filename=\"\(filename)\"\(crlf)")
        data.append("Content-Type: \(mimeType)\(crlf)\(crlf)")
        data.append(fileData)
        data.append(crlf)
        data.append("--\(boundary)--\(crlf)")

        return data
    }
}

private extension Data {
    mutating func append(_ string: String) {
        if let bytes = string.data(using: .utf8) {
            append(bytes)
        }
    }
}
