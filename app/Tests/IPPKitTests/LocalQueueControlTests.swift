import Foundation
import MFCCore
import Testing
@testable import IPPKit

@Suite struct LocalQueueControlTests {
    static let env = ["LC_ALL": "C"]
    static let queue = "Brother_MFC_7360N"

    static func router(jobIDs: [Int] = [], status: Int = 200) throws -> StubTransport {
        let ppdText = String(decoding: try Fixtures.data("Brother_MFC_7360N.ppd"), as: UTF8.self)
        let ppdReply = try CUPSDefaultsStoreTests.ippPPDReply(ppdText)
        let jobs = try IPPEncoder.encode(IPPMessage(code: 0, requestID: 1, groups: [
            IPPGroup(tag: IPPGroup.operation, attributes: [])
        ] + jobIDs.map { id in
            IPPGroup(tag: IPPGroup.job, attributes: [
                IPPAttribute("job-id", .integer(Int32(id))), IPPAttribute("job-state", .enumeration(5)),
            ])
        }))
        return StubTransport { call in
            let code = call.body.map { UInt16($0[2]) << 8 | UInt16($0[3]) } ?? 0
            return HTTPResponse(status: status, body: code == IPPRequests.cupsGetPPD ? ppdReply : jobs)
        }
    }

    static func control(_ launcher: FakeLauncher, transport: StubTransport? = nil, queue: String = queue) throws -> LocalQueueControl {
        LocalQueueControl(
            queue: queue, launcher: launcher, transport: try transport ?? router(), user: "user")
    }

    @Test func argumentArrays() async throws {
        let launcher = FakeLauncher()
        let control = try Self.control(launcher, transport: Self.router(jobIDs: [1389, 1390]))
        try await control.setDescription(info: "Brother laser", location: nil)
        try await control.setDescription(info: nil, location: "Kitchen")
        try await control.setDescription(info: "Принтер", location: "Кухня")
        try await control.pauseQueue()
        try await control.resumeQueue()
        try await control.cancelJob(id: 1389)
        let expected: [(String, [String])] = [
            ("/usr/sbin/lpadmin", ["-p", Self.queue, "-D", "Brother laser"]),
            ("/usr/sbin/lpadmin", ["-p", Self.queue, "-L", "Kitchen"]),
            ("/usr/sbin/lpadmin", ["-p", Self.queue, "-D", "Принтер", "-L", "Кухня"]),
            ("/usr/sbin/cupsdisable", [Self.queue]),
            ("/usr/sbin/cupsenable", [Self.queue]),
            ("/usr/bin/cancel", ["\(Self.queue)-1389"]),
        ]
        #expect(launcher.launches.map(\.executable) == expected.map(\.0))
        #expect(launcher.launches.map(\.arguments) == expected.map(\.1))
        #expect(launcher.launches.allSatisfy { $0.environment == Self.env })
    }

    @Test func invalidQueueNameIsRefusedEverywhere() async throws {
        let launcher = FakeLauncher()
        for name in ["-x", "", "a b", "a;b", "../x"] {
            let control = try Self.control(launcher, queue: name)
            await #expect(throws: LocalQueueControlError.invalidQueueName(name)) { try await control.pauseQueue() }
            await #expect(throws: LocalQueueControlError.invalidQueueName(name)) { try await control.resumeQueue() }
            await #expect(throws: LocalQueueControlError.invalidQueueName(name)) { try await control.cancelJob(id: 1) }
            await #expect(throws: LocalQueueControlError.invalidQueueName(name)) {
                try await control.setDescription(info: "x", location: nil)
            }
        }
        #expect(launcher.launches.isEmpty)
    }

    @Test func descriptionValidation() async throws {
        let launcher = FakeLauncher()
        let control = try Self.control(launcher)
        let bad: [String] = ["", String(repeating: "a", count: 128), "line\nbreak", "tab\tx", "nul\u{0}x", "bell\u{7}",
                             "zero\u{200B}width", "sep\u{2028}x", String(repeating: "я", count: 64)]
        for text in bad {
            await #expect(throws: LocalQueueControlError.invalidDescription) {
                try await control.setDescription(info: text, location: nil)
            }
            await #expect(throws: LocalQueueControlError.invalidDescription) {
                try await control.setDescription(info: nil, location: text)
            }
        }
        await #expect(throws: LocalQueueControlError.invalidDescription) {
            try await control.setDescription(info: nil, location: nil)
        }
        await #expect(throws: LocalQueueControlError.invalidDescription) {
            try await control.setDescription(info: "ok", location: "bad\n")
        }
        #expect(launcher.launches.isEmpty)
        try await control.setDescription(info: String(repeating: "a", count: 127), location: String(repeating: "я", count: 63))
        #expect(launcher.launches.count == 1)
    }

    @Test func cancelNeedsTheJobOnTheQueue() async throws {
        let launcher = FakeLauncher()
        let transport = try Self.router(jobIDs: [10, 11])
        let control = try Self.control(launcher, transport: transport)
        await #expect(throws: LocalQueueControlError.jobNotOnQueue(12)) { try await control.cancelJob(id: 12) }
        for id in [0, -1, Int(Int32.max) + 1] {
            await #expect(throws: LocalQueueControlError.invalidJobID(id)) { try await control.cancelJob(id: id) }
        }
        #expect(launcher.launches.isEmpty)
        try await control.cancelJob(id: 11)
        #expect(launcher.launches.map(\.arguments) == [["\(Self.queue)-11"]])
        let sent = try IPPDecoder.decode(try #require(transport.recorded.first?.body))
        #expect(sent.code == IPPOperation.getJobs)
        #expect(sent.group(IPPGroup.operation)?.attribute("printer-uri")?.strings == ["ipp://localhost/printers/\(Self.queue)"])
        #expect(transport.recorded.first?.url.path == "/printers/\(Self.queue)")
    }

    @Test func cancelFailsWhenJobListingFails() async throws {
        let launcher = FakeLauncher()
        let down = StubTransport { _ in HTTPResponse(status: 500, body: Data()) }
        await #expect(throws: IPPError.httpStatus(500)) { try await Self.control(launcher, transport: down).cancelJob(id: 5) }
        #expect(launcher.launches.isEmpty)
    }

    @Test func failingToolSurfacesError() async throws {
        let launcher = FakeLauncher { _ in ProcessResult(exitCode: 1, standardError: "denied\n") }
        await #expect(throws: LocalQueueControlError.commandFailed(tool: "cupsdisable", status: 1, message: "denied")) {
            try await Self.control(launcher).pauseQueue()
        }
    }

}
