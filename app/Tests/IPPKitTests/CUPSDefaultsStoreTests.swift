import Foundation
import MFCCore
import Testing
@testable import IPPKit

@Suite struct CUPSDefaultsStoreTests {
    static let env = ["LC_ALL": "C"]

    static func serverPPD() -> StubTransport {
        let data = (try? Fixtures.data("Brother_MFC_7360N.ppd")) ?? Data()
        return StubTransport { _ in HTTPResponse(status: 200, body: data) }
    }

    static func store(_ launcher: FakeLauncher, queues: [QueueSpec] = [], transport: StubTransport? = nil) throws -> CUPSDefaultsStore {
        let ppd = try Fixtures.ppd()
        return CUPSDefaultsStore(
            launcher: launcher, transport: transport ?? CUPSFixtures.transport(queues),
            ppdFileReader: { _ in nil }, ppdProvider: { _ in ppd })
    }

    @Test func setUserDefaultArguments() async throws {
        let launcher = FakeLauncher()
        try await Self.store(launcher).setUserDefault(queue: "Brother_MFC_7360N", option: "brlaserDensityAdjust", choice: "94")
        #expect(launcher.launches == [LaunchRecord(
            executable: "/usr/bin/lpoptions", arguments: ["-p", "Brother_MFC_7360N", "-o", "brlaserDensityAdjust=94"],
            environment: Self.env)])
    }

    static let brotherFilterPPD = """
    *PPD-Adobe: "4.3"
    *NickName: "Brother MFC-7360N CUPS"
    *cupsVersion: 1.4
    *cupsFilter: "application/vnd.cups-raster 0 /Library/Printers/Brother/Filter/rastertobrother2130.bundle/Contents/MacOS/rastertobrother2130"
    """

    @Test func detectsBrotherFilterInPPDText() throws {
        #expect(CUPSParsing.runsBrotherFilter(Self.brotherFilterPPD))
        #expect(CUPSParsing.ppdNickName(Self.brotherFilterPPD) == "Brother MFC-7360N CUPS")
        let filter2 = "*cupsFilter2: \"application/vnd.cups-pdf application/pdf 0 /Library/Printers/Brother/f\""
        #expect(CUPSParsing.runsBrotherFilter(filter2))
        #expect(!CUPSParsing.runsBrotherFilter("*cupsFilter: \"application/pdf 0 -\"\n*cupsFilter: \"x 33 /Library/Printers/brlaser/Filter/rastertobrlaser\""))
        #expect(!CUPSParsing.runsBrotherFilter("*cupsFilter: \"application/pdf 0 -\""))
        #expect(!CUPSParsing.runsBrotherFilter(""))
    }

    static func ppdRouter(_ queues: [QueueSpec], ppds: [String: Data], failing: Set<String> = []) throws -> StubTransport {
        let list = try CUPSFixtures.printersResponse(queues)
        return StubTransport { call in
            guard call.url.path.hasPrefix("/printers/") else { return HTTPResponse(status: 200, body: list) }
            let name = String(call.url.path.dropFirst("/printers/".count))
            if failing.contains(name) {
                let failure = (try? IPPEncoder.encode(IPPMessage(code: 0x0406, requestID: 1, groups: []))) ?? Data()
                return HTTPResponse(status: 200, body: failure)
            }
            return HTTPResponse(status: 200, body: ppds[name] ?? Data())
        }
    }

    static func ippPPDReply(_ text: String) throws -> Data {
        try IPPEncoder.encode(IPPMessage(code: 0, requestID: 7, groups: [
            IPPGroup(tag: IPPGroup.operation, attributes: [IPPAttribute("attributes-charset", .charset("utf-8"))]),
        ], payload: Data(text.utf8)))
    }

    @Test func localQueuesFillPPDFieldsFromCUPSGetPPD() async throws {
        let passthrough = try Fixtures.data("cups-get-ppd-client-passthrough.response.bin")
        let brother = try Self.ippPPDReply(Self.brotherFilterPPD)
        let queues = [
            QueueSpec(name: "Client_Pass", uri: "dnssd://x", model: "m"),
            QueueSpec(name: "Old_Brother", uri: "dnssd://y", model: "m"),
            QueueSpec(name: "Everywhere", uri: "ipp://z", model: "m"),
            QueueSpec(name: "Fallback", uri: "ipp://w", model: "m"),
        ]
        let transport = try Self.ppdRouter(
            queues, ppds: ["Client_Pass": passthrough, "Old_Brother": brother], failing: ["Everywhere", "Fallback"])
        let ppd = try Fixtures.ppd()
        let store = CUPSDefaultsStore(
            launcher: FakeLauncher(), transport: transport,
            ppdFileReader: { $0 == "Fallback" ? Self.brotherFilterPPD : nil }, ppdProvider: { _ in ppd })
        let result = try await store.localQueues()
        #expect(result.map(\.ppdNickName) == ["Brother MFC-7360N CUPS", "Brother MFC-7360N CUPS", "", "Brother MFC-7360N CUPS"])
        #expect(result.map(\.runsBrotherFilter) == [false, true, false, true])
        #expect(result.map(\.usesBrotherDriver) == [false, true, false, true])
        let sent = transport.recorded.filter { $0.url.path == "/printers/Client_Pass" }
        #expect(sent.count == 1)
        let message = try IPPDecoder.decode(try #require(sent.first?.body))
        #expect(message.code == IPPRequests.cupsGetPPD)
        #expect(message.group(IPPGroup.operation)?.attribute("printer-uri")?.strings == ["ipp://localhost/printers/Client_Pass"])
    }

    @Test func cupsGetPPDRequestMatchesGolden() throws {
        let message = IPPRequests.cupsGetPPD(requestID: 7, printerURI: "ipp://localhost/printers/Brother_MFC_7360N")
        #expect(try IPPEncoder.encode(message) == Fixtures.data("cups-get-ppd.request.bin"))
    }

    @Test func recordedPassThroughPPDIsNotABrotherFilterQueue() throws {
        let reply = try IPPDecoder.decode(Fixtures.data("cups-get-ppd-client-passthrough.response.bin"))
        let text = String(decoding: reply.payload, as: UTF8.self)
        #expect(CUPSParsing.ppdNickName(text) == "Brother MFC-7360N CUPS")
        #expect(!CUPSParsing.runsBrotherFilter(text))
    }

    @Test func removeQueueArguments() async throws {
        let launcher = FakeLauncher()
        try await Self.store(launcher).removeQueue("Other_Queue")
        #expect(launcher.launches == [LaunchRecord(
            executable: "/usr/sbin/lpadmin", arguments: ["-x", "Other_Queue"], environment: Self.env)])
        #expect(launcher.launches.allSatisfy { $0.environment == Self.env })
    }

    @Test func invalidNamesAreRejectedWithoutLaunching() async throws {
        let launcher = FakeLauncher()
        let store = try Self.store(launcher)
        let bad = ["", "-x", "a b", "a;b", "a/b", "-a", "--x", "имя", "a\nb", String(repeating: "a", count: 128), ".a"]
        for name in bad {
            await #expect(throws: CUPSError.invalidName(name)) { try await store.removeQueue(name) }
            await #expect(throws: CUPSError.invalidName(name)) {
                try await store.setUserDefault(queue: name, option: "Resolution", choice: "600dpi")
            }
            await #expect(throws: CUPSError.invalidName(name)) { _ = try await store.userDefaults(queue: name) }
        }
        #expect(launcher.launches.isEmpty)
        #expect(CUPSValidation.isValidName(String(repeating: "a", count: 127)))
        for name in ["a-b", "a.b", "_x", "Brother_MFC_7360N", "HP-Laser", "9"] {
            #expect(CUPSValidation.isValidName(name))
        }
    }

    @Test func removeQueueRefusesHostUSBQueue() async throws {
        let launcher = FakeLauncher()
        await #expect(throws: CUPSError.usbQueueProtected("Brother_MFC_7360N")) {
            try await Self.store(launcher, queues: [CUPSFixtures.hostQueue]).removeQueue("Brother_MFC_7360N")
        }
        #expect(launcher.launches.isEmpty)
    }

    @Test func removeQueueStillRemovesOtherQueuesWhenHostQueueExists() async throws {
        let launcher = FakeLauncher()
        try await Self.store(launcher, queues: [CUPSFixtures.hostQueue, CUPSFixtures.otherQueue]).removeQueue("Other_Queue")
        #expect(launcher.launches.map(\.arguments) == [["-x", "Other_Queue"]])
    }

    @Test func unknownOptionAndChoiceAreRejectedWithoutLaunching() async throws {
        let launcher = FakeLauncher()
        let store = try Self.store(launcher)
        await #expect(throws: CUPSError.invalidOption("Nonexistent")) {
            try await store.setUserDefault(queue: "Q", option: "Nonexistent", choice: "x")
        }
        await #expect(throws: CUPSError.invalidChoice(option: "Resolution", choice: "9999dpi")) {
            try await store.setUserDefault(queue: "Q", option: "Resolution", choice: "9999dpi")
        }
        await #expect(throws: CUPSError.invalidChoice(option: "Resolution", choice: "600dpi -o x=y")) {
            try await store.setUserDefault(queue: "Q", option: "Resolution", choice: "600dpi -o x=y")
        }
        await #expect(throws: CUPSError.invalidOption("Resolution=600dpi")) {
            try await store.setUserDefault(queue: "Q", option: "Resolution=600dpi", choice: "600dpi")
        }
        await #expect(throws: CUPSError.invalidOption("PageSize x")) {
            try await store.setUserDefault(queue: "Q", option: "PageSize x", choice: "A4")
        }
        #expect(launcher.launches.isEmpty)
    }

    @Test func nonZeroExitSurfacesAsError() async throws {
        let launcher = FakeLauncher { _ in ProcessResult(exitCode: 1, standardError: "lpadmin: Forbidden\n") }
        await #expect(throws: CUPSError.commandFailed(tool: "lpadmin", status: 1, message: "lpadmin: Forbidden")) {
            try await Self.store(launcher).removeQueue("Q")
        }
    }

    @Test func localQueuesUseCUPSGetPrintersOverIPP() async throws {
        let transport = CUPSFixtures.transport([CUPSFixtures.hostQueue, CUPSFixtures.otherQueue])
        let launcher = FakeLauncher()
        let queues = try await Self.store(launcher, transport: transport).localQueues()
        #expect(queues == [
            LocalQueue(name: "Brother_MFC_7360N", deviceURI: "usb://Brother/MFC-7360N?serial=SERIAL0000000000", makeAndModel: "Brother MFC-7360N CUPS v1.1"),
            LocalQueue(name: "Other_Queue", deviceURI: "ipp://example-mac/printers/Other_Queue", makeAndModel: "Generic IPP Everywhere Printer"),
        ])
        #expect(queues[0].isLocalUSBQueue)
        #expect(!queues[0].usesBrotherDriver)
        #expect(!queues[1].isLocalUSBQueue)
        let call = try #require(transport.recorded.first)
        #expect(call.url.absoluteString == "http://localhost/")
        #expect(call.contentType == "application/ipp")
        #expect(call.body == (try Fixtures.data("cups-get-printers.request.bin")))
        #expect(launcher.launches.isEmpty)
    }

    @Test func cupsGetPrintersRequestMatchesGolden() throws {
        #expect(try IPPEncoder.encode(IPPRequests.cupsGetPrinters(requestID: 1)) == Fixtures.data("cups-get-printers.request.bin"))
    }

    @Test func recordedLocalAnswerMeansNoQueues() async throws {
        let recorded = try Fixtures.data("cups-get-printers.response.bin")
        let transport = StubTransport { _ in HTTPResponse(status: 200, body: recorded) }
        #expect(try await Self.store(FakeLauncher(), transport: transport).localQueues().isEmpty)
    }

    @Test func emptySuccessMeansNoQueues() async throws {
        #expect(try await Self.store(FakeLauncher(), queues: []).localQueues().isEmpty)
    }

    @Test func localQueuesPropagatesFailures() async throws {
        let denied = StubTransport { _ in HTTPResponse(status: 500, body: Data()) }
        await #expect(throws: IPPError.httpStatus(500)) { _ = try await Self.store(FakeLauncher(), transport: denied).localQueues() }
        let reply = try IPPEncoder.encode(IPPMessage(code: 0x0404, requestID: 1, groups: []))
        let failing = StubTransport { _ in HTTPResponse(status: 200, body: reply) }
        await #expect(throws: IPPError.operationFailed(0x0404)) { _ = try await Self.store(FakeLauncher(), transport: failing).localQueues() }
    }

    @Test func userDefaultsParsesListedChoices() async throws {
        let listing = """
        PageSize/Media Size: Letter *A4 A5 Legal
        Resolution/Resolution: *600dpi 1200x600dpi
        brlaserEconomode/Toner save mode: *False True
        brlaserDensityAdjust/Toner Density: 94 95 *100
        """
        let launcher = FakeLauncher { _ in ProcessResult(exitCode: 0, standardOutput: listing) }
        let defaults = try await Self.store(launcher).userDefaults(queue: "Other_Queue")
        #expect(defaults == ["PageSize": "A4", "Resolution": "600dpi", "brlaserEconomode": "False", "brlaserDensityAdjust": "100"])
        #expect(launcher.launches == [LaunchRecord(
            executable: "/usr/bin/lpoptions", arguments: ["-p", "Other_Queue", "-l"], environment: Self.env)])
    }

    @Test func listedDefaultsIgnoreLocalizedLabels() {
        let listing = "PageSize/Размер бумаги: Letter *A4\nResolution/Разрешение: *600dpi 1200x600dpi\nnoise without colon"
        #expect(CUPSParsing.parseListedDefaults(listing) == ["PageSize": "A4", "Resolution": "600dpi"])
    }

    @Test func ppdProviderFailureStopsBeforeLaunching() async {
        let launcher = FakeLauncher()
        let store = CUPSDefaultsStore(launcher: launcher, ppdProvider: { _ in throw IPPError.unreachable })
        await #expect(throws: IPPError.unreachable) {
            try await store.setUserDefault(queue: "Q", option: "Resolution", choice: "600dpi")
        }
        #expect(launcher.launches.isEmpty)
    }
}
