import CoreGraphics
import Foundation
import MFCCore
import Testing

@testable import PrinterFeature

@MainActor
@Suite struct OptionFormTests {
    @Test func showsSixOptionsWithPPDDefaults() async throws {
        let (model, _, _) = try await makeModel()
        await model.refresh()
        let options = try #require(model.ppd?.options)
        #expect(options.map(\.keyword) == [
            "PageSize", "Resolution", "InputSlot", "MediaType", "brlaserEconomode", "brlaserDensityAdjust",
        ])
        let values = Dictionary(uniqueKeysWithValues: options.map { ($0.keyword, model.value(for: $0)) })
        #expect(values["PageSize"] == "A4")
        #expect(values["Resolution"] == "600dpi")
        #expect(values["InputSlot"] == "Auto")
        #expect(values["MediaType"] == "PLAIN")
        #expect(values["brlaserEconomode"] == "False")
        #expect(values["brlaserDensityAdjust"] == "100")
    }

    @Test func selectCallsSetUserDefaultOnce() async throws {
        let (model, _, defaults) = try await makeModel()
        await model.refresh()
        let option = try #require(model.ppd?.option("Resolution"))
        await model.select(option: option, choice: "1200x600dpi")
        #expect(await defaults.userCalls == [["Brother_MFC_7360N", "Resolution", "1200x600dpi"]])
        #expect(model.value(for: option) == "1200x600dpi")
    }

    @Test func invalidChoiceIsIgnored() async throws {
        let (model, _, defaults) = try await makeModel()
        await model.refresh()
        let option = try #require(model.ppd?.option("Resolution"))
        await model.select(option: option, choice: "9999dpi")
        #expect(await defaults.userCalls.isEmpty)
    }

    @Test func selectWorksForAnotherOption() async throws {
        let (model, _, defaults) = try await makeModel()
        await model.refresh()
        let option = try #require(model.ppd?.option("MediaType"))
        await model.select(option: option, choice: "THICK")
        #expect(await defaults.userCalls == [["Brother_MFC_7360N", "MediaType", "THICK"]])
    }
}

@Suite struct ReasonTests {
    @Test func everyReasonProducesBothLanguages() throws {
        let catalog = try loadCatalog()
        let keywords = ["none", "media-empty", "toner-low", "cover-open", "paused", "offline", "toner-low-warning"]
        for keyword in keywords {
            let message = try #require(Reasons.messages(for: [keyword]).first)
            let key = try #require(message.catalogKey)
            let entry = try #require(catalog[key], "missing \(key)")
            #expect(entry["en"]?.isEmpty == false)
            #expect(entry["ru"]?.isEmpty == false)
        }
    }

    @Test func unknownKeywordShowsRawKeyword() throws {
        let message = try #require(Reasons.messages(for: ["frobnicated-state"]).first)
        #expect(message == .key("reason.unknown", ["frobnicated-state"]))
        let catalog = try loadCatalog()
        for language in ["en", "ru"] {
            let template = try #require(catalog["reason.unknown"]?[language])
            #expect(PrinterText.format(template, ["frobnicated-state"]).contains("frobnicated-state"))
        }
    }

    @Test func noneAloneMeansReadyAndNoneIsHiddenAmongOthers() {
        #expect(Reasons.messages(for: []) == [.key("reason.none")])
        #expect(Reasons.messages(for: ["none", "paused"]) == [.key("reason.paused")])
    }
}

@MainActor
@Suite struct JobTests {
    @Test func cancelIsOfferedOnlyForOwnActiveJobs() async throws {
        let jobs = [
            PrintJob(id: 1, name: "mine", user: "user", state: .pending),
            PrintJob(id: 2, name: "theirs", user: "other", state: .processing),
            PrintJob(id: 3, name: "mine done", user: "user", state: .completed),
        ]
        let (model, printer, _) = try await makeModel(jobs: jobs)
        await model.refresh()
        #expect(model.canCancel(jobs[0]))
        #expect(!model.canCancel(jobs[1]))
        #expect(!model.canCancel(jobs[2]))
        model.requestCancel(jobs[1])
        #expect(model.confirmation == nil)
        model.requestCancel(jobs[0])
        #expect(model.confirmation == .cancelJob(id: 1, name: "mine"))
        #expect(await printer.canceled.isEmpty)
        await model.confirm()
        let canceled = await printer.canceled
        #expect(canceled.count == 1)
        #expect(canceled.first?.id == 1)
        #expect(canceled.first?.user == "user")
    }

