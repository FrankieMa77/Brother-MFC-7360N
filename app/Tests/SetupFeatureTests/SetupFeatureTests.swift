import Foundation
import MFCCore
import SetupKit
import Testing
@testable import SetupFeature

private actor Runner: PrivilegedRunner {
    private(set) var sources: [String] = []
    var failure: PrivilegedFailure?
    init(failure: PrivilegedFailure? = nil) { self.failure = failure }
    func fail(_ value: PrivilegedFailure?) { failure = value }
    func run(source: String) async throws -> String {
        sources.append(source)
        if let failure { throw failure }
        return ""
    }
}

private final class Box: @unchecked Sendable {
    private let lock = NSLock()
    private var value: [RawQueue]
    var failing = false
    init(_ value: [RawQueue]) { self.value = value }
    func get() -> [RawQueue] { lock.withLock { value } }
    func set(_ new: [RawQueue]) { lock.withLock { value = new } }
}

private struct Source: QueueSource {
    let box: Box
    func rawQueues() async throws -> [RawQueue] {
        if box.failing { throw PrivilegedFailure(number: 1, message: "") }
        return box.get()
    }
}

private struct Receipts: ReceiptStore {
    var receipt: SetupReceipt?
    func load() async -> SetupReceipt? { receipt }
}

private let uri = "usb://Brother/MFC-7360N?id=1"
private let vendorPPD = "*cupsFilter: \"application/vnd.cups-raster 100 /Library/Printers/Brother/Filter/x\"\n*NickName: \"Brother CUPS\""
private let otherPPD = "*cupsFilter: \"application/vnd.cups-raster 33 /Library/Printers/brlaser/Filter/rastertobrlaser\"\n*NickName: \"brlaser v6\""
private let nativePPD = "*cupsFilter: \"application/vnd.cups-raster 33 /Library/Printers/MFCDesk/Filter/rastertobrlaser\""

@MainActor
private func make(queues: [RawQueue], receipt: SetupReceipt? = nil, runner: Runner = Runner(), os: Int = 26, nativeIntel: Bool = false,
                  onFinish: @escaping @MainActor (SetupOutcome) -> Void = { _ in }) -> (SetupViewModel, Runner, Box) {
    let box = Box(queues)
    let dependencies = SetupDependencies(
        inspector: SetupInspector(source: Source(box: box), receipts: Receipts(receipt: receipt), bundledVersion: "1.0.0", osMajor: os),
        executor: SetupExecutor(runner: runner, scriptPath: "/s/setup.sh", prompt: "p")
    )
    return (SetupViewModel(dependencies: dependencies, nativeIntel: nativeIntel, onFinish: onFinish), runner, box)
}

@Suite @MainActor struct SetupViewModelTests {
    @Test func queueNameFollowsSetupKit() {
        #expect(SetupFeature.queueName == "Brother_MFC_7360N")
    }

    @Test func noQueueOffersCreateAndRunsImmediately() async {
        let (model, runner, _) = make(queues: [])
        #expect(model.phase == .loading)
        await model.load()
        #expect(model.phase == .ready)
        #expect(model.offers == [.createQueue])
        #expect(model.summaryKey == "summary.none")
        #expect(model.summary == "summary.none")
        await model.request(.createQueue)
        #expect(model.phase == .finished(.createQueue))
        let sources = await runner.sources
        #expect(sources.count == 1)
        #expect(sources[0].contains("quoted form of \"install\""))
    }

    @Test func vendorSwitchAsksForConfirmationAndNamesDriver() async {
        let (model, runner, _) = make(queues: [RawQueue(name: "Brother_MFC_7360N", deviceURI: uri, ppd: vendorPPD)])
        await model.load()
        #expect(model.selected?.name == "Brother_MFC_7360N")
        #expect(model.offers == [.switchQueue])
        #expect(model.summaryKey == "summary.vendor")
        await model.request(.switchQueue)
        #expect(model.phase == .confirming(.switchQueue))
        #expect(model.confirmationText == "confirm.switch")
        #expect(model.currentDriverName == "Brother CUPS")
        #expect(await runner.sources.isEmpty)
        await model.confirm()
        #expect(model.phase == .finished(.switchQueue))
        #expect(await runner.sources.count == 1)
    }

