import Foundation

public enum ScanSource: String, Codable, Sendable, Hashable, CaseIterable { case platen, feeder }
public enum ScanColor: String, Codable, Sendable, Hashable, CaseIterable { case color, gray, lineart }
public enum TransferFormat: String, Codable, Sendable, Hashable { case jpeg, png }
public enum OutputFormat: String, Codable, Sendable, Hashable, CaseIterable { case pdf, jpeg, png, tiff }

public struct ScanRegion: Codable, Sendable, Equatable {
    public var x, y, width, height: Int
    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public struct ScanRequest: Codable, Sendable, Equatable {
    public var source: ScanSource
    public var color: ScanColor
    public var resolution: Int
    public var region: ScanRegion?
    public var format: TransferFormat
    public init(source: ScanSource, color: ScanColor, resolution: Int, region: ScanRegion? = nil, format: TransferFormat = .jpeg) {
        self.source = source
        self.color = color
        self.resolution = resolution
        self.region = region
        self.format = format
    }
}

public struct SourceCapabilities: Sendable, Equatable {
    public var minWidth: Int
    public var minHeight: Int
    public var maxWidth: Int
    public var maxHeight: Int
    public var resolutions: [Int]
    public var colors: [ScanColor]
    public var formats: [String]
    public init(minWidth: Int = 0, minHeight: Int = 0, maxWidth: Int, maxHeight: Int, resolutions: [Int], colors: [ScanColor], formats: [String]) {
        self.minWidth = minWidth
        self.minHeight = minHeight
        self.maxWidth = maxWidth
        self.maxHeight = maxHeight
        self.resolutions = resolutions
        self.colors = colors
        self.formats = formats
    }
}

public struct ScannerCapabilities: Sendable, Equatable {
    public var makeAndModel: String
    public var sources: [ScanSource: SourceCapabilities]
    public init(makeAndModel: String, sources: [ScanSource: SourceCapabilities]) {
        self.makeAndModel = makeAndModel
        self.sources = sources
    }
}

public enum ScannerState: String, Codable, Sendable, Equatable {
    case idle = "Idle"
    case processing = "Processing"
    case testing = "Testing"
    case stopped = "Stopped"
    case down = "Down"
    case unknown
}

public struct ScannerStatus: Sendable, Equatable {
    public var state: ScannerState
    public var adfState: String?
    public init(state: ScannerState, adfState: String? = nil) {
        self.state = state
        self.adfState = adfState
    }
}

public enum ScanEvent: Sendable {
    case started(jobURL: URL)
    case receiving(page: Int, bytes: Int)
    case page(index: Int, data: Data)
    case finished(pages: Int)
}

public enum ScanFailure: Error, Sendable, Equatable {
    case unreachable, busy, feederEmpty, jamOrCoverOpen, invalidTicket, cancelled, server(status: Int)
}

public protocol ScannerClient: Sendable {
    func capabilities() async throws -> ScannerCapabilities
    func status() async throws -> ScannerStatus
    func scan(_ request: ScanRequest) -> AsyncThrowingStream<ScanEvent, Error>
}

public protocol PrinterClient: Sendable {
    func attributes() async throws -> PrinterAttributes
    func jobs(which: JobFilter) async throws -> [PrintJob]
    func cancel(jobID: Int, user: String) async throws
    func printPDF(_ data: Data, jobName: String, user: String, options: [String: String]) async throws -> Int
    func ppd() async throws -> PPDDocument
    func requestStatusRefresh(user: String) async throws
    func setDeviceDefault(variable: String, value: String, user: String) async throws
}

public struct PrinterFeatureUnavailable: Error, Sendable, Equatable {
    public init() {}
}

public extension PrinterClient {
    func requestStatusRefresh(user: String) async throws { throw PrinterFeatureUnavailable() }
    func setDeviceDefault(variable: String, value: String, user: String) async throws { throw PrinterFeatureUnavailable() }
}

public protocol QueueDefaultsStore: Sendable {
    func localQueues() async throws -> [LocalQueue]
    func userDefaults(queue: String) async throws -> [String: String]
    func setUserDefault(queue: String, option: String, choice: String) async throws
    func removeQueue(_ name: String) async throws
}

public protocol PageProcessor: Sendable {
    func process(_ pageData: Data, color: ScanColor, adjustments: Adjustments) throws -> ProcessedPage
    func isBlank(_ pageData: Data, sensitivity: Double) -> Bool
}

public extension PageProcessor {
    func isBlank(_ pageData: Data, sensitivity: Double) -> Bool { false }
}

public protocol DocumentWriter: Sendable {
    func write(_ pages: [ProcessedPage], as format: OutputFormat, options: DocumentOptions, to directory: URL,
               name: String) async throws -> [URL]
}

public protocol SuppliesStore: Sendable {
    func load() async throws -> SuppliesState
    func record(part: SupplyPart, modelID: String, installedAtPage: Int) async throws
}

public protocol QueueControl: Sendable {
    func setDescription(info: String?, location: String?) async throws
    func pauseQueue() async throws
    func resumeQueue() async throws
    func cancelJob(id: Int) async throws
}