    @Test func privateJobsHaveFallbackTitleAndCannotBeCanceled() async throws {
        let hidden = PrintJob(id: 5, name: "", user: "", state: .pending)
        let (model, _, _) = try await makeModel(jobs: [hidden], user: "")
        await model.refresh()
        #expect(JobDisplay.title(hidden) == PrinterText.string("jobs.private"))
        #expect(PrinterText.lookup("jobs.private", in: PrinterText.bundle) != "")
        #expect(!model.canCancel(hidden))
        #expect(JobDisplay.title(PrintJob(id: 6, name: "A", user: "x", state: .pending)) == "A")
        let catalog = try loadCatalog()
        #expect(catalog["jobs.private"]?["ru"] == "Частное задание")
    }

    @Test func activeAndRecentAreSplit() async throws {
        let jobs = [
            PrintJob(id: 1, name: "a", user: "user", state: .pending),
            PrintJob(id: 2, name: "b", user: "user", state: .completed),
        ]
        let (model, _, _) = try await makeModel(jobs: jobs)
        await model.refresh()
        #expect(model.activeJobs.map(\.id) == [1])
        #expect(model.recentJobs.map(\.id) == [2])
    }

    @Test func absentQueueNeedsSetup() async throws {
        let (model, printer, _) = try await makeModel()
        await printer.setReachable(false)
        await model.refresh()
        #expect(model.needsSetup)
        #expect(model.attributes == nil)
        #expect(model.jobs.isEmpty)
        #expect(model.hasLoaded)
        await printer.setReachable(true)
        await model.refresh()
        #expect(!model.needsSetup)
        #expect(model.attributes != nil)
    }

    @Test func setUpCallbackIsInvoked() async throws {
        let counter = CallCounter()
        let (model, _, _) = try await makeModel(onSetUpPrinter: { counter.bump() })
        #expect(model.canSetUpPrinter)
        model.requestSetUp()
        #expect(counter.value == 1)
    }

    @Test func withoutCallbackSetUpIsHidden() async throws {
        let (model, _, _) = try await makeModel()
        #expect(!model.canSetUpPrinter)
        model.requestSetUp()
    }
}

@MainActor
final class CallCounter {
    private(set) var value = 0
    func bump() { value += 1 }
}

struct SampleFailure: Error, LocalizedError {
    var errorDescription: String? { "sample failure" }
}

@MainActor
@Suite struct JobControlTests {
    @Test func foreignJobsAreCanceledThroughLocalControl() async throws {
        let jobs = [PrintJob(id: 2, name: "theirs", user: "other", state: .pending)]
        let control = FakeControl()
        let (model, printer, _) = try await makeModel(jobs: jobs, control: control)
        await model.refresh()
        #expect(model.canCancel(jobs[0]))
        model.requestCancel(jobs[0])
        await model.confirm()
        #expect(await control.canceled == [2])
        #expect(await printer.canceled.isEmpty)
    }

    @Test func cancelFailureIsReported() async throws {
        let jobs = [PrintJob(id: 1, name: "mine", user: "user", state: .pending)]
        let (model, printer, _) = try await makeModel(jobs: jobs)
        await printer.setActionFailure(SampleFailure())
        await model.refresh()
        model.requestCancel(jobs[0])
        await model.confirm()
        #expect(model.errorMessage == "sample failure")
        #expect(!model.isBusy)
    }

    @Test func cancelOfVanishedJobIsIgnored() async throws {
        let jobs = [PrintJob(id: 1, name: "mine", user: "user", state: .pending)]
        let (model, printer, _) = try await makeModel(jobs: jobs)
        await model.refresh()
        await model.confirm(.cancelJob(id: 99, name: "gone"))
        #expect(await printer.canceled.isEmpty)
        #expect(model.errorMessage == nil)
    }

    @Test func confirmationsHaveStableIdentifiers() {
        #expect(Confirmation.testPage.id == "testPage")
        #expect(Confirmation.cancelJob(id: 3, name: "x").id == "cancel-3")
        #expect(Confirmation.cancelJob(id: 3, name: "x").isDestructive)
        #expect(!Confirmation.testPage.isDestructive)
        #expect(ConfirmationText.title(nil) == "")
        #expect(ConfirmationText.message(nil) == "")
        #expect(ConfirmationText.action(nil) == "")
        #expect(!ConfirmationText.title(.testPage).isEmpty)
        #expect(!ConfirmationText.message(.cancelJob(id: 1, name: "n")).isEmpty)
        #expect(!ConfirmationText.action(.cancelJob(id: 1, name: "n")).isEmpty)
        #expect(ConfirmationText.action(.testPage) != ConfirmationText.action(.cancelJob(id: 1, name: "n")))
    }
}

