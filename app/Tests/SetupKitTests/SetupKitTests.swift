import Foundation
import IPPKit
import MFCCore
import Testing
@testable import SetupKit

@Suite struct ClassifierTests {
    @Test func nativeFixture() {
        let result = QueueClassifier.classify(ppd: Fixture.text("setup/native-queue.ppd"))
        #expect(result.driver == .native)
        #expect(result.name.contains("brlaser"))
    }

    @Test func shippedPPDIsNativeWhenFiltersUseOurPath() {
        let text = "*PPD-Adobe: \"4.3\"\n*cupsFilter: \"application/vnd.cups-raster 33 /Library/Printers/MFCDesk/Filter/rastertobrlaser\""
        #expect(QueueClassifier.classify(ppd: text).driver == .native)
    }

    @Test func vendorFixture() {
        let result = QueueClassifier.classify(ppd: Fixture.text("setup/vendor-queue.ppd"))
        #expect(result.driver == .vendorIntel)
        #expect(result.name == "Brother MFC-7360N CUPS")
    }

    @Test func vendorByProgramNameOutsideVendorFolder() {
        let text = "*cupsFilter2: \"application/vnd.cups-pdf application/pdf 0 /opt/x/brother_lpdwrapper\""
        #expect(QueueClassifier.classify(ppd: text).driver == .vendorIntel)
        let wrapper = "*cupsFilter: \"application/vnd.cups-raster 100 /usr/libexec/brlpdwrapperMFC\""
        #expect(QueueClassifier.classify(ppd: wrapper).driver == .vendorIntel)
    }

    @Test func otherFixtures() {
        #expect(QueueClassifier.classify(ppd: Fixture.text("setup/other-queue.ppd")).driver == .other)
        #expect(QueueClassifier.classify(ppd: Fixture.text("setup/generic-queue.ppd")).driver == .other)
        #expect(QueueClassifier.classify(ppd: Fixture.text("ppd/Brother-MFC-7360N-brlaser.ppd")).driver == .other)
        #expect(QueueClassifier.classify(ppd: Fixture.text("ipp/Brother_MFC_7360N.ppd")).driver == .other)
    }

    @Test func missingPPDIsOtherWithoutName() {
        let result = QueueClassifier.classify(ppd: nil)
        #expect(result.driver == .other)
        #expect(result.name.isEmpty)
    }

    @Test func dashFilterAndMalformedLinesAreIgnored() {
        let text = "*cupsFilter: \"application/vnd.cups-raster 0 -\"\n*cupsFilter: no quotes\n*NickName: broken"
        #expect(QueueClassifier.classify(ppd: text).driver == .other)
        #expect(QueueClassifier.nickName(text) == "")
        #expect(QueueClassifier.nickName("*Other: 1") == "")
    }
}

@Suite struct ValidationTests {
    @Test func queueNames() {
        for good in ["Brother_MFC_7360N", "a", "A.b-c_d", "0queue", "_x"] { #expect(SetupValidation.isValidQueueName(good)) }
        let attacks = ["", "-x", ".x", "a b", "a;b", "a$(id)", "a'b", "a\"b", "a\nb", "../x", "a/b", "q`id`", "é",
                       String(repeating: "a", count: 128)]
        for bad in attacks { #expect(!SetupValidation.isValidQueueName(bad)) }
        #expect(SetupValidation.isValidQueueName(String(repeating: "a", count: 127)))
    }

    @Test func deviceURIs() {
        #expect(SetupValidation.isValidDeviceURI("usb://Brother/MFC-7360N"))
        #expect(SetupValidation.isValidDeviceURI("usb://Brother/MFC-7360N?id=ABC"))
        #expect(SetupValidation.isValidDeviceURI("usb://Brother/MFC-7360N?id=A%20B&x=1.2"))
        let attacks = ["", "usb://Brother/MFC-7360N;reboot", "usb://Brother/MFC-7360N?a='b'", "usb://Brother/MFC-7360Nx",
                       "ipp://h/p", "usb://Brother/MFC-7360N?a=$(id)", "usb://Brother/MFC-7360N?\n"]
        for bad in attacks { #expect(!SetupValidation.isValidDeviceURI(bad)) }
        #expect(SetupValidation.isCandidateURI("usb://Brother/MFC-7360N?id=1"))
        #expect(!SetupValidation.isCandidateURI("usb://HP/LaserJet"))
    }

    @Test func plansAreValidated() throws {
        try SetupValidation.validate(SetupPlan(action: .uninstall, queue: "bad name"))
        try SetupValidation.validate(SetupPlan(action: .createQueue, queue: "Q", deviceURI: "usb://Brother/MFC-7360N"))
        #expect(throws: SetupError.invalidQueueName("a;b")) {
            try SetupValidation.validate(SetupPlan(action: .switchQueue, queue: "a;b"))
        }
        #expect(throws: SetupError.invalidDeviceURI("x")) {
            try SetupValidation.validate(SetupPlan(action: .createQueue, queue: "Q", deviceURI: "x"))
        }
    }

    @Test func versionComparison() {
        #expect(SetupValidation.compareVersions("1.0.0", "1.0.1") == .orderedAscending)
        #expect(SetupValidation.compareVersions("1.10", "1.9") == .orderedDescending)
        #expect(SetupValidation.compareVersions("1.0", "1.0.0") == .orderedSame)
        #expect(SetupValidation.compareVersions("1.x", "1.0") == .orderedSame)
    }
}

@Suite struct AppleScriptTests {
    @Test func literalEscaping() {
        #expect(AppleScriptSource.literal("a\"b\\c\nd\re\tf") == "\"a\\\"b\\\\c\\nd\\re\\tf\"")
    }

