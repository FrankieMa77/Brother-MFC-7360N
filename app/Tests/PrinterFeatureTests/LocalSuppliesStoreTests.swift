import Foundation
import MFCCore
import Testing

@testable import PrinterFeature

struct FixedNow: NowProvider {
    var date: Date
    func now() -> Date { date }
}

func temporaryFile() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("mfcdesk-supplies-\(UUID().uuidString)", isDirectory: true)
        .appendingPathComponent("supplies.json")
}

@Suite struct LocalSuppliesStoreTests {
    @Test func missingFileLoadsEmpty() async throws {
        let store = LocalSuppliesStore(fileURL: temporaryFile())
        #expect(try await store.load() == SuppliesState())
    }

    @Test func recordsPersistAcrossInstances() async throws {
        let url = temporaryFile()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let first = LocalSuppliesStore(fileURL: url, now: FixedNow(date: date))
        try await first.record(part: .toner, modelID: "TN-2220", installedAtPage: 500)
        try await first.record(part: .drum, modelID: "DR-2200", installedAtPage: 0)
        let second = LocalSuppliesStore(fileURL: url)
        let state = try await second.load()
        #expect(state.records.count == 2)
        #expect(state.latest(part: .toner) == SupplyRecord(part: .toner, modelID: "TN-2220", installedAtPage: 500, installedAt: date))
        #expect(state.latest(part: .drum)?.modelID == "DR-2200")
    }

    @Test func latestRecordFeedsEstimate() async throws {
        let store = LocalSuppliesStore(fileURL: temporaryFile())
        try await store.record(part: .toner, modelID: "TN-2210", installedAtPage: 100)
        try await store.record(part: .toner, modelID: "TN-2220", installedAtPage: 1000)
        let estimate = try #require(try await store.load().estimate(part: .toner, currentPages: 1600))
        #expect(estimate.modelID == "TN-2220")
        #expect(estimate.remainingPages == 2000)
    }

    @Test func corruptFileIsQuarantinedAndRecovered() async throws {
        let url = temporaryFile()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: url)
        let store = LocalSuppliesStore(fileURL: url)
        #expect(try await store.load() == SuppliesState())
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(FileManager.default.fileExists(atPath: url.appendingPathExtension("corrupt").path))
        try await store.record(part: .toner, modelID: "TN-2210", installedAtPage: 1)
        #expect(try await store.load().records.count == 1)
        try Data("again".utf8).write(to: url)
        #expect(try await store.load() == SuppliesState())
    }

    @Test func invalidRecordsAreRejected() async throws {
        let store = LocalSuppliesStore(fileURL: temporaryFile())
        await #expect(throws: LocalSuppliesError.unknownModel("X")) {
            try await store.record(part: .toner, modelID: "X", installedAtPage: 1)
        }
        await #expect(throws: LocalSuppliesError.modelPartMismatch("DR-2200")) {
            try await store.record(part: .toner, modelID: "DR-2200", installedAtPage: 1)
        }
        await #expect(throws: LocalSuppliesError.pageOutOfRange(-1)) {
            try await store.record(part: .toner, modelID: "TN-2210", installedAtPage: -1)
        }
        #expect(try await store.load().records.isEmpty)
    }

    @Test func unreadablePathPropagates() async throws {
        let directory = temporaryFile().deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = LocalSuppliesStore(fileURL: directory)
        await #expect(throws: (any Error).self) { _ = try await store.load() }
    }

    @Test func defaultPathIsInApplicationSupport() {
        let path = LocalSuppliesStore.defaultFileURL.path
        #expect(path.hasSuffix("/Application Support/MFCDesk/supplies.json"))
    }
}