@MainActor
@Suite struct PauseTests {
    @Test func pauseAndResumeUseLocalControl() async throws {
        let control = FakeControl()
        let (model, _, _) = try await makeModel(control: control)
        await model.refresh()
        #expect(model.canPause)
        await model.setQueuePaused(true)
        await model.setQueuePaused(false)
        #expect(await control.paused == 1)
        #expect(await control.resumed == 1)
    }

    @Test func withoutControlPauseIsUnavailable() async throws {
        let (model, _, _) = try await makeModel()
        #expect(!model.canPause)
        #expect(!model.canCancelAny)
        await model.setQueuePaused(true)
        #expect(model.errorMessage == nil)
    }

    @Test func pauseFailureIsReported() async throws {
        let control = FakeControl()
        await control.setFailure(SampleFailure())
        let (model, _, _) = try await makeModel(control: control)
        await model.setQueuePaused(true)
        #expect(model.errorMessage == "sample failure")
    }

    @Test func pausedStateFollowsAttributesAndReasons() async throws {
        let (model, printer, _) = try await makeModel()
        #expect(!model.isQueuePaused)
        await model.refresh()
        #expect(!model.isQueuePaused)
        var attributes = FakePrinter.sampleAttributes(reasons: ["paused"])
        await printer.setAttributes(attributes)
        await model.refresh()
        #expect(model.isQueuePaused)
        attributes = FakePrinter.sampleAttributes()
        attributes.state = .stopped
        await printer.setAttributes(attributes)
        await model.refresh()
        #expect(model.isQueuePaused)
    }
}

@MainActor
@Suite struct TestPageTests {
    @Test func generatedPDFIsOneA4Page() throws {
        let data = try #require(TestPage.makePDF(title: "t", generatedAt: Date(timeIntervalSince1970: 0), machine: "m"))
        let provider = try #require(CGDataProvider(data: data as CFData))
        let document = try #require(CGPDFDocument(provider))
        #expect(document.numberOfPages == 1)
        let box = try #require(document.page(at: 1)?.getBoxRect(.mediaBox))
        #expect(box.width == 595)
        #expect(box.height == 842)
    }

    @Test func printingRequiresConfirmation() async throws {
        let (model, printer, _) = try await makeModel(user: "tester")
        await model.refresh()
        await model.confirm()
        #expect(await printer.printed.isEmpty)
        model.requestTestPage()
        #expect(model.confirmation == .testPage)
        #expect(await printer.printed.isEmpty)
        model.dismissConfirmation()
        await model.confirm()
        #expect(await printer.printed.isEmpty)
        model.requestTestPage()
        await model.confirm()
        let printed = await printer.printed
        #expect(printed.count == 1)
        #expect(printed.first?.user == "tester")
        #expect(printed.first?.data.starts(with: Data("%PDF".utf8)) == true)
        #expect(model.confirmation == nil)
        #expect(model.notice == .key("notice.testPageSent", ["42"]))
        model.requestTestPage()
        let chosen = model.confirmation
        model.dismissConfirmation()
        await model.confirm(chosen)
        #expect(await printer.printed.count == 2)
    }

    @Test func printFailureIsReported() async throws {
        let (model, printer, _) = try await makeModel()
        await printer.setActionFailure(SampleFailure())
        model.requestTestPage()
        await model.confirm()
        #expect(model.errorMessage == "sample failure")
        #expect(model.notice == nil)
    }

    @Test func testPageErrorIsLocalized() {
        #expect(PrinterFeatureError.testPageFailed.errorDescription == PrinterText.string("error.testPageFailed"))
    }
}

@MainActor
@Suite struct PollingTests {
    private func waitFor(_ condition: @MainActor () async -> Bool) async -> Bool {
        for _ in 0..<500 {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }

    @Test func pollsEveryTickAndStopsWhenHidden() async throws {
        let clock = TickSleeper()
        let (model, _, _) = try await makeModel(sleeper: clock.sleeper())
        model.startPolling()
        model.startPolling()
        #expect(model.isPolling)
        #expect(await waitFor { model.refreshCount == 1 })
        await clock.release()
        #expect(await waitFor { model.refreshCount == 2 })
        model.stopPolling()
        #expect(!model.isPolling)
        await clock.release(5)
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.refreshCount == 2)
    }