    @Test func installSourceQuotesEveryValue() {
        let plan = SetupPlan(action: .createQueue, queue: "Brother_MFC_7360N", deviceURI: "usb://Brother/MFC-7360N?id=1")
        let source = AppleScriptSource.make(scriptPath: "/Applications/MFC Desk.app/setup.sh", plan: plan, prompt: "Set up \"it\"")
        #expect(source == "do shell script \"/bin/sh \" & quoted form of \"/Applications/MFC Desk.app/setup.sh\" & \" \" & quoted form of \"install\" & \" \" & quoted form of \"Brother_MFC_7360N\" & \" \" & quoted form of \"usb://Brother/MFC-7360N?id=1\" with prompt \"Set up \\\"it\\\"\" with administrator privileges")
    }

    @Test func argumentsPerAction() {
        #expect(AppleScriptSource.arguments(for: SetupPlan(action: .uninstall, queue: "Q")) == ["uninstall"])
        #expect(AppleScriptSource.arguments(for: SetupPlan(action: .switchQueue, queue: "Q")) == ["install", "Q"])
        #expect(AppleScriptSource.arguments(for: SetupPlan(action: .update, queue: "Q")) == ["install", "Q"])
        #expect(AppleScriptSource.arguments(for: SetupPlan(action: .createQueue, queue: "Q", deviceURI: "usb://Brother/MFC-7360N"))
            == ["install", "Q", "usb://Brother/MFC-7360N"])
    }

    @Test func scriptPathWithQuotesStaysInsideTheLiteral() {
        let source = AppleScriptSource.make(scriptPath: "/x\" & (do shell script \"id\") & \"", plan: SetupPlan(action: .uninstall, queue: "Q"), prompt: "p")
        #expect(source.contains("quoted form of \"/x\\\" & (do shell script \\\"id\\\") & \\\"\""))
    }
}

@Suite struct ExecutorTests {
    private func executor(_ runner: FakeRunner) -> SetupExecutor {
        SetupExecutor(runner: runner, scriptPath: "/s/setup.sh", prompt: "p")
    }

    @Test func completes() async throws {
        let runner = FakeRunner()
        let result = try await executor(runner).run(SetupPlan(action: .switchQueue, queue: "Q"))
        #expect(result == .completed)
        let sources = await runner.sources
        #expect(sources.count == 1)
        #expect(sources[0].contains("quoted form of \"install\""))
    }

    @Test func cancelMapsToCancelled() async throws {
        let runner = FakeRunner(failure: PrivilegedFailure(number: -128, message: "User canceled."))
        #expect(try await executor(runner).run(SetupPlan(action: .uninstall, queue: "Q")) == .cancelled)
    }

