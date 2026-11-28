import Foundation
import IPPKit
import MFCCore

public struct RawQueue: Sendable, Equatable {
    public var name: String
    public var deviceURI: String
    public var ppd: String?

    public init(name: String, deviceURI: String, ppd: String?) {
        self.name = name
        self.deviceURI = deviceURI
        self.ppd = ppd
    }
}

public protocol QueueSource: Sendable {
    func rawQueues() async throws -> [RawQueue]
}

public protocol ReceiptStore: Sendable {
    func load() async -> SetupReceipt?
}

public struct FileReceiptStore: ReceiptStore {
    public static let defaultPath = "/Library/Application Support/MFCDesk/receipt.plist"

    public var path: String

    public init(path: String = FileReceiptStore.defaultPath) {
        self.path = path
    }

    public func load() async -> SetupReceipt? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return try? PropertyListDecoder().decode(SetupReceipt.self, from: data)
    }
}

public struct SetupState: Sendable, Equatable {
    public var candidates: [SetupQueue]
    public var receipt: SetupReceipt?
    public var bundledVersion: String
    public var osMajor: Int

    public init(candidates: [SetupQueue], receipt: SetupReceipt?, bundledVersion: String, osMajor: Int) {
        self.candidates = candidates
        self.receipt = receipt
        self.bundledVersion = bundledVersion
        self.osMajor = osMajor
    }

    public var needsSelection: Bool { candidates.count > 1 }

    public func offers(for queue: SetupQueue?) -> [SetupAction] {
        guard let queue else { return receipt == nil ? [.createQueue] : [.createQueue, .uninstall] }
        switch queue.driver {
        case .none: return [.createQueue]
        case .vendorIntel, .other: return [.switchQueue]
        case .native:
            guard let receipt else { return [.update] }
            let older = SetupValidation.compareVersions(receipt.version, bundledVersion) == .orderedAscending
            return older ? [.update, .uninstall] : [.uninstall]
        }
    }

    public func plan(_ action: SetupAction, queue: SetupQueue?, deviceURI: String? = nil) throws -> SetupPlan {
        let name = queue?.name ?? receipt?.queue ?? LocalQueue.defaultName
        let plan = SetupPlan(action: action, queue: action == .createQueue ? LocalQueue.defaultName : name,
                             deviceURI: action == .createQueue ? deviceURI : nil)
        try SetupValidation.validate(plan)
        return plan
    }

    public func uninstallWarnsAboutRestoredDriver() -> Bool {
        guard let receipt else { return false }
        return !receipt.createdQueue && receipt.backupPath != nil && osMajor >= 27
    }
}

public struct SetupInspector: Sendable {
    public var source: any QueueSource
    public var receipts: any ReceiptStore
    public var bundledVersion: String
    public var osMajor: Int

    public init(source: any QueueSource, receipts: any ReceiptStore, bundledVersion: String, osMajor: Int) {
        self.source = source
        self.receipts = receipts
        self.bundledVersion = bundledVersion
        self.osMajor = osMajor
    }

    public func inspect() async throws -> SetupState {
        let raw = try await source.rawQueues()
        let candidates = raw
            .filter { SetupValidation.isCandidateURI($0.deviceURI) && SetupValidation.isValidQueueName($0.name) }
            .map { queue -> SetupQueue in
                let classified = QueueClassifier.classify(ppd: queue.ppd)
                return SetupQueue(name: queue.name, deviceURI: queue.deviceURI, driver: classified.driver,
                                  driverName: classified.name)
            }
            .sorted { $0.name < $1.name }
        return SetupState(candidates: candidates, receipt: await receipts.load(), bundledVersion: bundledVersion,
                          osMajor: osMajor)
    }
}

public struct IPPQueueSource: QueueSource {
    private let transport: any HTTPTransport
    private let endpoint: URL

    public init(transport: any HTTPTransport = UnixSocketTransport(),
                endpoint: URL = CUPSDefaultsStore.defaultLocalEndpoint ?? URL(fileURLWithPath: "/")) {
        self.transport = transport
        self.endpoint = endpoint
    }

    public func rawQueues() async throws -> [RawQueue] {
        let printers = try await LocalCUPS.printers(transport: transport, endpoint: endpoint)
        var queues: [RawQueue] = []
        for printer in printers {
            let ppd = await LocalCUPS.ppdText(queue: printer.name, transport: transport, endpoint: endpoint)
            queues.append(RawQueue(name: printer.name, deviceURI: printer.deviceURI, ppd: ppd))
        }
        return queues
    }
}

public enum SetupKit {
    public static let installedQueueName = LocalQueue.defaultName
}