    @Test func intervalIsFiveSeconds() async throws {
        let recorded = DurationBox()
        let (model, _, _) = try await makeModel(sleeper: { duration in
            await recorded.set(duration)
            try await Task.sleep(for: .seconds(60))
        })
        model.startPolling()
        #expect(await waitFor { await recorded.value != nil })
        model.stopPolling()
        #expect(await recorded.value == .seconds(5))
    }

    @Test func throwingSleeperEndsPolling() async throws {
        let (model, _, _) = try await makeModel(sleeper: { _ in throw CancellationError() })
        model.startPolling()
        #expect(await waitFor { model.refreshCount == 1 })
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.refreshCount == 1)
        model.stopPolling()
    }

    @Test func defaultSleeperWaits() async throws {
        let printer = FakePrinter(ppd: try loadPPD())
        let dependencies = PrinterDependencies(
            printer: printer, defaults: FakeDefaults(queues: []), settings: AppSettingsStore(suiteName: "mfcdesk.printer.tests"))
        let model = PrinterModel(dependencies: dependencies, interval: .milliseconds(10))
        model.startPolling()
        #expect(await waitFor { model.refreshCount >= 2 })
        model.stopPolling()
    }
}

actor DurationBox {
    private(set) var value: Duration?
    func set(_ duration: Duration) { value = duration }
}

@MainActor
@Suite struct DeviceSettingsTests {
    private let status = DeviceStatus(
        code: 40000, display: "Sleep", toner: .low, pageCount: 10108,
        variables: ["POWERSAVETIME": "3", "ECONOMODE": "OFF", "DENSITY": "0"], checkedAt: Date(timeIntervalSince1970: 1000))

    @Test func statusRowsFollowDeviceStatus() async throws {
        let (model, printer, _) = try await makeModel(deviceStatus: status, acceptsCommands: true)
        await model.refresh()
        #expect(model.showsStatusRows)
        let loaded = try #require(model.deviceStatus)
        #expect(StatusFormat.tonerKey(loaded.toner) == "toner.low")
        #expect(StatusFormat.pages(10108, locale: Locale(identifier: "en_US")) == "10,108")
        #expect(StatusFormat.deviceMessage(loaded) == .key("status.sleeping"))
        let odd = DeviceStatus(code: 30001, display: "Servicio")
        #expect(StatusFormat.deviceMessage(odd) == .key("status.deviceMessage", ["Servicio", "30001"]))
        #expect(StatusFormat.deviceMessage(DeviceStatus(code: 10001, display: "Ready")) == nil)
        #expect(StatusFormat.deviceMessage(DeviceStatus(code: 30001, display: "")) == nil)
        #expect(StatusFormat.deviceMessage(DeviceStatus(code: nil, display: "Odd")) == .key("status.deviceMessage", ["Odd", "?"]))
        let now = Date(timeIntervalSince1970: 1120)
        #expect(StatusFormat.checked(Date(timeIntervalSince1970: 1000), now: now, locale: Locale(identifier: "en_US")).contains("2 minutes"))
        await model.refreshDeviceStatus()
        #expect(await printer.refreshRequests == 1)
    }

    @Test func statusRowsAreHiddenWhenCommandsAreNotAccepted() async throws {
        let (model, printer, _) = try await makeModel(deviceStatus: status, acceptsCommands: false)
        await model.refresh()
        #expect(!model.showsStatusRows)
        await model.refreshDeviceStatus()
        await model.setDeviceDefault(.density, value: 2)
        #expect(await printer.refreshRequests == 0)
        #expect(await printer.deviceDefaults.isEmpty)
    }

