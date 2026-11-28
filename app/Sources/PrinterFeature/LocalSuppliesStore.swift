import Foundation
import MFCCore

public enum LocalSuppliesError: Error, Sendable, Equatable {
    case unknownModel(String)
    case modelPartMismatch(String)
    case pageOutOfRange(Int)
}

public actor LocalSuppliesStore: SuppliesStore {
    public static var defaultFileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MFCDesk", isDirectory: true)
            .appendingPathComponent("supplies.json")
    }

    private let fileURL: URL
    private let now: any NowProvider

    public init(fileURL: URL = LocalSuppliesStore.defaultFileURL, now: any NowProvider = SystemNow()) {
        self.fileURL = fileURL
        self.now = now
    }

    public func load() async throws -> SuppliesState {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return SuppliesState() }
        let data = try Data(contentsOf: fileURL)
        do {
            return try Self.decoder.decode(SuppliesState.self, from: data)
        } catch {
            quarantine()
            return SuppliesState()
        }
    }

    public func record(part: SupplyPart, modelID: String, installedAtPage: Int) async throws {
        guard let model = SupplyCatalog.model(id: modelID) else { throw LocalSuppliesError.unknownModel(modelID) }
        guard model.part == part else { throw LocalSuppliesError.modelPartMismatch(modelID) }
        guard (0...SupplyCatalog.maxPage).contains(installedAtPage) else {
            throw LocalSuppliesError.pageOutOfRange(installedAtPage)
        }
        var state = try await load()
        state.records.append(
            SupplyRecord(part: part, modelID: modelID, installedAtPage: installedAtPage, installedAt: now.now()))
        try write(state)
    }

    private func quarantine() {
        let aside = fileURL.appendingPathExtension("corrupt")
        try? FileManager.default.removeItem(at: aside)
        try? FileManager.default.moveItem(at: fileURL, to: aside)
    }

    private func write(_ state: SuppliesState) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.encoder.encode(state).write(to: fileURL, options: .atomic)
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
