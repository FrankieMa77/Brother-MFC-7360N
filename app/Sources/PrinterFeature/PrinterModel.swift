import Foundation
import MFCCore
import Observation
import os

public typealias PollSleeper = @Sendable (Duration) async throws -> Void

enum Confirmation: Equatable, Identifiable {
    case testPage
    case cancelJob(id: Int, name: String)

    var id: String {
        switch self {
        case .testPage: "testPage"
        case .cancelJob(let id, _): "cancel-\(id)"
        }
    }
}

@MainActor
@Observable
final class PrinterModel {
    private(set) var attributes: PrinterAttributes?
    private(set) var jobs: [PrintJob] = []
    private(set) var ppd: PPDDocument?
    private(set) var userValues: [String: String] = [:]
    private(set) var hasLoaded = false
    private(set) var needsSetup = false
    private(set) var isBusy = false
    private(set) var refreshCount = 0
    private(set) var isPolling = false
    private(set) var errorMessage: String?
    private(set) var notice: Message?
    private(set) var supplies: SuppliesState?
    var replacementDraft: ReplacementDraft?
    var confirmation: Confirmation? {
        didSet { isConfirmationPresented = confirmation != nil }
    }
    var isConfirmationPresented = false
    private let log = Logger(subsystem: ["org", "brother-mfc", "desk"].joined(separator: "."), category: "printer")

    let dependencies: PrinterDependencies
    private let onSetUpPrinter: (@MainActor () -> Void)?
    private let sleeper: PollSleeper
    private let interval: Duration
    private let now: any NowProvider
    private var pollTask: Task<Void, Never>?
    private var isRefreshing = false

    init(
        dependencies: PrinterDependencies,
        onSetUpPrinter: (@MainActor () -> Void)? = nil,
        interval: Duration = .seconds(5),
        now: any NowProvider = SystemNow(),
        sleeper: @escaping PollSleeper = { try await Task.sleep(for: $0) }
    ) {
        self.dependencies = dependencies
        self.onSetUpPrinter = onSetUpPrinter
        self.interval = interval
        self.now = now
        self.sleeper = sleeper
    }

    var userQueueName: String { LocalQueue.defaultName }

    var canSetUpPrinter: Bool { onSetUpPrinter != nil }

    func requestSetUp() { onSetUpPrinter?() }

    var showsStatusRows: Bool { attributes?.acceptsCommands == true }

    var deviceStatus: DeviceStatus? { attributes?.deviceStatus }

    var isQueuePaused: Bool {
        guard let attributes else { return false }
        return attributes.state == .stopped || attributes.stateReasons.contains { Reasons.base($0) == "paused" }
    }

    var canPause: Bool { dependencies.control != nil }

    var canCancelAny: Bool { dependencies.control != nil }

    var canRecordSupplies: Bool { dependencies.supplies != nil }

    var currentPageCount: Int? { deviceStatus?.pageCount }

    var supplyRows: [SupplyRow] {
        guard let supplies else { return [] }
        return SupplyPart.allCases.map { part in
            let estimate = currentPageCount.flatMap { supplies.estimate(part: part, currentPages: $0) }
            return SupplyRow(part: part, record: supplies.latest(part: part), estimate: estimate)
        }
    }

    var statusMessages: [Message] { Reasons.messages(for: attributes?.stateReasons ?? []) }

    var activeJobs: [PrintJob] {
        jobs.filter { Self.activeStates.contains($0.state) }.sorted { $0.id > $1.id }
    }

    var recentJobs: [PrintJob] {
        jobs.filter { !Self.activeStates.contains($0.state) }.sorted { $0.id > $1.id }
    }

    private static let activeStates: Set<JobState> = [.pending, .held, .processing, .stopped]

    func canCancel(_ job: PrintJob) -> Bool {
        guard Self.activeStates.contains(job.state) else { return false }
        if !job.user.isEmpty && job.user == dependencies.userName { return true }
        return canCancelAny
    }

    func value(for option: PPDOption) -> String? {
        userValues[option.keyword] ?? option.defaultChoice
    }