    @Test func settingsSendWhitelistedValuesOnly() async throws {
        let (model, printer, _) = try await makeModel(user: "tester", deviceStatus: status, acceptsCommands: true)
        await model.refresh()
        await model.setDeviceDefault(.sleepMinutes, value: 30)
        await model.setDeviceDefault(.tonerSave, value: 1)
        await model.setDeviceDefault(.tonerSave, value: 0)
        await model.setDeviceDefault(.density, value: -6)
        await model.setDeviceDefault(.sleepMinutes, value: 211)
        await model.setDeviceDefault(.density, value: 7)
        #expect(await printer.deviceDefaults == [
            ["POWERSAVETIME", "30", "tester"], ["ECONOMODE", "ON", "tester"], ["ECONOMODE", "OFF", "tester"],
            ["DENSITY", "-6", "tester"],
        ])
        #expect(DeviceSetting.density.current(in: status) == 0)
        #expect(DeviceSetting.sleepMinutes.current(in: status) == 3)
        #expect(DeviceSetting.tonerSave.current(in: status) == 0)
        #expect(DeviceSetting.tonerSave.current(in: DeviceStatus(variables: ["ECONOMODE": "on"])) == 1)
        #expect(DeviceSetting.density.current(in: nil) == nil)
    }

    @Test func failuresAreReported() async throws {
        let (model, printer, _) = try await makeModel(deviceStatus: status, acceptsCommands: true)
        await model.refresh()
        await printer.setActionFailure(SampleFailure())
        await model.refreshDeviceStatus()
        #expect(model.errorMessage == "sample failure")
        await model.setDeviceDefault(.density, value: 1)
        #expect(model.errorMessage == "sample failure")
    }
}

@MainActor
@Suite struct SupplyTests {
    private let status = DeviceStatus(pageCount: 10108, checkedAt: Date())

    private func seeded() async -> FakeSupplies {
        let supplies = FakeSupplies()
        await supplies.setState(SuppliesState(records: [
            SupplyRecord(part: .toner, modelID: "TN-2220", installedAtPage: 9000, installedAt: Date()),
        ]))
        return supplies
    }

    @Test func rowsShowEstimateAndNotRecorded() async throws {
        let (model, _, _) = try await makeModel(supplies: await seeded(), deviceStatus: status, acceptsCommands: true)
        await model.refresh()
        let rows = model.supplyRows
        #expect(rows.count == 2)
        let toner = try #require(rows.first { $0.part == .toner })
        #expect(toner.estimate?.remainingPages == 2600 - 1108)
        #expect(toner.statusMessage == .key("supply.left", [StatusFormat.pages(1492)]))
        #expect(toner.titleKey == "supply.toner")
        let drum = try #require(rows.first { $0.part == .drum })
        #expect(drum.statusMessage == .key("supply.notRecorded"))
        #expect(drum.titleKey == "supply.drum")
    }

    @Test func unknownPageCountShowsHint() async throws {
        let (model, _, _) = try await makeModel(supplies: await seeded())
        await model.refresh()
        let toner = try #require(model.supplyRows.first { $0.part == .toner })
        #expect(toner.estimate == nil)
        #expect(toner.statusMessage == .key("supply.unknownPages"))
    }

    @Test func lowWarningUnderTenPercent() async throws {
        let (model, _, _) = try await makeModel(
            supplies: await seeded(), deviceStatus: DeviceStatus(pageCount: 11700), acceptsCommands: true)
        await model.refresh()
        let toner = try #require(model.supplyRows.first { $0.part == .toner })
        #expect(toner.estimate?.isLow == true)
    }

    @Test func noRowsWithoutStore() async throws {
        let (model, _, _) = try await makeModel(deviceStatus: status, acceptsCommands: true)
        await model.refresh()
        #expect(model.supplyRows.isEmpty)
        #expect(!model.canRecordSupplies)
        await model.beginReplacement(part: .toner)
        #expect(model.replacementDraft == nil)
        await model.saveReplacement()
    }

    @Test func replacementDefaultsToFreshPageCountAndSaves() async throws {
        let supplies = await seeded()
        let (model, printer, _) = try await makeModel(supplies: supplies, deviceStatus: status, acceptsCommands: true)
        await model.refresh()
        #expect(model.canRecordSupplies)
        await model.beginReplacement(part: .drum)
        #expect(await printer.refreshRequests == 1)
        var draft = try #require(model.replacementDraft)
        #expect(draft.part == .drum)
        #expect(draft.modelID == "DR-2200")
        #expect(draft.pageText == "10108")
        draft.pageText = "10000"
        model.replacementDraft = draft
        await model.saveReplacement()
        #expect(await supplies.recorded == [["drum", "DR-2200", "10000"]])
        #expect(model.replacementDraft == nil)
        #expect(model.notice == .key("notice.supplyRecorded"))
        let drum = try #require(model.supplyRows.first { $0.part == .drum })
        #expect(drum.estimate?.remainingPages == 12000 - 108)
    }