    @Test func vendorQueueOnNativeIntelDropsTheRosettaWording() async {
        let (model, _, _) = make(queues: [RawQueue(name: "Brother_MFC_7360N", deviceURI: uri, ppd: vendorPPD)], nativeIntel: true)
        await model.load()
        #expect(model.offers == [.switchQueue])
        #expect(model.summaryKey == "summary.vendorIntelMac")
        #expect(model.summary == "summary.vendorIntelMac")
    }

    @Test func nativeIntelDetectionMatchesTheBuildArchitecture() {
        #if arch(x86_64)
        var translated: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let status = sysctlbyname("sysctl.proc_translated", &translated, &size, nil, 0)
        #expect(SetupViewModel.runsNativelyOnIntel == (status != 0 || translated == 0))
        #else
        #expect(!SetupViewModel.runsNativelyOnIntel)
        #endif
    }

    @Test func otherQueueNamesCurrentDriverAndNeverRunsAutomatically() async {
        let (model, runner, _) = make(queues: [RawQueue(name: "Mine", deviceURI: uri, ppd: otherPPD)])
        await model.load()
        #expect(model.summaryKey == "summary.other")
        #expect(model.currentDriverName == "brlaser v6")
        #expect(model.offers == [.switchQueue])
        #expect(await runner.sources.isEmpty)
        await model.request(.switchQueue)
        #expect(model.phase == .confirming(.switchQueue))
        #expect(await runner.sources.isEmpty)
    }

    @Test func unnamedDriverFallsBack() async {
        let (model, _, _) = make(queues: [RawQueue(name: "Mine", deviceURI: uri, ppd: nil)])
        await model.load()
        #expect(model.currentDriverName == "driver.unknown")
    }

    @Test func cancellingConfirmationChangesNothing() async {
        let (model, runner, _) = make(queues: [RawQueue(name: "Q", deviceURI: uri, ppd: vendorPPD)])
        await model.load()
        await model.request(.switchQueue)
        model.cancelConfirmation()
        #expect(model.phase == .ready)
        model.cancelConfirmation()
        await model.confirm()
        #expect(model.phase == .ready)
        #expect(await runner.sources.isEmpty)
    }

    @Test func passwordCancelLeavesStateUnchanged() async {
        let runner = Runner(failure: PrivilegedFailure(number: -128, message: "User canceled."))
        let (model, _, _) = make(queues: [RawQueue(name: "Q", deviceURI: uri, ppd: vendorPPD)], runner: runner)
        await model.load()
        await model.request(.switchQueue)
        await model.confirm()
        #expect(model.phase == .ready)
        #expect(model.state?.candidates.first?.driver == .vendorIntel)
    }

    @Test func failuresShowLocalizedMessagesAndRetryReloads() async {
        let runner = Runner(failure: PrivilegedFailure(number: 5, message: "x"))
        let (model, _, _) = make(queues: [], runner: runner)
        await model.load()
        await model.request(.createQueue)
        #expect(model.phase == .failed("error.deviceMissing"))
        await runner.fail(PrivilegedFailure(number: 99, message: "boom"))
        await model.request(.createQueue)
        #expect(model.phase == .failed("error.unknown.detail"))
        await runner.fail(PrivilegedFailure(number: 99, message: ""))
        await model.request(.createQueue)
        #expect(model.phase == .failed("error.unknown"))
        await model.load()
        #expect(model.phase == .ready)
    }

    @Test func inspectionFailureIsReported() async {
        let (model, _, box) = make(queues: [])
        box.failing = true
        await model.load()
        #expect(model.phase == .failed("error.inspect"))
    }

