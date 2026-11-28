import Foundation

public enum TonerState: String, Codable, Sendable, Equatable {
    case ok, low, empty, unknown
}

public struct DeviceStatus: Codable, Sendable, Equatable {
    public static let version = "v1"
    public static let variableKeys: [(key: String, variable: String)] = [
        ("eco", "ECONOMODE"), ("density", "DENSITY"), ("sleep", "POWERSAVETIME"), ("psave", "POWERSAVE"),
    ]

    public var code: Int?
    public var display: String?
    public var online: Bool?
    public var toner: TonerState
    public var pageCount: Int?
    public var variables: [String: String]
    public var checkedAt: Date?

    public init(code: Int? = nil, display: String? = nil, online: Bool? = nil, toner: TonerState = .unknown,
                pageCount: Int? = nil, variables: [String: String] = [:], checkedAt: Date? = nil) {
        self.code = code
        self.display = display
        self.online = online
        self.toner = toner
        self.pageCount = pageCount
        self.variables = variables
        self.checkedAt = checkedAt
    }

    private enum CodingKeys: String, CodingKey {
        case code, display, online, toner, pageCount, variables, checkedAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            code: try container.decodeIfPresent(Int.self, forKey: .code),
            display: try container.decodeIfPresent(String.self, forKey: .display),
            online: try container.decodeIfPresent(Bool.self, forKey: .online),
            toner: try container.decodeIfPresent(TonerState.self, forKey: .toner) ?? .unknown,
            pageCount: try container.decodeIfPresent(Int.self, forKey: .pageCount),
            variables: try container.decodeIfPresent([String: String].self, forKey: .variables) ?? [:],
            checkedAt: try container.decodeIfPresent(Date.self, forKey: .checkedAt)
        )
    }

    public init?(markerMessage: String) {
        let fields = markerMessage.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        guard fields.first == DeviceStatus.version else { return nil }
        var pairs: [String: String] = [:]
        for field in fields.dropFirst() {
            guard let equals = field.firstIndex(of: "=") else { continue }
            pairs[String(field[..<equals])] = String(field[field.index(after: equals)...])
        }
        guard !pairs.isEmpty else { return nil }
        var status = DeviceStatus()
        status.code = pairs["code"].flatMap { Int($0) }
        status.online = pairs["online"].flatMap { $0 == "1" ? true : ($0 == "0" ? false : nil) }
        status.pageCount = pairs["pages"].flatMap { Int($0) }
        status.toner = pairs["toner"].flatMap { TonerState(rawValue: $0) } ?? .unknown
        status.checkedAt = pairs["at"].flatMap { Double($0) }.map { Date(timeIntervalSince1970: $0) }
        status.display = pairs["display"].map { $0.removingPercentEncoding ?? $0 }
        for (key, variable) in DeviceStatus.variableKeys {
            if let value = pairs[key], !value.isEmpty { status.variables[variable] = value }
        }
        self = status
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    public var markerMessage: String {
        var fields = [DeviceStatus.version]
        if let code { fields.append("code=\(code)") }
        if let online { fields.append("online=\(online ? 1 : 0)") }
        if let pageCount { fields.append("pages=\(pageCount)") }
        for (key, variable) in DeviceStatus.variableKeys {
            if let value = variables[variable] { fields.append("\(key)=\(value)") }
        }
        if toner != .unknown { fields.append("toner=\(toner.rawValue)") }
        if let checkedAt { fields.append("at=\(Int(checkedAt.timeIntervalSince1970))") }
        if let display { fields.append("display=\(display.addingPercentEncoding(withAllowedCharacters: DeviceStatus.unreserved) ?? "")") }
        return fields.joined(separator: ";")
    }
}