    @Test func replacementPrefersLastRecordedModelAndCancels() async throws {
        let (model, _, _) = try await makeModel(supplies: await seeded())
        await model.refresh()
        await model.beginReplacement(part: .toner)
        #expect(model.replacementDraft?.modelID == "TN-2220")
        #expect(model.replacementDraft?.pageText == "")
        model.cancelReplacement()
        #expect(model.replacementDraft == nil)
    }

    @Test func invalidReplacementIsNotSent() async throws {
        let supplies = await seeded()
        let (model, _, _) = try await makeModel(supplies: supplies, deviceStatus: status, acceptsCommands: true)
        await model.refresh()
        await model.beginReplacement(part: .toner)
        var draft = try #require(model.replacementDraft)
        draft.pageText = "abc"
        #expect(!draft.isValid)
        model.replacementDraft = draft
        await model.saveReplacement()
        draft.pageText = "5"
        draft.modelID = "DR-2200"
        #expect(!draft.isValid)
        model.replacementDraft = draft
        await model.saveReplacement()
        draft.pageText = "99999999"
        draft.modelID = "TN-2220"
        #expect(draft.page == nil)
        #expect(await supplies.recorded.isEmpty)
        #expect(model.replacementDraft != nil)
    }

    @Test func saveFailureIsReported() async throws {
        let supplies = await seeded()
        await supplies.setFailure(SampleFailure())
        let (model, _, _) = try await makeModel(supplies: supplies, deviceStatus: status, acceptsCommands: true)
        await model.refresh()
        await model.beginReplacement(part: .toner)
        await model.saveReplacement()
        #expect(model.errorMessage == "sample failure")
        #expect(model.replacementDraft != nil)
    }

    @Test func realStoreFeedsTheModel() async throws {
        let store = LocalSuppliesStore(fileURL: temporaryFile())
        let (model, _, _) = try await makeModel(supplies: store, deviceStatus: status, acceptsCommands: true)
        await model.refresh()
        await model.beginReplacement(part: .toner)
        await model.saveReplacement()
        let toner = try #require(model.supplyRows.first { $0.part == .toner })
        #expect(toner.estimate?.remainingPages == 1200)
    }
}

@Suite struct StatusTextTests {
    @Test func statusReasonsMapToMessages() {
        #expect(Reasons.messages(for: []) == [.key("reason.none")])
        #expect(Reasons.messages(for: ["none"]) == [.key("reason.none")])
        #expect(Reasons.messages(for: [" toner-low-warning "]) == [.key("reason.toner-low")])
        #expect(Reasons.messages(for: ["weird-error"]) == [.key("reason.unknown", ["weird-error"])])
        #expect(Reasons.base("paused-report") == "paused")
        #expect(Reasons.base("paused") == "paused")
    }

    @Test func optionFallbacksUseTranslationsThenLabels() {
        let choice = PPDChoice(keyword: "X", label: "Label", translations: ["ru": "Метка"])
        let option = PPDOption(keyword: "Unknown", label: "Opt", type: "PickOne", choices: [choice], defaultChoice: "X", translations: ["ru": "Опция"])
        #expect(OptionNames.fallback(option: option, languageCode: "ru") == "Опция")
        #expect(OptionNames.fallback(option: option, languageCode: "de") == "Opt")
        #expect(OptionNames.fallback(option: option, languageCode: nil) == "Opt")
        #expect(OptionNames.fallback(choice: choice, languageCode: "ru") == "Метка")
        #expect(OptionNames.fallback(choice: choice, languageCode: nil) == "Label")
        #expect(OptionNames.optionTitle(option) == "Opt" || OptionNames.optionTitle(option) == "Опция")
        #expect(OptionNames.choiceTitle(choice, of: option) == "Label" || OptionNames.choiceTitle(choice, of: option) == "Метка")
        #expect(OptionNames.density(PPDChoice(keyword: "abc", label: "odd")) == .verbatim("odd"))
        #expect(Message.verbatim("x").resolved() == "x")
        #expect(Message.verbatim("x").catalogKey == nil)
        #expect(PrinterText.format("plain", []) == "plain")
    }
}

