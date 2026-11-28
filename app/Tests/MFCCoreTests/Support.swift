import Foundation

enum Fixtures {
    static var ppdURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/ppd/Brother-MFC-7360N-brlaser.ppd")
    }

    static func ppdText() throws -> String {
        try String(contentsOf: ppdURL, encoding: .utf8)
    }

    static func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mfcdesk-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