    @Test func exitCodesMapToReasons() async throws {
        let table: [(Int, SetupFailureReason)] = [
            (2, .usage), (3, .invalidQueueName), (4, .invalidDeviceURI), (5, .deviceMissing), (6, .unsafePath),
            (7, .installFailed), (8, .payloadMissing), (9, .notInstalled), (10, .otherQueueInstalled), (11, .backupMissing),
            (99, .unknown("boom")),
        ]
        for (code, reason) in table {
            let runner = FakeRunner(failure: PrivilegedFailure(number: code, message: "boom"))
            #expect(try await executor(runner).run(SetupPlan(action: .update, queue: "Q")) == .failed(reason))
        }
    }

    @Test func invalidPlansNeverReachTheRunner() async {
        let runner = FakeRunner()
        await #expect(throws: SetupError.invalidQueueName("a;b")) {
            try await executor(runner).run(SetupPlan(action: .switchQueue, queue: "a;b"))
        }
        #expect(await runner.sources.isEmpty)
    }

    @Test func reasonKeysAreDistinctExceptUnknown() {
        let reasons: [SetupFailureReason] = [.invalidQueueName, .invalidDeviceURI, .deviceMissing, .unsafePath, .installFailed,
                                             .payloadMissing, .notInstalled, .otherQueueInstalled, .backupMissing]
        #expect(Set(reasons.map(\.key)).count == reasons.count)
        #expect(SetupFailureReason.usage.key == "error.unknown")
        #expect(SetupFailureReason.unknown("x").key == "error.unknown")
    }
}

@Suite struct ReceiptTests {
    private func store(_ name: String) throws -> (FileReceiptStore, URL) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("receipt-\(UUID().uuidString).plist")
        try Fixture.data(name).write(to: url)
        return (FileReceiptStore(path: url.path), url)
    }

    @Test func decodesCreatedReceipt() async throws {
        let (store, url) = try store("setup/receipt-created.plist")
        defer { try? FileManager.default.removeItem(at: url) }
        let receipt = await store.load()
        #expect(receipt == SetupReceipt(version: "1.0.0", queue: "Brother_MFC_7360N", createdQueue: true, backupPath: nil, files: [
            "/Library/Printers/MFCDesk/Filter/rastertobrlaser",
            "/Library/Printers/MFCDesk/Filter/commandtobrpjl",
            "/Library/Printers/PPDs/Contents/Resources/Brother-MFC-7360N-MFCDesk.ppd",
        ]))
    }

    @Test func decodesSwitchedReceipt() async throws {
        let (store, url) = try store("setup/receipt-switched.plist")
        defer { try? FileManager.default.removeItem(at: url) }
        let receipt = await store.load()
        #expect(receipt?.createdQueue == false)
        #expect(receipt?.backupPath == "/Library/Application Support/MFCDesk/backup/Brother_MFC_7360N.ppd")
    }

    @Test func encodeDecodeRoundTrip() async throws {
        let original = SetupReceipt(version: "2.0", queue: "Q", createdQueue: false, backupPath: "/b", files: ["/a"])
        let data = try PropertyListEncoder().encode(original)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("receipt-\(UUID().uuidString).plist")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(await FileReceiptStore(path: url.path).load() == original)
    }

    @Test func missingAndCorruptFilesYieldNil() async throws {
        #expect(await FileReceiptStore(path: "/nonexistent/receipt.plist").load() == nil)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("receipt-\(UUID().uuidString).plist")
        try Data("not a plist".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(await FileReceiptStore(path: url.path).load() == nil)
        #expect(FileReceiptStore().path == FileReceiptStore.defaultPath)
    }
}

@Suite struct InspectionTests {
    private func inspector(_ queues: [RawQueue], receipt: SetupReceipt? = nil, version: String = "1.0.0", os: Int = 26) -> SetupInspector {
        SetupInspector(source: FakeSource(queues: queues), receipts: FakeReceipts(receipt: receipt), bundledVersion: version, osMajor: os)
    }

    private let uri = "usb://Brother/MFC-7360N?id=1"

    @Test func noQueues() async throws {
        let state = try await inspector([]).inspect()
        #expect(state.candidates.isEmpty)
        #expect(state.offers(for: nil) == [.createQueue])
        #expect(!state.needsSelection)
    }