@Suite struct CatalogTests {
    @Test func everyKeyHasEnglishAndRussian() throws {
        let catalog = try loadCatalog()
        #expect(!catalog.isEmpty)
        for (key, values) in catalog {
            #expect(values["en"]?.isEmpty == false, "en missing for \(key)")
            #expect(values["ru"]?.isEmpty == false, "ru missing for \(key)")
        }
    }

    private func usedKeys() throws -> Set<String> {
        let pattern = try NSRegularExpression(pattern: #"(?<!systemName: )"([a-zA-Z]+(?:\.[A-Za-z0-9_-]+)+)""#)
        let files = try FileManager.default.contentsOfDirectory(at: Paths.sources, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" && $0.lastPathComponent != "LocalSuppliesStore.swift" }
        var used: Set<String> = []
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let range = Range(match.range(at: 1), in: text) { used.insert(String(text[range])) }
            }
        }
        return used
    }

    @Test func everyKeyUsedInCodeExists() throws {
        let catalog = try loadCatalog()
        let used = try usedKeys()
        #expect(used.count > 30)
        for key in used where !key.hasPrefix("mfcdesk.") {
            #expect(catalog[key] != nil, "missing key \(key)")
        }
    }

    @Test func noCatalogKeyIsUnused() throws {
        let catalog = try loadCatalog()
        let used = try usedKeys()
        let dynamicPrefixes = ["state.", "job.state.", "toner.", "reason.", "option.", "choice."]
        for key in catalog.keys where !used.contains(key) {
            #expect(dynamicPrefixes.contains { key.hasPrefix($0) }, "unused key \(key)")
        }
    }

    @Test func noRemoteWordingRemains() throws {
        let catalog = try loadCatalog()
        let banned = ["shared", "pair", "another mac", "same network", "everyone", "общий", "общем", "общего", "сопряж"]
        for (key, values) in catalog {
            for (language, text) in values {
                for word in banned {
                    #expect(!text.lowercased().contains(word), "\(key) (\(language)) mentions \(word)")
                }
            }
        }
    }

    @Test func dynamicKeysExist() throws {
        let catalog = try loadCatalog()
        for state in [PrinterState.idle, .processing, .stopped, .unknown] {
            #expect(catalog["state.\(state.rawValue)"] != nil)
        }
        for state in [JobState.pending, .held, .processing, .stopped, .canceled, .aborted, .completed, .unknown] {
            #expect(catalog["job.state.\(state.rawValue)"] != nil)
        }
        for toner in [TonerState.ok, .low, .empty, .unknown] {
            #expect(catalog[StatusFormat.tonerKey(toner)] != nil)
        }
        for reason in Reasons.known { #expect(catalog["reason.\(reason)"] != nil, "reason \(reason)") }
        for key in ["setup.title", "setup.detail", "setup.action"] {
            #expect(catalog[key]?["en"] != nil && catalog[key]?["ru"] != nil)
        }
    }

    @Test func everyPPDOptionAndChoiceHasATranslation() throws {
        let catalog = try loadCatalog()
        let document = try loadPPD()
        #expect(document.options.count == 6)
        for option in document.options {
            let optionKey = try #require(OptionNames.option(option).catalogKey)
            #expect(catalog[optionKey] != nil, "missing \(optionKey)")
            for choice in option.choices {
                let message = OptionNames.choice(choice, of: option)
                let key = try #require(message.catalogKey, "no key for \(option.keyword) \(choice.keyword)")
                #expect(catalog[key] != nil, "missing \(key)")
            }
        }
    }

    @Test func densityMessagesCarrySign() {
        #expect(OptionNames.density(PPDChoice(keyword: "94", label: "-6 (lighter)")) == .key("choice.density.lighter", ["-6"]))
        #expect(OptionNames.density(PPDChoice(keyword: "103", label: "+3 (darker)")) == .key("choice.density.darker", ["+3"]))
        #expect(OptionNames.density(PPDChoice(keyword: "100", label: "0 (default)")) == .key("choice.density.default"))
    }

    @Test func sourcesContainNoComments() throws {
        let directories = [Paths.sources, Paths.appRoot.appendingPathComponent("Tests/PrinterFeatureTests")]
        for directory in directories {
            for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            where file.pathExtension == "swift" {
                let text = try String(contentsOf: file, encoding: .utf8)
                for line in text.split(separator: "\n") {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    #expect(!trimmed.hasPrefix("//") && !trimmed.hasPrefix("/*"), "comment in \(file.lastPathComponent)")
                }
            }
        }
    }
}
