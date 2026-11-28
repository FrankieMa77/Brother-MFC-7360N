import Foundation
import MFCCore
import Testing

@testable import PrinterFeature

enum Paths {
    static var appRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    static var catalog: URL { appRoot.appendingPathComponent("AppResources/Printer.xcstrings") }
    static var sources: URL { appRoot.appendingPathComponent("Sources/PrinterFeature") }
    static var ppd: URL { appRoot.appendingPathComponent("Fixtures/ppd/Brother-MFC-7360N-brlaser.ppd") }
    static var snapshots: URL { appRoot.deletingLastPathComponent().appendingPathComponent("build/ui-snapshots") }
}

func loadPPD() throws -> PPDDocument {
    try PPDDocument.parse(String(contentsOf: Paths.ppd, encoding: .utf8))
}

func loadCatalog() throws -> [String: [String: String]] {
    let data = try Data(contentsOf: Paths.catalog)
    let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    let strings = try #require(root["strings"] as? [String: [String: Any]])
    var result: [String: [String: String]] = [:]
    for (key, entry) in strings {
        let localizations = entry["localizations"] as? [String: [String: Any]] ?? [:]
        var values: [String: String] = [:]
        for (language, body) in localizations {
            if let unit = body["stringUnit"] as? [String: Any], let value = unit["value"] as? String {
                values[language] = value
            }
        }
        result[key] = values
    }
    return result
}

actor FakePrinter: PrinterClient {
    var attributesValue: PrinterAttributes
    var jobsValue: [PrintJob]
    var ppdValue: PPDDocument
    var reachable = true
    var actionFailure: (any Error)?
    private(set) var printed: [(data: Data, name: String, user: String)] = []
    private(set) var canceled: [(id: Int, user: String)] = []

    init(attributes: PrinterAttributes = FakePrinter.sampleAttributes(), jobs: [PrintJob] = [], ppd: PPDDocument) {
        attributesValue = attributes
        jobsValue = jobs
        ppdValue = ppd
    }

    static func sampleAttributes(
        reasons: [String] = ["none"], deviceStatus: DeviceStatus? = nil, acceptsCommands: Bool = false
    ) -> PrinterAttributes {
        PrinterAttributes(
            name: "Brother_MFC_7360N", makeAndModel: "Brother MFC-7360N, brlaser", state: .idle, stateReasons: reasons,
            queuedJobCount: 2, markerLevels: [-3], defaultMedia: "iso_a4_210x297mm",
            resolutions: ["600dpi"], uuid: nil,
            deviceStatus: deviceStatus, acceptsCommands: acceptsCommands)
    }

    private(set) var refreshRequests = 0
    private(set) var deviceDefaults: [[String]] = []

    func setReachable(_ value: Bool) { reachable = value }
    func setAttributes(_ value: PrinterAttributes) { attributesValue = value }
    func setActionFailure(_ error: (any Error)?) { actionFailure = error }

    func requestStatusRefresh(user: String) async throws {
        if let actionFailure { throw actionFailure }
        refreshRequests += 1
    }

    func setDeviceDefault(variable: String, value: String, user: String) async throws {
        if let actionFailure { throw actionFailure }
        deviceDefaults.append([variable, value, user])
    }

    func attributes() async throws -> PrinterAttributes {
        guard reachable else { throw URLError(.cannotConnectToHost) }
        return attributesValue
    }

    func jobs(which: JobFilter) async throws -> [PrintJob] {
        guard reachable else { throw URLError(.cannotConnectToHost) }
        return jobsValue
    }

    func cancel(jobID: Int, user: String) async throws {
        if let actionFailure { throw actionFailure }
        canceled.append((jobID, user))
    }

    func printPDF(_ data: Data, jobName: String, user: String, options: [String: String]) async throws -> Int {
        if let actionFailure { throw actionFailure }
        printed.append((data, jobName, user))
        return 42
    }

    func ppd() async throws -> PPDDocument { ppdValue }
}

