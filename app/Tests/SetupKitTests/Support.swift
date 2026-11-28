import Foundation
import MFCCore
@testable import SetupKit

enum Fixture {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures")

    static func text(_ relative: String) -> String {
        (try? String(contentsOf: directory.appendingPathComponent(relative), encoding: .utf8)) ?? ""
    }

    static func data(_ relative: String) -> Data {
        (try? Data(contentsOf: directory.appendingPathComponent(relative))) ?? Data()
    }
}

actor FakeRunner: PrivilegedRunner {
    private(set) var sources: [String] = []
    var failure: PrivilegedFailure?

    init(failure: PrivilegedFailure? = nil) {
        self.failure = failure
    }

    func run(source: String) async throws -> String {
        sources.append(source)
        if let failure { throw failure }
        return "installed"
    }
}

struct FakeSource: QueueSource {
    var queues: [RawQueue] = []
    var fails = false

    func rawQueues() async throws -> [RawQueue] {
        if fails { throw PrivilegedFailure(number: 1, message: "x") }
        return queues
    }
}

struct FakeReceipts: ReceiptStore {
    var receipt: SetupReceipt?
    func load() async -> SetupReceipt? { receipt }
}
