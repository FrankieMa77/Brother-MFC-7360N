import CoreGraphics
import Darwin
import Foundation
import ImageIO
import MFCCore
import UniformTypeIdentifiers

public struct CoreDocumentWriter: DocumentWriter {
    public let recognizerFactory: @Sendable ([String]) -> TextRecognizer

    public init(recognizerFactory: @escaping @Sendable ([String]) -> TextRecognizer = { TextRecognizer(languages: $0) }) {
        self.recognizerFactory = recognizerFactory
    }

    public func write(_ pages: [ProcessedPage], as format: OutputFormat, options: DocumentOptions, to directory: URL,
                      name: String) async throws -> [URL] {
        guard !pages.isEmpty else { throw DocumentError.noPages }
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw DocumentError.writeFailed("directory: \(error.localizedDescription)")
        }
        let base = Self.sanitize(name)
        var temporaries: [URL] = []
        defer { for url in temporaries { try? fileManager.removeItem(at: url) } }

        switch format {
        case .pdf:
            let temporary = Self.temporaryURL(in: directory)
            temporaries.append(temporary)
            try writePDF(pages, options: options, to: temporary)
            return try Self.commit(temporaries: &temporaries, directory: directory) { attempt in
                [Self.fileName(base: base, suffix: attempt, extension: "pdf")]
            }
        case .tiff:
            let temporary = Self.temporaryURL(in: directory)
            temporaries.append(temporary)
            try Self.writeTIFF(pages, to: temporary)
            return try Self.commit(temporaries: &temporaries, directory: directory) { attempt in
                [Self.fileName(base: base, suffix: attempt, extension: "tiff")]
            }
        case .jpeg, .png:
            let transfer: TransferFormat = format == .jpeg ? .jpeg : .png
            for page in pages {
                let temporary = Self.temporaryURL(in: directory)
                temporaries.append(temporary)
                let data = try Self.imageData(for: page, as: transfer, quality: options.jpegQuality)
                do {
                    try data.write(to: temporary)
                } catch {
                    throw DocumentError.writeFailed(error.localizedDescription)
                }
            }
            let count = pages.count
            let width = max(2, String(count).count)
            let ext = format == .jpeg ? "jpg" : "png"
            return try Self.commit(temporaries: &temporaries, directory: directory) { attempt in
                (1...count).map { index in
                    let stem = count == 1 ? base : "\(base)-\(String(format: "%0\(width)d", index))"
                    return Self.fileName(base: stem, suffix: attempt, extension: ext)
                }
            }
        }
    }

    private func writePDF(_ pages: [ProcessedPage], options: DocumentOptions, to url: URL) throws {
        guard let context = CGContext(url as CFURL, mediaBox: nil, nil) else {
            throw DocumentError.writeFailed("cannot create PDF context")
        }
        let recognizer = options.searchable ? recognizerFactory(options.languages) : nil
        for page in pages {
            let dpi = page.dpi > 0 ? Double(page.dpi) : 300
            var mediaBox = CGRect(x: 0, y: 0, width: Double(page.pixelWidth) * 72 / dpi,
                                  height: Double(page.pixelHeight) * 72 / dpi)
            let image = try Self.cgImage(for: page)
            context.beginPage(mediaBox: &mediaBox)
            if let recognizer {
                let lines = try recognizer.recognize(image)
                TextRecognizer.drawInvisibleText(lines, in: context, size: mediaBox.size)
            }
            context.interpolationQuality = .none
            context.draw(image, in: mediaBox)
            context.endPage()
        }
        context.closePDF()
    }

    private static func writeTIFF(_ pages: [ProcessedPage], to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.tiff.identifier as CFString, pages.count, nil) else {
            throw DocumentError.writeFailed("cannot create TIFF destination")
        }
        for page in pages {
            let dpi = page.dpi > 0 ? page.dpi : 300
            let properties: [CFString: Any] = [
                kCGImagePropertyDPIWidth: dpi,
                kCGImagePropertyDPIHeight: dpi,
                kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 5],
            ]
            CGImageDestinationAddImage(destination, try cgImage(for: page), properties as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination) else { throw DocumentError.writeFailed("cannot finalize TIFF") }
    }

    private static func cgImage(for page: ProcessedPage) throws -> CGImage {
        if page.color == .lineart { return try ImageCodec.bilevel(ImageCodec.decode(page.data).image) }
        if page.format == .jpeg, let provider = CGDataProvider(data: page.data as CFData),
           let image = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: false,
                               intent: .defaultIntent) {
            return image
        }
        return try ImageCodec.decode(page.data).image
    }

    private static func imageData(for page: ProcessedPage, as format: TransferFormat, quality: Double) throws -> Data {
        if page.format == format { return page.data }
        let image = try ImageCodec.decode(page.data).image
        return try ImageCodec.encode(image, format: format, dpi: page.dpi > 0 ? page.dpi : 300, quality: quality)
    }

    private static func sanitize(_ name: String) -> String {
        let cleaned = name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmed = cleaned.drop { $0 == "." }
        return trimmed.isEmpty ? "Scan" : String(trimmed)
    }

    private static func fileName(base: String, suffix attempt: Int, extension ext: String) -> String {
        attempt == 1 ? "\(base).\(ext)" : "\(base) (\(attempt)).\(ext)"
    }

    private static func temporaryURL(in directory: URL) -> URL {
        directory.appendingPathComponent(".mfcdesk-\(UUID().uuidString).tmp")
    }

    private static func commit(temporaries: inout [URL], directory: URL,
                               names: (Int) -> [String]) throws -> [URL] {
        for attempt in 1...10_000 {
            let targets = names(attempt).map { directory.appendingPathComponent($0) }
            var moved: [URL] = []
            var collided = false
            for (source, target) in zip(temporaries, targets) {
                if renamex_np(source.path, target.path, UInt32(RENAME_EXCL)) == 0 {
                    moved.append(target)
                } else if errno == EEXIST {
                    collided = true
                    break
                } else {
                    let reason = String(cString: strerror(errno))
                    for url in moved { unlink(url.path) }
                    throw DocumentError.writeFailed(reason)
                }
            }
            if !collided {
                temporaries.removeAll()
                return targets
            }
            let sources = temporaries
            for (index, url) in moved.enumerated() {
                renamex_np(url.path, sources[index].path, UInt32(RENAME_EXCL))
            }
        }
        throw DocumentError.writeFailed("no free file name")
    }
}
