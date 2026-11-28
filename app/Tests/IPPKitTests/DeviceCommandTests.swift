import Foundation
import MFCCore
import Testing
@testable import IPPKit

@Suite struct DeviceCommandTests {
    static let uri = "ipp://localhost/printers/Brother_MFC_7360N"

    @Test func reportLevelsRequestMatchesGolden() throws {
        let message = try IPPRequests.commandJob(requestID: 3, printerURI: Self.uri, user: "user", command: .reportLevels)
        #expect(try IPPEncoder.encode(message) == Fixtures.data("command-report-levels.request.bin"))
        let decoded = try IPPDecoder.decode(Fixtures.data("command-report-levels.request.bin"))
        #expect(decoded.group(IPPGroup.operation)?.attribute("document-format")?.first == .mimeMediaType("application/vnd.cups-command"))
        #expect(String(decoding: decoded.payload, as: UTF8.self) == "#CUPS-COMMAND\nReportLevels\n")
    }

    @Test func setDefaultRequestMatchesGolden() throws {
        let message = try IPPRequests.commandJob(
            requestID: 4, printerURI: Self.uri, user: "user", command: .setDefault(variable: "DENSITY", value: "-2"))
        #expect(try IPPEncoder.encode(message) == Fixtures.data("command-set-default.request.bin"))
    }

    @Test func whitelistAcceptsOnlyKnownVariablesAndRanges() {
        let good: [(String, String)] = [("POWERSAVETIME", "0"), ("POWERSAVETIME", "210"), ("POWERSAVETIME", "5"),
                                        ("DENSITY", "-6"), ("DENSITY", "6"), ("DENSITY", "0"),
                                        ("POWERSAVE", "ON"), ("POWERSAVE", "OFF"), ("ECONOMODE", "ON"), ("ECONOMODE", "OFF")]
        for (variable, value) in good { #expect(DeviceCommand.isAllowed(variable: variable, value: value)) }
        let bad: [(String, String)] = [("POWERSAVETIME", "211"), ("POWERSAVETIME", "-1"), ("POWERSAVETIME", "05"),
                                       ("POWERSAVETIME", "+5"), ("POWERSAVETIME", " 5"), ("POWERSAVETIME", "5\n"),
                                       ("DENSITY", "7"), ("DENSITY", "-7"), ("DENSITY", "1.5"), ("DENSITY", "-0"),
                                       ("POWERSAVE", "on"), ("POWERSAVE", "ON\nFORMAT"), ("ECONOMODE", "1"),
                                       ("FORMAT", "ON"), ("", "ON"), ("density", "1"), ("DENSITY", ""),
                                       ("DENSITY", "1\n@PJL SET X=1"), ("RESOLUTION", "600")]
        for (variable, value) in bad { #expect(!DeviceCommand.isAllowed(variable: variable, value: value)) }
    }

    static func client(_ transport: StubTransport) -> IPPPrinterClient {
        IPPPrinterClient(transport: transport, user: "user", firstRequestID: 3)
    }

    static func okTransport() throws -> StubTransport {
        let reply = try IPPEncoder.encode(IPPMessage(code: 0, requestID: 1, groups: [
            IPPGroup(tag: IPPGroup.operation, attributes: []),
            IPPGroup(tag: IPPGroup.job, attributes: [IPPAttribute("job-id", .integer(1400))]),
        ]))
        return StubTransport { _ in HTTPResponse(status: 200, body: reply) }
    }

    @Test func clientSendsCommandJobs() async throws {
        let transport = try Self.okTransport()
        let client = Self.client(transport)
        try await client.requestStatusRefresh(user: "user")
        try await client.setDeviceDefault(variable: "DENSITY", value: "-2", user: "user")
        #expect(transport.recorded.map(\.body) == [try Fixtures.data("command-report-levels.request.bin"),
                                                    try Fixtures.data("command-set-default.request.bin")])
    }