    @Test func unrelatedAndInvalidQueuesAreIgnored() async throws {
        let state = try await inspector([
            RawQueue(name: "Office", deviceURI: "usb://HP/LaserJet", ppd: nil),
            RawQueue(name: "bad name", deviceURI: uri, ppd: nil),
        ]).inspect()
        #expect(state.candidates.isEmpty)
    }

    @Test func vendorQueueOffersSwitch() async throws {
        let state = try await inspector([RawQueue(name: "Brother_MFC_7360N", deviceURI: uri, ppd: Fixture.text("setup/vendor-queue.ppd"))]).inspect()
        let queue = try #require(state.candidates.first)
        #expect(queue.driver == .vendorIntel)
        #expect(state.offers(for: queue) == [.switchQueue])
        let plan = try state.plan(.switchQueue, queue: queue)
        #expect(plan == SetupPlan(action: .switchQueue, queue: "Brother_MFC_7360N", deviceURI: nil))
    }

    @Test func otherQueueGetsTheSameOfferAndNamesItsDriver() async throws {
        let state = try await inspector([RawQueue(name: "Mine", deviceURI: uri, ppd: Fixture.text("setup/other-queue.ppd"))]).inspect()
        let queue = try #require(state.candidates.first)
        #expect(queue.driver == .other)
        #expect(queue.driverName.contains("brlaser"))
        #expect(state.offers(for: queue) == [.switchQueue])
        #expect(try state.plan(.switchQueue, queue: queue).queue == "Mine")
    }

    @Test func nativeVersions() async throws {
        let ppd = Fixture.text("setup/native-queue.ppd")
        let raw = [RawQueue(name: "Q", deviceURI: uri, ppd: ppd)]
        let older = try await inspector(raw, receipt: SetupReceipt(version: "0.9.0", queue: "Q", createdQueue: true), version: "1.0.0").inspect()
        #expect(older.offers(for: older.candidates[0]) == [.update, .uninstall])
        let current = try await inspector(raw, receipt: SetupReceipt(version: "1.0.0", queue: "Q", createdQueue: true), version: "1.0.0").inspect()
        #expect(current.offers(for: current.candidates[0]) == [.uninstall])
        let unknown = try await inspector(raw).inspect()
        #expect(unknown.offers(for: unknown.candidates[0]) == [.update])
    }

    @Test func noneClassOffersCreate() {
        let state = SetupState(candidates: [], receipt: nil, bundledVersion: "1", osMajor: 26)
        #expect(state.offers(for: SetupQueue(name: "Q", deviceURI: uri, driver: .none)) == [.createQueue])
    }

    @Test func receiptWithoutQueueOffersUninstallToo() async throws {
        let state = try await inspector([], receipt: SetupReceipt(version: "1", queue: "Gone", createdQueue: true)).inspect()
        #expect(state.offers(for: nil) == [.createQueue, .uninstall])
        let uninstall = try state.plan(.uninstall, queue: nil)
        #expect(uninstall.queue == "Gone")
        let create = try state.plan(.createQueue, queue: nil, deviceURI: uri)
        #expect(create == SetupPlan(action: .createQueue, queue: "Brother_MFC_7360N", deviceURI: uri))
        #expect(throws: SetupError.invalidDeviceURI("junk")) { try state.plan(.createQueue, queue: nil, deviceURI: "junk") }
    }

    @Test func severalCandidatesAreSortedAndNeedSelection() async throws {
        let state = try await inspector([
            RawQueue(name: "B", deviceURI: uri, ppd: nil),
            RawQueue(name: "A", deviceURI: uri, ppd: Fixture.text("setup/vendor-queue.ppd")),
        ]).inspect()
        #expect(state.candidates.map(\.name) == ["A", "B"])
        #expect(state.needsSelection)
    }

    @Test func uninstallWarningOnMacOS27OnlyForSwitchedQueues() {
        let switched = SetupReceipt(version: "1", queue: "Q", createdQueue: false, backupPath: "/b")
        let created = SetupReceipt(version: "1", queue: "Q", createdQueue: true)
        #expect(SetupState(candidates: [], receipt: switched, bundledVersion: "1", osMajor: 27).uninstallWarnsAboutRestoredDriver())
        #expect(!SetupState(candidates: [], receipt: switched, bundledVersion: "1", osMajor: 26).uninstallWarnsAboutRestoredDriver())
        #expect(!SetupState(candidates: [], receipt: created, bundledVersion: "1", osMajor: 27).uninstallWarnsAboutRestoredDriver())
        #expect(!SetupState(candidates: [], receipt: nil, bundledVersion: "1", osMajor: 27).uninstallWarnsAboutRestoredDriver())
    }