    @Test func nativeStates() async {
        let older = SetupReceipt(version: "0.9.0", queue: "Q", createdQueue: true)
        let (updating, _, _) = make(queues: [RawQueue(name: "Q", deviceURI: uri, ppd: nativePPD)], receipt: older)
        await updating.load()
        #expect(updating.offers == [.update, .uninstall])
        #expect(updating.summaryKey == "summary.nativeOlder")
        #expect(updating.summary == "summary.nativeOlder")
        await updating.request(.update)
        #expect(updating.phase == .finished(.update))

        let current = SetupReceipt(version: "1.0.0", queue: "Q", createdQueue: true)
        let (model, _, _) = make(queues: [RawQueue(name: "Q", deviceURI: uri, ppd: nativePPD)], receipt: current)
        await model.load()
        #expect(model.offers == [.uninstall])
        #expect(model.summaryKey == "summary.nativeCurrent")
        await model.request(.createQueue)
        #expect(model.phase == .ready)
        await model.request(.uninstall)
        #expect(model.confirmationText == "confirm.uninstall")
    }

    @Test func uninstallOfSwitchedQueueOnMacOS27Warns() async {
        let receipt = SetupReceipt(version: "1.0.0", queue: "Q", createdQueue: false, backupPath: "/b")
        let (model, _, _) = make(queues: [RawQueue(name: "Q", deviceURI: uri, ppd: nativePPD)], receipt: receipt, os: 27)
        await model.load()
        await model.request(.uninstall)
        #expect(model.confirmationText == "confirm.uninstall.restore27")
    }

    @Test func confirmationTextIsNilOutsideConfirmation() async {
        let (model, _, _) = make(queues: [])
        await model.load()
        #expect(model.confirmationText == nil)
    }

    @Test func severalQueuesRequireAPick() async {
        let (model, runner, _) = make(queues: [
            RawQueue(name: "A", deviceURI: uri, ppd: vendorPPD),
            RawQueue(name: "B", deviceURI: uri, ppd: otherPPD),
        ])
        await model.load()
        #expect(model.needsSelection)
        #expect(model.selected == nil)
        #expect(model.offers.isEmpty)
        #expect(model.summaryKey == "summary.pick")
        await model.request(.switchQueue)
        #expect(await runner.sources.isEmpty)
        model.selectedName = "B"
        #expect(!model.needsSelection)
        #expect(model.selected?.name == "B")
        #expect(model.summaryKey == "summary.other")
        model.selectedName = "missing"
        #expect(model.selected == nil)
    }

    @Test func afterSuccessStateIsRefreshed() async {
        let (model, _, box) = make(queues: [RawQueue(name: "Q", deviceURI: uri, ppd: vendorPPD)])
        await model.load()
        box.set([RawQueue(name: "Q", deviceURI: uri, ppd: nativePPD)])
        await model.request(.switchQueue)
        await model.confirm()
        #expect(model.state?.candidates.first?.driver == .native)
        box.set([])
        let (empty, _, _) = make(queues: [RawQueue(name: "Q", deviceURI: uri, ppd: vendorPPD)])
        await empty.load()
        #expect(empty.selectedName == "Q")
    }

    @Test func refreshDropsAVanishedSelection() async {
        let (model, _, box) = make(queues: [
            RawQueue(name: "A", deviceURI: uri, ppd: vendorPPD),
            RawQueue(name: "B", deviceURI: uri, ppd: vendorPPD),
        ])
        await model.load()
        model.selectedName = "A"
        box.set([RawQueue(name: "B", deviceURI: uri, ppd: nativePPD)])
        await model.request(.switchQueue)
        await model.confirm()
        #expect(model.selectedName == "B")
    }