actor FakeDefaults: QueueDefaultsStore {
    var queues: [LocalQueue]
    private(set) var userCalls: [[String]] = []
    private(set) var removed: [String] = []
    var userValues: [String: String] = [:]

    init(queues: [LocalQueue]) { self.queues = queues }

    func localQueues() async throws -> [LocalQueue] { queues }
    func userDefaults(queue: String) async throws -> [String: String] { userValues }

    func setUserDefault(queue: String, option: String, choice: String) async throws {
        userCalls.append([queue, option, choice])
    }

    func removeQueue(_ name: String) async throws {
        removed.append(name)
        queues.removeAll { $0.name == name }
    }
}

actor FakeControl: QueueControl {
    private(set) var paused = 0
    private(set) var resumed = 0
    private(set) var canceled: [Int] = []
    var failure: (any Error)?

    func setFailure(_ error: (any Error)?) { failure = error }

    func setDescription(info: String?, location: String?) async throws {}
    func pauseQueue() async throws {
        if let failure { throw failure }
        paused += 1
    }
    func resumeQueue() async throws {
        if let failure { throw failure }
        resumed += 1
    }
    func cancelJob(id: Int) async throws {
        if let failure { throw failure }
        canceled.append(id)
    }
}

actor FakeSupplies: SuppliesStore {
    var state = SuppliesState()
    private(set) var recorded: [[String]] = []

    func setState(_ value: SuppliesState) { state = value }

    func load() async throws -> SuppliesState { state }

    var failure: (any Error)?

    func setFailure(_ error: (any Error)?) { failure = error }

    func record(part: SupplyPart, modelID: String, installedAtPage: Int) async throws {
        if let failure { throw failure }
        recorded.append([part.rawValue, modelID, String(installedAtPage)])
        state.records.append(
            SupplyRecord(part: part, modelID: modelID, installedAtPage: installedAtPage, installedAt: Date()))
    }
}

enum Queues {
    static let host = LocalQueue(
        name: "Brother_MFC_7360N", deviceURI: "usb://Brother/MFC-7360N?serial=SERIAL0000000000",
        makeAndModel: "Brother MFC-7360N, brlaser")
}

actor TickSleeper {
    private var tokens = 0
    private(set) var calls = 0

    func release(_ count: Int = 1) { tokens += count }

    func take() -> Bool {
        if tokens > 0 {
            tokens -= 1
            return true
        }
        return false
    }

    func noteCall() { calls += 1 }

    nonisolated func sleeper() -> PollSleeper {
        { _ in
            await self.noteCall()
            while !(await self.take()) {
                try Task.checkCancellation()
                try await Task.sleep(for: .milliseconds(2))
            }
        }
    }
}

@MainActor
func makeModel(
    jobs: [PrintJob] = [],
    reasons: [String] = ["none"],
    user: String = "user",
    sleeper: PollSleeper? = nil,
    control: (any QueueControl)? = nil,
    supplies: (any SuppliesStore)? = nil,
    deviceStatus: DeviceStatus? = nil,
    acceptsCommands: Bool = false,
    onSetUpPrinter: (@MainActor () -> Void)? = nil
) async throws -> (PrinterModel, FakePrinter, FakeDefaults) {
    let printer = FakePrinter(
        attributes: FakePrinter.sampleAttributes(
            reasons: reasons, deviceStatus: deviceStatus, acceptsCommands: acceptsCommands),
        jobs: jobs, ppd: try loadPPD())
    let defaults = FakeDefaults(queues: [Queues.host])
    let dependencies = PrinterDependencies(
        printer: printer, defaults: defaults, settings: AppSettingsStore(suiteName: "mfcdesk.printer.tests"), userName: user, control: control, supplies: supplies)
    let model: PrinterModel
    if let sleeper {
        model = PrinterModel(dependencies: dependencies, onSetUpPrinter: onSetUpPrinter, sleeper: sleeper)
    } else {
        model = PrinterModel(dependencies: dependencies, onSetUpPrinter: onSetUpPrinter)
    }
    return (model, printer, defaults)
}