    @Test func sourceFailurePropagates() async {
        let failing = SetupInspector(source: FakeSource(fails: true), receipts: FakeReceipts(), bundledVersion: "1", osMajor: 26)
        await #expect(throws: PrivilegedFailure.self) { try await failing.inspect() }
    }
}

struct ScriptedTransport: HTTPTransport {
    var respond: @Sendable (Data) throws -> HTTPResponse

    func post(_ url: URL, body: Data, contentType: String) async throws -> HTTPResponse { try respond(body) }

    func get(_ url: URL) async throws -> HTTPResponse { HTTPResponse(status: 404, body: Data()) }
}

@Suite struct IPPQueueSourceTests {
    static func reply(code: UInt16 = 0, printers: [(String, String)] = [], payload: Data = Data()) throws -> Data {
        var groups = [IPPGroup(tag: IPPGroup.operation, attributes: [
            IPPAttribute("attributes-charset", .charset("utf-8")),
        ])]
        for (name, uri) in printers {
            groups.append(IPPGroup(tag: IPPGroup.printer, attributes: [
                IPPAttribute("printer-name", .name(name)),
                IPPAttribute("device-uri", .uri(uri)),
            ]))
        }
        return try IPPEncoder.encode(IPPMessage(code: code, requestID: 1, groups: groups, payload: payload))
    }

    static func router(printers: Data, ppds: [String: Data]) -> ScriptedTransport {
        ScriptedTransport { body in
            let request = try IPPDecoder.decode(body)
            if request.code == IPPRequests.cupsGetPrinters { return HTTPResponse(status: 200, body: printers) }
            let uri = request.group(IPPGroup.operation)?.attribute("printer-uri")?.strings.first ?? ""
            let name = uri.split(separator: "/").last.map(String.init) ?? ""
            guard let reply = ppds[name] else { return HTTPResponse(status: 404, body: Data()) }
            return HTTPResponse(status: 200, body: reply)
        }
    }

    @Test func readsDeviceURIAndPPDOverIPP() async throws {
        let native = Data(Fixture.text("setup/native-queue.ppd").utf8)
        let printers = try Self.reply(printers: [
            ("Brother_MFC_7360N", "usb://Brother/MFC-7360N?id=1"), ("Office", "ipp://host/printers/x"), ("NoPPD", "usb://a/b"),
        ])
        let transport = Self.router(printers: printers, ppds: [
            "Brother_MFC_7360N": try Self.reply(payload: native),
            "Office": try Self.reply(payload: Data("not a ppd".utf8)),
        ])
        let queues = try await IPPQueueSource(transport: transport).rawQueues()
        #expect(queues.map(\.name) == ["Brother_MFC_7360N", "Office", "NoPPD"])
        #expect(queues[0].deviceURI == "usb://Brother/MFC-7360N?id=1")
        #expect(queues[0].ppd?.hasPrefix("*PPD-Adobe") == true)
        #expect(queues[1].ppd == nil)
        #expect(queues[2].ppd == nil)
    }

    @Test func noQueuesIsEmpty() async throws {
        let transport = Self.router(printers: try Self.reply(code: 0x0406), ppds: [:])
        #expect(try await IPPQueueSource(transport: transport).rawQueues().isEmpty)
    }

    @Test func transportFailurePropagates() async {
        let source = IPPQueueSource(transport: ScriptedTransport { _ in throw PrivilegedFailure(number: 1, message: "") })
        await #expect(throws: PrivilegedFailure.self) { try await source.rawQueues() }
    }

    @Test func httpErrorPropagates() async {
        let source = IPPQueueSource(transport: ScriptedTransport { _ in HTTPResponse(status: 500, body: Data()) })
        await #expect(throws: IPPError.httpStatus(500)) { try await source.rawQueues() }
    }

    @Test func installedQueueNameIsStable() {
        #expect(SetupKit.installedQueueName == "Brother_MFC_7360N")
    }
}
