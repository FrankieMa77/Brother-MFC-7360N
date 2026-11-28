import Foundation
import MFCCore
import Testing
@testable import IPPKit

@Suite struct IPPPrinterClientTests {
    static func client(_ transport: StubTransport, first: Int32 = 1) -> IPPPrinterClient {
        IPPPrinterClient(transport: transport, user: "user", firstRequestID: first)
    }

    static func replying(_ name: String) -> StubTransport {
        StubTransport { _ in
            HTTPResponse(status: 200, body: (try? Fixtures.data(name)) ?? Data())
        }
    }

    @Test func attributesSendsGoldenRequestAndMapsReply() async throws {
        let transport = Self.replying("get-printer-attributes.response.bin")
        let attributes = try await Self.client(transport).attributes()
        let call = try #require(transport.recorded.first)
        #expect(call.url.absoluteString == "http://localhost/printers/Brother_MFC_7360N")
        #expect(call.contentType == "application/ipp")
        #expect(call.body == (try Fixtures.data("get-printer-attributes.request.bin")))
        #expect(attributes.state == .idle)
        #expect(attributes.resolutions == ["600dpi", "1200x600dpi"])
    }

    @Test func jobsSendsGoldenRequestAndMapsReply() async throws {
        let transport = Self.replying("get-jobs-completed.response.bin")
        let jobs = try await Self.client(transport, first: 2).jobs(which: .completed)
        #expect(transport.recorded.first?.body == (try Fixtures.data("get-jobs-completed.request.bin")))
        #expect(jobs.prefix(3).map(\.id) == [1389, 1388, 1386])
    }

    @Test func requestIDsIncrease() async throws {
        let transport = Self.replying("get-jobs-active.response.bin")
        let client = Self.client(transport, first: 10)
        _ = try await client.jobs(which: .active)
        _ = try await client.jobs(which: .all)
        let ids = try transport.recorded.map { try #require($0.body).subdata(in: 4..<8) }
        #expect(ids == [Data([0, 0, 0, 10]), Data([0, 0, 0, 11])])
    }

    @Test func cancelEncodesJobIDAndUser() async throws {
        let ok = IPPMessage(code: 0, requestID: 1, groups: [IPPGroup(tag: IPPGroup.operation, attributes: [])])
        let reply = try IPPEncoder.encode(ok)
        let transport = StubTransport { _ in HTTPResponse(status: 200, body: reply) }
        try await Self.client(transport).cancel(jobID: 1389, user: "user")
        let sent = try IPPDecoder.decode(try #require(transport.recorded.first?.body))
        #expect(sent.code == IPPOperation.cancelJob)
        let group = try #require(sent.group(IPPGroup.operation))
        #expect(group.attribute("job-id")?.ints == [1389])
        #expect(group.attribute("requesting-user-name")?.strings == ["user"])
        #expect(group.attribute("printer-uri")?.strings == [IPPCodecTests.uri])
    }

    @Test func cancelRejectsBadJobID() async {
        let transport = StubTransport { _ in HTTPResponse(status: 200, body: Data()) }
        await #expect(throws: IPPError.self) { try await Self.client(transport).cancel(jobID: 0, user: "user") }
        #expect(transport.recorded.isEmpty)
    }

    @Test func printPDFSendsDocumentAndReturnsJobID() async throws {
        let reply = try IPPEncoder.encode(IPPMessage(code: 0, requestID: 1, groups: [
            IPPGroup(tag: IPPGroup.operation, attributes: []),
            IPPGroup(tag: IPPGroup.job, attributes: [IPPAttribute("job-id", .integer(1390))]),
        ]))
        let transport = StubTransport { _ in HTTPResponse(status: 200, body: reply) }
        let pdf = Data("%PDF-1.4 test".utf8)
        let id = try await Self.client(transport).printPDF(
            pdf, jobName: "Test", user: "user", options: ["Resolution": "600dpi", "copies": "2", "sides": "one-sided"])
        #expect(id == 1390)
        let sent = try IPPDecoder.decode(try #require(transport.recorded.first?.body))
        #expect(sent.code == IPPOperation.printJob)
        #expect(sent.payload == pdf)
        let operation = try #require(sent.group(IPPGroup.operation))
        #expect(operation.attribute("document-format")?.first == .mimeMediaType("application/pdf"))
        #expect(operation.attribute("job-name")?.strings == ["Test"])
        let job = try #require(sent.group(IPPGroup.job))
        #expect(job.attribute("Resolution")?.first == .name("600dpi"))
        #expect(job.attribute("copies")?.first == .integer(2))
        #expect(job.attribute("sides")?.first == .keyword("one-sided"))
    }

    @Test func operationFailureThrows() async throws {
        let reply = try IPPEncoder.encode(IPPMessage(code: 0x0406, requestID: 1, groups: []))
        let transport = StubTransport { _ in HTTPResponse(status: 200, body: reply) }
        await #expect(throws: IPPError.operationFailed(0x0406)) { try await Self.client(transport).attributes() }
    }

    @Test func httpErrorAndGarbageThrow() async {
        let denied = StubTransport { _ in HTTPResponse(status: 403, body: Data()) }
        await #expect(throws: IPPError.httpStatus(403)) { try await Self.client(denied).attributes() }
        let garbage = StubTransport { _ in HTTPResponse(status: 200, body: Data([1, 2, 3])) }
        await #expect(throws: IPPError.self) { try await Self.client(garbage).attributes() }
    }

    @Test func ppdDownloadUsesGetAndParses() async throws {
        let ppdData = try Fixtures.data("Brother_MFC_7360N.ppd")
        let transport = StubTransport { _ in HTTPResponse(status: 200, body: ppdData) }
        let ppd = try await Self.client(transport).ppd()
        let call = try #require(transport.recorded.first)
        #expect(call.url.absoluteString == "http://localhost/printers/Brother_MFC_7360N.ppd")
        #expect(call.body == nil)
        #expect(ppd.validates(option: "Resolution", choice: "600dpi"))
        #expect(ppd.option("brlaserDensityAdjust") != nil)
    }

    @Test func ppdFailuresThrow() async {
        let missing = StubTransport { _ in HTTPResponse(status: 404, body: Data()) }
        await #expect(throws: IPPError.httpStatus(404)) { try await Self.client(missing).ppd() }
        let html = StubTransport { _ in HTTPResponse(status: 200, body: Data("<html>".utf8)) }
        await #expect(throws: PPDError.notAPPD) { try await Self.client(html).ppd() }
    }
}