    @Test func clientRejectsBadDefaultsBeforeSending() async throws {
        let transport = try Self.okTransport()
        await #expect(throws: IPPError.self) {
            try await Self.client(transport).setDeviceDefault(variable: "FORMAT", value: "ON", user: "user")
        }
        await #expect(throws: IPPError.self) {
            try await Self.client(transport).setDeviceDefault(variable: "DENSITY", value: "9", user: "user")
        }
        #expect(transport.recorded.isEmpty)
    }

    @Test func rejectedCommandJobThrows() async throws {
        let reply = try IPPEncoder.encode(IPPMessage(code: 0x0400, requestID: 1, groups: []))
        let transport = StubTransport { _ in HTTPResponse(status: 200, body: reply) }
        await #expect(throws: IPPError.operationFailed(0x0400)) {
            try await Self.client(transport).requestStatusRefresh(user: "user")
        }
    }

    static func printerMessage(adding extra: [IPPAttribute]) throws -> IPPMessage {
        var message = try IPPDecoder.decode(Fixtures.data("get-printer-attributes.response.bin"))
        let index = try #require(message.groups.firstIndex { $0.tag == IPPGroup.printer })
        let names = Set(extra.map(\.name))
        message.groups[index].attributes.removeAll { names.contains($0.name) }
        message.groups[index].attributes.append(contentsOf: extra)
        return message
    }

    @Test func attributesWithoutMarkerMessageHaveNoDeviceStatus() throws {
        let attributes = try IPPMapping.printerAttributes(from: IPPDecoder.decode(Fixtures.data("get-printer-attributes.response.bin")))
        #expect(attributes.deviceStatus == nil)
        #expect(!attributes.acceptsCommands)
    }

    @Test func markerMessageDecodesToDeviceStatus() throws {
        let text = "v1;code=40000;online=1;pages=10108;eco=OFF;density=0;sleep=3;psave=ON;at=1796000000;display=Sleep%20Mode"
        var message = try Self.printerMessage(adding: [
            IPPAttribute("marker-message", .text(text)),
            IPPAttribute("document-format-supported", [.mimeMediaType("application/pdf"), .mimeMediaType("application/vnd.cups-command")]),
        ])
        var attributes = try IPPMapping.printerAttributes(from: message)
        let status = try #require(attributes.deviceStatus)
        #expect(status.code == 40000)
        #expect(status.online == true)
        #expect(status.pageCount == 10108)
        #expect(status.display == "Sleep Mode")
        #expect(status.variables["POWERSAVETIME"] == "3")
        #expect(status.checkedAt == Date(timeIntervalSince1970: 1_796_000_000))
        #expect(status.toner == .ok)
        #expect(attributes.acceptsCommands)

        let index = try #require(message.groups.firstIndex { $0.tag == IPPGroup.printer })
        message.groups[index].attributes.removeAll { $0.name == "marker-levels" }
        message.groups[index].attributes.append(IPPAttribute("marker-levels", .integer(10)))
        attributes = try IPPMapping.printerAttributes(from: message)
        #expect(attributes.deviceStatus?.toner == .low)
    }

    @Test func foreignMarkerMessageIsIgnored() throws {
        let message = try Self.printerMessage(adding: [
            IPPAttribute("marker-message", .text("toner almost empty")),
            IPPAttribute("document-format-supported", .mimeMediaType("application/pdf")),
        ])
        let attributes = try IPPMapping.printerAttributes(from: message)
        #expect(attributes.deviceStatus == nil)
        #expect(!attributes.acceptsCommands)
    }

    @Test func localQueuesFillPPDDefaults() async throws {
        let ppdText = String(decoding: try Fixtures.data("Brother_MFC_7360N.ppd"), as: UTF8.self)
        let reply = try CUPSDefaultsStoreTests.ippPPDReply(ppdText)
        let queues = [QueueSpec(name: "Brother_MFC_7360N", uri: "usb://Brother/MFC-7360N", model: "m")]
        let transport = try CUPSDefaultsStoreTests.ppdRouter(queues, ppds: ["Brother_MFC_7360N": reply])
        let ppd = try Fixtures.ppd()
        let store = CUPSDefaultsStore(
            launcher: FakeLauncher(), transport: transport, ppdFileReader: { _ in nil }, ppdProvider: { _ in ppd })
        let result = try await store.localQueues()
        #expect(result.first?.ppdDefaults == [
            "PageSize": "A4", "Resolution": "600dpi", "InputSlot": "Auto", "MediaType": "PLAIN",
            "brlaserEconomode": "False", "brlaserDensityAdjust": "100",
        ])
        #expect(result.first?.ppdDefaults.count == 6)
    }
}
