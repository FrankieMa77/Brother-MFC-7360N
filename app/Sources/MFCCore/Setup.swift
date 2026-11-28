import Foundation

public enum QueueDriverClass: String, Codable, Sendable, Equatable, CaseIterable {
    case native, vendorIntel, other, none
}

public struct SetupQueue: Codable, Sendable, Equatable, Identifiable {
    public var name: String
    public var deviceURI: String
    public var driver: QueueDriverClass
    public var driverName: String
    public var id: String { name }

    public init(name: String, deviceURI: String, driver: QueueDriverClass, driverName: String = "") {
        self.name = name
        self.deviceURI = deviceURI
        self.driver = driver
        self.driverName = driverName
    }
}

public enum SetupAction: String, Codable, Sendable, Equatable, CaseIterable {
    case createQueue, switchQueue, update, uninstall
}

public struct SetupReceipt: Codable, Sendable, Equatable {
    public var version: String
    public var queue: String
    public var createdQueue: Bool
    public var backupPath: String?
    public var files: [String]

    public init(version: String, queue: String, createdQueue: Bool, backupPath: String? = nil, files: [String] = []) {
        self.version = version
        self.queue = queue
        self.createdQueue = createdQueue
        self.backupPath = backupPath
        self.files = files
    }
}

public struct SetupPlan: Codable, Sendable, Equatable {
    public var action: SetupAction
    public var queue: String
    public var deviceURI: String?

    public init(action: SetupAction, queue: String, deviceURI: String? = nil) {
        self.action = action
        self.queue = queue
        self.deviceURI = deviceURI
    }
}

public enum SetupOutcome: Sendable, Equatable {
    case completed
    case cancelled
    case failed(String)
}
