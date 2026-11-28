import Foundation
import MFCCore
@testable import IPPKit

enum Fixtures {
    static var directory: URL {
        var url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while url.path != "/" {
            let candidate = url.appendingPathComponent("Fixtures/ipp")
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            url.deleteLastPathComponent()
        }
        return url
    }

    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: directory.appendingPathComponent(name))
    }

    static func ppd() throws -> PPDDocument {
        try PPDDocument.parse(String(contentsOf: directory.appendingPathComponent("Brother_MFC_7360N.ppd"), encoding: .utf8))
    }
}

struct LaunchRecord: Equatable, Sendable {
    var executable: String
    var arguments: [String]
    var environment: [String: String]
}

final class FakeLauncher: ProcessLauncher, Sendable {
    private let records = LockedValue<[LaunchRecord]>([])
    private let responder: @Sendable (LaunchRecord) -> ProcessResult

    init(_ responder: @escaping @Sendable (LaunchRecord) -> ProcessResult = { _ in ProcessResult(exitCode: 0) }) {
        self.responder = responder
    }

    var launches: [LaunchRecord] { records.withLock { $0 } }

    func run(executable: String, arguments: [String], environment: [String: String]) async throws -> ProcessResult {
        let record = LaunchRecord(executable: executable, arguments: arguments, environment: environment)
        records.withLock { $0.append(record) }
        return responder(record)
    }
}

final class StubTransport: HTTPTransport, Sendable {
    struct Call: Sendable, Equatable {
        var url: URL
        var body: Data?
        var contentType: String?
    }

    private let calls = LockedValue<[Call]>([])
    private let responder: @Sendable (Call) -> HTTPResponse

    init(_ responder: @escaping @Sendable (Call) -> HTTPResponse) {
        self.responder = responder
    }

    var recorded: [Call] { calls.withLock { $0 } }

    func post(_ url: URL, body: Data, contentType: String) async throws -> HTTPResponse {
        let call = Call(url: url, body: body, contentType: contentType)
        calls.withLock { $0.append(call) }
        return responder(call)
    }

    func get(_ url: URL) async throws -> HTTPResponse {
        let call = Call(url: url, body: nil, contentType: nil)
        calls.withLock { $0.append(call) }
        return responder(call)
    }
}

struct QueueSpec: Sendable {
    var name: String
    var uri: String
    var model: String
}

enum CUPSFixtures {
    static let hostQueue = QueueSpec(name: "Brother_MFC_7360N", uri: "usb://Brother/MFC-7360N?serial=SERIAL0000000000", model: "Brother MFC-7360N CUPS v1.1")
    static let otherQueue = QueueSpec(
        name: "Other_Queue", uri: "ipp://example-mac/printers/Other_Queue", model: "Generic IPP Everywhere Printer")

    static func printersResponse(_ queues: [QueueSpec]) throws -> Data {
        var groups = [IPPGroup(tag: IPPGroup.operation, attributes: [
            IPPAttribute("attributes-charset", .charset("utf-8")),
            IPPAttribute("attributes-natural-language", .naturalLanguage("en")),
        ])]
        for queue in queues {
            groups.append(IPPGroup(tag: IPPGroup.printer, attributes: [
                IPPAttribute("printer-name", .name(queue.name)),
                IPPAttribute("device-uri", .uri(queue.uri)),
                IPPAttribute("printer-make-and-model", .text(queue.model)),
            ]))
        }
        return try IPPEncoder.encode(IPPMessage(code: 0, requestID: 1, groups: groups))
    }

    static func transport(_ queues: [QueueSpec]) -> StubTransport {
        let body = (try? printersResponse(queues)) ?? Data()
        return StubTransport { _ in HTTPResponse(status: 200, body: body) }
    }
}
