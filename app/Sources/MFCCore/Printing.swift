import Foundation

public enum PrinterState: String, Codable, Sendable, Equatable {
    case idle, processing, stopped, unknown
}

public struct PrinterAttributes: Codable, Sendable, Equatable {
    public var name: String
    public var makeAndModel: String
    public var state: PrinterState
    public var stateReasons: [String]
    public var queuedJobCount: Int
    public var markerLevels: [Int]
    public var defaultMedia: String
    public var resolutions: [String]
    public var uuid: String?
    public var deviceStatus: DeviceStatus?
    public var acceptsCommands: Bool
    public init(name: String, makeAndModel: String, state: PrinterState, stateReasons: [String],
                queuedJobCount: Int, markerLevels: [Int], defaultMedia: String, resolutions: [String], uuid: String? = nil,
                deviceStatus: DeviceStatus? = nil, acceptsCommands: Bool = false) {
        self.uuid = uuid
        self.deviceStatus = deviceStatus
        self.acceptsCommands = acceptsCommands
        self.name = name
        self.makeAndModel = makeAndModel
        self.state = state
        self.stateReasons = stateReasons
        self.queuedJobCount = queuedJobCount
        self.markerLevels = markerLevels
        self.defaultMedia = defaultMedia
        self.resolutions = resolutions
    }

    private enum CodingKeys: String, CodingKey {
        case name, makeAndModel, state, stateReasons, queuedJobCount, markerLevels, defaultMedia, resolutions
        case uuid, deviceStatus, acceptsCommands
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            name: try container.decode(String.self, forKey: .name),
            makeAndModel: try container.decode(String.self, forKey: .makeAndModel),
            state: try container.decode(PrinterState.self, forKey: .state),
            stateReasons: try container.decode([String].self, forKey: .stateReasons),
            queuedJobCount: try container.decode(Int.self, forKey: .queuedJobCount),
            markerLevels: try container.decode([Int].self, forKey: .markerLevels),
            defaultMedia: try container.decode(String.self, forKey: .defaultMedia),
            resolutions: try container.decode([String].self, forKey: .resolutions),
            uuid: try container.decodeIfPresent(String.self, forKey: .uuid),
            deviceStatus: try container.decodeIfPresent(DeviceStatus.self, forKey: .deviceStatus),
            acceptsCommands: try container.decodeIfPresent(Bool.self, forKey: .acceptsCommands) ?? false
        )
    }
}

public enum JobFilter: String, Codable, Sendable, Equatable, CaseIterable {
    case active, completed, all
}

public enum JobState: String, Codable, Sendable, Equatable {
    case pending, held, processing, stopped, canceled, aborted, completed, unknown
}

public struct PrintJob: Codable, Sendable, Equatable, Identifiable {
    public var id: Int
    public var name: String
    public var user: String
    public var state: JobState
    public var sheets: Int?
    public var createdAt: Date?
    public var completedAt: Date?
    public init(id: Int, name: String, user: String, state: JobState, sheets: Int? = nil, createdAt: Date? = nil,
                completedAt: Date? = nil) {
        self.id = id
        self.name = name
        self.user = user
        self.state = state
        self.sheets = sheets
        self.createdAt = createdAt
        self.completedAt = completedAt
    }
}

public struct LocalQueue: Codable, Sendable, Equatable, Identifiable {
    public static let defaultName = "Brother_MFC_7360N"

    public var name: String
    public var deviceURI: String
    public var makeAndModel: String
    public var ppdNickName: String
    public var runsBrotherFilter: Bool
    public var ppdDefaults: [String: String]
    public var id: String { name }
    public init(name: String, deviceURI: String, makeAndModel: String, ppdNickName: String = "", runsBrotherFilter: Bool = false,
                ppdDefaults: [String: String] = [:]) {
        self.ppdDefaults = ppdDefaults
        self.ppdNickName = ppdNickName
        self.runsBrotherFilter = runsBrotherFilter
        self.name = name
        self.deviceURI = deviceURI
        self.makeAndModel = makeAndModel
    }
    private enum CodingKeys: String, CodingKey {
        case name, deviceURI, makeAndModel, ppdNickName, runsBrotherFilter, ppdDefaults
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            name: try container.decode(String.self, forKey: .name),
            deviceURI: try container.decode(String.self, forKey: .deviceURI),
            makeAndModel: try container.decode(String.self, forKey: .makeAndModel),
            ppdNickName: try container.decodeIfPresent(String.self, forKey: .ppdNickName) ?? "",
            runsBrotherFilter: try container.decodeIfPresent(Bool.self, forKey: .runsBrotherFilter) ?? false,
            ppdDefaults: try container.decodeIfPresent([String: String].self, forKey: .ppdDefaults) ?? [:]
        )
    }

    public var usesBrotherDriver: Bool { runsBrotherFilter }
    public var isLocalUSBQueue: Bool { deviceURI.hasPrefix("usb://Brother/MFC-7360N") }
}
