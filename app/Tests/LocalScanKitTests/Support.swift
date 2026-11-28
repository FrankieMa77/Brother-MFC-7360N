import Foundation
import ImageIO
import MFCCore
@testable import LocalScanKit

enum StreamBuilder {
    static func page(width: Int, bits: Int = 8, channels: Int = 1, dpi: Int = 150, lines: Int, fill: UInt8 = 0x80, chunks: Int = 1) -> Data {
        let rowBytes = (width * bits * channels + 7) / 8
        let total = rowBytes * lines
        var out = Data("P \(width) \(bits) \(channels) \(dpi)\n".utf8)
        let size = max(1, total / chunks)
        var remaining = total
        while remaining > 0 {
            let take = min(size, remaining)
            out.append(Data("D \(take)\n".utf8))
            out.append(Data(repeating: fill, count: take))
            remaining -= take
        }
        out.append(Data("E \(lines)\n".utf8))
        return out
    }

    static func complete(pages: Int = 2) -> Data {
        var out = Data()
        for _ in 0..<pages {
            out.append(page(width: 8, lines: 4, chunks: 2))
        }
        out.append(Data("F \(pages)\n".utf8))
        return out
    }
}

final class Sandbox {
    let directory: URL
    var helper: URL { directory.appendingPathComponent("helper.sh") }

    init(stream: Data = StreamBuilder.complete(), exit: Int = 0, mode: String? = nil) throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("lsk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fixtures = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/scan-stream")
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("fake-helper.sh"), to: helper)
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("probe.json"), to: directory.appendingPathComponent("probe.json"))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)
        try stream.write(to: file("stream"))
        try String(exit).write(to: file("exit"), atomically: true, encoding: .utf8)
        if let mode { try mode.write(to: file("mode"), atomically: true, encoding: .utf8) }
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    func file(_ name: String) -> URL { directory.appendingPathComponent(name) }

    func read(_ name: String) -> String {
        (try? String(contentsOf: file(name), encoding: .utf8)) ?? ""
    }

    func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: file(name).path) }

    func waitFor(_ name: String, seconds: Double = 10) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if exists(name) { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return exists(name)
    }

    func client(silence: TimeInterval = 60, grace: TimeInterval = 5, config: URL? = nil) -> HelperScannerClient {
        HelperScannerClient(configuration: .init(helperURL: helper, saneConfigDirectory: config, silenceTimeout: silence, killGrace: grace))
    }
}

struct Collected {
    var events: [ScanEvent] = []
    var failure: Error?

    var pages: [Data] {
        events.compactMap { if case .page(_, let data) = $0 { return data } else { return nil } }
    }

    var finishedPages: Int? {
        for event in events { if case .finished(let count) = event { return count } }
        return nil
    }
}

func collect(_ stream: AsyncThrowingStream<ScanEvent, Error>) async -> Collected {
    var result = Collected()
    do {
        for try await event in stream { result.events.append(event) }
    } catch {
        result.failure = error
    }
    return result
}

let defaultRequest = ScanRequest(source: .platen, color: .gray, resolution: 150)

func decode(_ png: Data) -> (width: Int, height: Int, pixels: [UInt8], dpi: Double?)? {
    guard let source = CGImageSourceCreateWithData(png as CFData, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    let dpi = props?[kCGImagePropertyDPIWidth] as? Double
    let width = image.width
    let height = image.height
    var rgba = [UInt8](repeating: 0, count: width * height * 4)
    let context = CGContext(
        data: &rgba, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )
    context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return (width, height, rgba, dpi)
}
