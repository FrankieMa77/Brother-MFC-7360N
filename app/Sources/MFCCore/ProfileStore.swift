import Foundation

public actor ProfileStore {
    public static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MFCDesk", isDirectory: true)
    }

    private let fileURL: URL

    public init(directory: URL = ProfileStore.defaultDirectory) {
        self.fileURL = directory.appendingPathComponent("profiles.json")
    }

    public func profiles() throws -> [ScanProfile] {
        let stored = try loadStored()
        var result = ScanProfile.builtIn.map { builtIn in stored.first { $0.id == builtIn.id } ?? builtIn }
        result.append(contentsOf: stored.filter { profile in !ScanProfile.builtIn.contains { $0.id == profile.id } })
        return result
    }

    public func profile(id: String) throws -> ScanProfile? {
        try profiles().first { $0.id == id }
    }

    public func save(_ profile: ScanProfile) throws {
        var stored = try loadStored()
        if let index = stored.firstIndex(where: { $0.id == profile.id }) {
            stored[index] = profile
        } else {
            stored.append(profile)
        }
        try write(stored)
    }

    public func delete(id: String) throws {
        var stored = try loadStored()
        stored.removeAll { $0.id == id }
        try write(stored)
    }

    private func loadStored() throws -> [ScanProfile] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode([ScanProfile].self, from: data)
    }

    private func write(_ profiles: [ScanProfile]) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(profiles).write(to: fileURL, options: .atomic)
    }
}
