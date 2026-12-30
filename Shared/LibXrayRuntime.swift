import Foundation
import LibXray

// MARK: - LibXray API v3 Runtime Wrapper

public enum LibXrayRuntimeError: LocalizedError, Sendable {
    case invalidJSON
    case invalidResponse
    case invocationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidJSON:
            return "Не удалось сформировать запрос к LibXray"
        case .invalidResponse:
            return "LibXray вернул некорректный ответ"
        case .invocationFailed(let message):
            return message
        }
    }
}

public struct LibXrayPingItem: Encodable, Sendable {
    public let xrayJson: String
    public let outboundTag: String?

    public init(xrayJson: String, outboundTag: String? = "proxy") {
        self.xrayJson = xrayJson
        self.outboundTag = outboundTag
    }
}

public struct LibXrayPingResult: Decodable, Sendable {
    public let success: Bool
    public let delay: Int
    public let error: String?
}

/// Thread-safe Swift wrapper around `LibXrayInvoke` (API v3).
public enum LibXrayRuntime {
    private static let apiVersion = 3
    private static let lock = NSLock()

    public static func coreVersion() throws -> String {
        let response: VersionResponse = try invoke(method: .xrayVersion)
        return response.version
    }

    public static func isRunning() throws -> Bool {
        let response: StateResponse = try invoke(method: .getXrayState)
        return response.running
    }

    public static func start(configJSON: String) throws {
        let _: EmptyResponse = try invoke(
            method: .runXray,
            payload: ConfigRequest(xrayJson: configJSON)
        )
    }

    public static func stop() throws {
        let _: EmptyResponse = try invoke(method: .stopXray)
    }

    public static func test(configJSON: String) throws {
        let _: EmptyResponse = try invoke(
            method: .testXray,
            payload: ConfigRequest(xrayJson: configJSON)
        )
    }

    public static func freePorts(count: Int) throws -> [Int] {
        let response: PortsResponse = try invoke(
            method: .getFreePorts,
            payload: FreePortsRequest(count: count)
        )
        return response.ports
    }

    public static func pingBatch(
        items: [LibXrayPingItem],
        timeoutSeconds: Int = 5,
        url: String = AppBrand.defaultTestURL
    ) throws -> [LibXrayPingResult] {
        let response: PingBatchResponse = try invoke(
            method: .pingBatch,
            payload: PingBatchRequest(configs: items, timeout: timeoutSeconds, url: url)
        )
        return response.results
    }

    // MARK: Private Invoke Machinery

    private static func invoke<Response: Decodable>(method: Method) throws -> Response {
        try perform(EmptyEnvelope(apiVersion: apiVersion, method: method), method: method)
    }

    private static func invoke<Payload: Encodable, Response: Decodable>(
        method: Method,
        payload: Payload
    ) throws -> Response {
        try perform(PayloadEnvelope(apiVersion: apiVersion, method: method, payload: payload), method: method)
    }

    private static func perform<Request: Encodable, Response: Decodable>(
        _ request: Request,
        method: Method
    ) throws -> Response {
        lock.lock()
        defer { lock.unlock() }

        guard let reqData = try? JSONEncoder().encode(request),
              let reqString = String(data: reqData, encoding: .utf8) else {
            throw LibXrayRuntimeError.invalidJSON
        }

        let respString = LibXrayInvoke(reqString)
        guard let respData = respString.data(using: .utf8),
              let envelope = try? JSONDecoder().decode(ResponseEnvelope<Response>.self, from: respData) else {
            throw LibXrayRuntimeError.invalidResponse
        }

        guard envelope.success else {
            let msg = envelope.error?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw LibXrayRuntimeError.invocationFailed(
                (msg?.isEmpty == false ? msg! : "Ошибка LibXray: \(method.rawValue)")
            )
        }
        guard let data = envelope.data else {
            throw LibXrayRuntimeError.invalidResponse
        }
        return data
    }
}

private extension LibXrayRuntime {
    enum Method: String, Encodable {
        case getFreePorts
        case pingBatch
        case testXray
        case runXray
        case stopXray
        case xrayVersion
        case getXrayState
    }

    struct EmptyEnvelope: Encodable {
        let apiVersion: Int
        let method: Method
    }

    struct PayloadEnvelope<Payload: Encodable>: Encodable {
        let apiVersion: Int
        let method: Method
        let payload: Payload
    }

    struct ResponseEnvelope<Response: Decodable>: Decodable {
        let success: Bool
        let data: Response?
        let error: String?
    }

    struct ConfigRequest: Encodable {
        let xrayJson: String
    }

    struct FreePortsRequest: Encodable {
        let count: Int
    }

    struct PortsResponse: Decodable {
        let ports: [Int]
    }

    struct PingBatchRequest: Encodable {
        let configs: [LibXrayPingItem]
        let timeout: Int
        let url: String
    }

    struct PingBatchResponse: Decodable {
        let results: [LibXrayPingResult]
    }

    struct VersionResponse: Decodable {
        let version: String
    }

    struct StateResponse: Decodable {
        let running: Bool
    }

    struct EmptyResponse: Decodable {}
}