    func startPolling() {
        guard pollTask == nil else { return }
        isPolling = true
        pollTask = Task { [weak self, sleeper, interval] in
            while !Task.isCancelled {
                await self?.refresh()
                do {
                    try await sleeper(interval)
                } catch {
                    break
                }
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
        isPolling = false
    }

    func refresh(force: Bool = false) async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer {
            isRefreshing = false
            hasLoaded = true
            refreshCount += 1
        }
        do {
            let loaded = try await dependencies.printer.attributes()
            let loadedJobs = try await dependencies.printer.jobs(which: .all)
            attributes = loaded
            jobs = loadedJobs
            needsSetup = false
        } catch {
            attributes = nil
            jobs = []
            ppd = nil
            needsSetup = true
            return
        }
        if ppd == nil || force, let loaded = try? await dependencies.printer.ppd() {
            ppd = loaded
        }
        if let values = try? await dependencies.defaults.userDefaults(queue: userQueueName) {
            userValues = values
        }
        if let store = dependencies.supplies, let loaded = try? await store.load() { supplies = loaded }
    }

    func select(option: PPDOption, choice: String) async {
        guard ppd?.validates(option: option.keyword, choice: choice) == true else { return }
        errorMessage = nil
        do {
            try await dependencies.defaults.setUserDefault(queue: userQueueName, option: option.keyword, choice: choice)
            userValues[option.keyword] = choice
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func requestTestPage() { confirmation = .testPage }

    func requestCancel(_ job: PrintJob) {
        guard canCancel(job) else { return }
        confirmation = .cancelJob(id: job.id, name: job.name)
    }

    func dismissConfirmation() { confirmation = nil }

    func confirm(_ chosen: Confirmation? = nil) async {
        guard let pending = chosen ?? confirmation else {
            log.error("confirm called without a pending action")
            return
        }
        log.notice("confirm \(String(describing: pending), privacy: .public)")
        confirmation = nil
        errorMessage = nil
        notice = nil
        isBusy = true
        defer { isBusy = false }
        do {
            switch pending {
            case .testPage: try await printTestPage()
            case .cancelJob(let id, _): try await cancel(jobID: id)
            }
        } catch {
            log.error("\(String(describing: pending), privacy: .public) failed: \(String(describing: error), privacy: .public)")
            errorMessage = error.localizedDescription
        }
        await refresh()
    }

    func beginReplacement(part: SupplyPart) async {
        guard canRecordSupplies else { return }
        if showsStatusRows { await refreshDeviceStatus() }
        let modelID = supplies?.latest(part: part)?.modelID ?? SupplyCatalog.models(for: part).first?.id ?? ""
        let page = currentPageCount.map(String.init) ?? ""
        replacementDraft = ReplacementDraft(part: part, modelID: modelID, pageText: page)
    }

    func cancelReplacement() { replacementDraft = nil }

    func saveReplacement() async {
        guard canRecordSupplies, let store = dependencies.supplies, let draft = replacementDraft,
              let page = draft.page, SupplyCatalog.model(id: draft.modelID)?.part == draft.part else { return }
        errorMessage = nil
        isBusy = true
        defer { isBusy = false }
        do {
            try await store.record(part: draft.part, modelID: draft.modelID, installedAtPage: page)
            replacementDraft = nil
            notice = .key("notice.supplyRecorded")
            if let loaded = try? await store.load() { supplies = loaded }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func setQueuePaused(_ paused: Bool) async {
        guard canPause, let control = dependencies.control else { return }
        errorMessage = nil
        isBusy = true
        defer { isBusy = false }
        do {
            if paused { try await control.pauseQueue() } else { try await control.resumeQueue() }
        } catch {
            errorMessage = error.localizedDescription
        }
        await refresh()
    }

    func refreshDeviceStatus() async {
        guard showsStatusRows else { return }
        errorMessage = nil
        isBusy = true
        defer { isBusy = false }
        do {
            try await dependencies.printer.requestStatusRefresh(user: dependencies.userName)
        } catch {
            errorMessage = error.localizedDescription
        }
        await refresh()
    }

    func setDeviceDefault(_ setting: DeviceSetting, value: Int) async {
        guard showsStatusRows, setting.range.contains(value) else { return }
        errorMessage = nil
        isBusy = true
        defer { isBusy = false }
        do {
            try await dependencies.printer.setDeviceDefault(
                variable: setting.variable, value: setting.wireValue(value), user: dependencies.userName)
        } catch {
            errorMessage = error.localizedDescription
        }
        await refresh()
    }

    private func printTestPage() async throws {
        let machine = Host.current().localizedName ?? "Mac"
        guard let data = TestPage.makePDF(title: "MFC Desk test page", generatedAt: now.now(), machine: machine) else {
            throw PrinterFeatureError.testPageFailed
        }
        let jobID = try await dependencies.printer.printPDF(
            data, jobName: "MFC Desk test page", user: dependencies.userName, options: [:])
        log.notice("test page sent as job \(jobID, privacy: .public)")
        notice = .key("notice.testPageSent", [String(jobID)])
    }

    private func cancel(jobID: Int) async throws {
        guard let job = jobs.first(where: { $0.id == jobID }), canCancel(job) else { return }
        if !job.user.isEmpty && job.user == dependencies.userName {
            try await dependencies.printer.cancel(jobID: jobID, user: dependencies.userName)
        } else if let control = dependencies.control {
            try await control.cancelJob(id: jobID)
        }
    }

}

enum PrinterFeatureError: Error, LocalizedError {
    case testPageFailed

    var errorDescription: String? {
        PrinterText.string("error.testPageFailed")
    }
}

enum DeviceSetting: Equatable, Sendable {
    case sleepMinutes, tonerSave, density

    var variable: String {
        switch self {
        case .sleepMinutes: "POWERSAVETIME"
        case .tonerSave: "ECONOMODE"
        case .density: "DENSITY"
        }
    }

    var range: ClosedRange<Int> {
        switch self {
        case .sleepMinutes: 0...210
        case .tonerSave: 0...1
        case .density: -6...6
        }
    }

    func wireValue(_ value: Int) -> String {
        self == .tonerSave ? (value == 1 ? "ON" : "OFF") : String(value)
    }

    func current(in status: DeviceStatus?) -> Int? {
        guard let raw = status?.variables[variable] else { return nil }
        if self == .tonerSave { return raw.uppercased() == "ON" ? 1 : 0 }
        return Int(raw)
    }
}

enum StatusFormat {
    static func pages(_ count: Int, locale: Locale = .current) -> String {
        count.formatted(.number.locale(locale))
    }

    static func checked(_ date: Date, now: Date, locale: Locale = .current) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: now)
    }

    static let readyCodes: Set<Int> = [10001, 10023, 10024, 10025, 10026, 10027]

    static func deviceMessage(_ status: DeviceStatus) -> Message? {
        if status.code == 40000 { return .key("status.sleeping") }
        if let code = status.code, readyCodes.contains(code) { return nil }
        guard let display = status.display, !display.isEmpty else { return nil }
        return .key("status.deviceMessage", [display, status.code.map(String.init) ?? "?"])
    }

    static func tonerKey(_ state: TonerState) -> String { "toner.\(state.rawValue)" }
}

struct ReplacementDraft: Identifiable, Equatable {
    var part: SupplyPart
    var modelID: String
    var pageText: String
    var id: String { part.rawValue }

    var page: Int? {
        guard let value = Int(pageText.trimmingCharacters(in: .whitespaces)), (0...SupplyCatalog.maxPage).contains(value) else {
            return nil
        }
        return value
    }

    var isValid: Bool { page != nil && SupplyCatalog.model(id: modelID)?.part == part }
}

struct SupplyRow: Equatable {
    var part: SupplyPart
    var record: SupplyRecord?
    var estimate: SupplyEstimate?

    var titleKey: String { part == .toner ? "supply.toner" : "supply.drum" }

    var statusMessage: Message {
        if let estimate { return .key("supply.left", [StatusFormat.pages(estimate.remainingPages)]) }
        if record != nil { return .key("supply.unknownPages") }
        return .key("supply.notRecorded")
    }
}