    @Test func dismissAndCloseReportOnce() async {
        final class Log: @unchecked Sendable { var outcomes: [SetupOutcome] = [] }
        let log = Log()
        let (model, _, _) = make(queues: []) { log.outcomes.append($0) }
        model.dismiss()
        model.dismiss()
        model.close()
        #expect(log.outcomes == [.cancelled])
        let other = Log()
        let (second, _, _) = make(queues: []) { other.outcomes.append($0) }
        second.close()
        second.dismiss()
        #expect(other.outcomes == [.completed])
    }

    @Test func messagesForEveryReason() {
        #expect(SetupViewModel.message(for: .deviceMissing) == "error.deviceMissing")
        #expect(SetupViewModel.message(for: .usage) == "error.unknown")
        #expect(SetupViewModel.message(for: .unknown("")) == "error.unknown")
        #expect(SetupViewModel.message(for: .unknown("why")) == "error.unknown.detail")
    }

    @Test func liveDependenciesAreWired() {
        let dependencies = SetupDependencies.live(scriptURL: URL(fileURLWithPath: "/App/setup.sh"), bundledVersion: "1.2.3", osMajor: 26,
                                                  runner: Runner())
        #expect(dependencies.executor.scriptPath == "/App/setup.sh")
        #expect(dependencies.inspector.bundledVersion == "1.2.3")
        #expect(dependencies.inspector.osMajor == 26)
        _ = SetupFeature.sheet(dependencies)
    }
}

@Suite struct SetupCatalogTests {
    private static let catalog: [String: [String: String]] = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AppResources/Setup.xcstrings")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let strings = root["strings"] as? [String: [String: Any]] else { return [:] }
        return strings.mapValues { entry in
            var values: [String: String] = [:]
            let localizations = entry["localizations"] as? [String: [String: Any]] ?? [:]
            for (language, body) in localizations {
                values[language] = (body["stringUnit"] as? [String: Any])?["value"] as? String
            }
            return values
        }
    }()

    private static let usedKeys: [String] = [
        "title", "loading", "working", "prompt", "driver.unknown", "summary.pick", "summary.none", "summary.vendor",
        "summary.vendorIntelMac", "summary.other", "summary.nativeOlder", "summary.nativeCurrent", "confirm.switch", "confirm.uninstall",
        "confirm.uninstall.restore27", "picker.title", "action.create", "action.switch", "action.update",
        "action.uninstall", "action.close", "action.cancel", "action.continue", "action.retry", "action.done",
        "done.install", "done.uninstall", "error.inspect", "error.invalidInput", "error.unknown.detail",
    ] + [SetupFailureReason.invalidQueueName, .invalidDeviceURI, .deviceMissing, .unsafePath, .installFailed,
         .payloadMissing, .notInstalled, .otherQueueInstalled, .backupMissing, .usage].map(\.key)

    @Test func everyUsedKeyHasEnglishAndRussian() {
        for key in Self.usedKeys {
            #expect((Self.catalog[key]?["en"] ?? "").isEmpty == false, "en \(key)")
            #expect((Self.catalog[key]?["ru"] ?? "").isEmpty == false, "ru \(key)")
        }
    }

    @Test func noUnusedKeys() {
        #expect(Set(Self.catalog.keys) == Set(Self.usedKeys))
    }

    @Test func placeholdersMatchBetweenLanguages() {
        for (key, values) in Self.catalog {
            let en = values["en"] ?? ""
            let ru = values["ru"] ?? ""
            for token in ["%@", "%1$@", "%2$@"] {
                #expect(en.contains(token) == ru.contains(token), "\(key) \(token)")
            }
        }
    }

    @Test func textFormatsArguments() {
        #expect(SetupText.string("missing.key") == "missing.key")
        #expect(SetupText.string("x %@", ["y"]) == "x y")
    }

    @Test func actionAndDoneKeysExist() {
        for action in SetupAction.allCases {
            #expect(Self.catalog[SetupSheetView.actionKey(action)] != nil)
        }
        #expect(Self.catalog[SetupSheetView.doneKey(.uninstall)] != nil)
        #expect(Self.catalog[SetupSheetView.doneKey(.update)] != nil)
    }
}
