import CoreGraphics
import Foundation
import ImageIO
import MFCCore
import PDFKit
import Testing
import UniformTypeIdentifiers
@testable import DocumentKit

extension DocumentKitSuites {
@Suite struct LineartTIFFTests {
    let processor = CorePageProcessor()
    let writer = CoreDocumentWriter()

    static func bilevelPNG(width: Int = 64, height: Int = 40) -> Data {
        let rowBytes = (width + 7) / 8
        var packed = Data(count: rowBytes * height)
        for row in 0..<height {
            for column in 0..<width where (column / 8 + row / 8) % 2 == 0 {
                packed[row * rowBytes + column / 8] |= UInt8(0x80 >> (column % 8))
            }
        }
        let image = CGImage(width: width, height: height, bitsPerComponent: 1, bitsPerPixel: 1, bytesPerRow: rowBytes,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                            provider: CGDataProvider(data: packed as CFData)!, decode: nil, shouldInterpolate: false,
                            intent: .defaultIntent)!
        return Synthetic.encode(image, type: .png, dpi: 600)
    }

    func depth(_ data: Data, index: Int = 0) throws -> Int {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])
        return try #require((properties[kCGImagePropertyDepth] as? NSNumber)?.intValue)
    }

    @Test func bilevelSourcePassesThroughUntouched() throws {
        let source = Self.bilevelPNG()
        let page = try processor.process(source, color: .lineart, adjustments: .identity)
        #expect(page.data == source)
        #expect(page.color == .lineart)
        #expect(page.format == .png)
        #expect(page.dpi == 600)
        #expect(page.pixelWidth == 64 && page.pixelHeight == 40)
    }

    @Test func grayInputBecomesOneBitPNG() throws {
        let page = Synthetic.textPage(lines: ["Line art sample"], width: 800, height: 600, fontSize: 60)
        let data = Synthetic.encode(page.image, type: .png)
        for source in [data, try Fixtures.data("small-color150-raw.png"), try Fixtures.data("gray-small.png")] {
            let output = try processor.process(source, color: .lineart, adjustments: .identity)
            #expect(output.color == .lineart)
            #expect(output.format == .png)
            #expect(try depth(output.data) == 1)
            let image = try ImageCodec.decode(output.data).image
            #expect(image.width == output.pixelWidth && image.height == output.pixelHeight)
        }
    }

    @Test func lineartHonorsExplicitThresholdAndRotation() throws {
        let source = Self.bilevelPNG()
        let rotated = try processor.process(source, color: .lineart, adjustments: Adjustments(rotation: 90))
        #expect(rotated.pixelWidth == 40 && rotated.pixelHeight == 64)
        #expect(try depth(rotated.data) == 1)
        let gray = Synthetic.encode(Synthetic.deviceGray(width: 32, height: 32, value: 140), type: .png)
        let dark = try processor.process(gray, color: .lineart, adjustments: Adjustments(threshold: 0.7))
        let light = try processor.process(gray, color: .lineart, adjustments: Adjustments(threshold: 0.3))
        let darkPixels = try Pixels(dark.data)
        let lightPixels = try Pixels(light.data)
        #expect(darkPixels.bytes.allSatisfy { $0 == 0 })
        #expect(lightPixels.bytes.allSatisfy { $0 == 255 })
    }

    @Test func lineartWritesPDFPNGAndTIFF() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let page = try processor.process(Self.bilevelPNG(width: 600, height: 300), color: .lineart, adjustments: .identity)
        let pdf = try await writer.write([page, page], as: .pdf, options: DocumentOptions(), to: directory, name: "line")
        let document = try #require(PDFDocument(url: pdf[0]))
        #expect(document.pageCount == 2)
        let box = try #require(document.page(at: 0)).bounds(for: .mediaBox)
        #expect(abs(box.width - 72) < 1 && abs(box.height - 36) < 1)
        let png = try await writer.write([page], as: .png, options: DocumentOptions(), to: directory, name: "line")
        #expect(try depth(Data(contentsOf: png[0])) == 1)
        let tiff = try await writer.write([page], as: .tiff, options: DocumentOptions(), to: directory, name: "line")
        #expect(tiff[0].lastPathComponent == "line.tiff")
        let tiffSource = try #require(CGImageSourceCreateWithURL(tiff[0] as CFURL, nil))
        let tiffProperties = try #require(CGImageSourceCopyPropertiesAtIndex(tiffSource, 0, nil) as? [CFString: Any])
        let tiffTags = try #require(tiffProperties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])
        #expect((tiffTags[kCGImagePropertyTIFFCompression] as? NSNumber)?.intValue == 4)
        let jpeg = try await writer.write([page], as: .jpeg, options: DocumentOptions(), to: directory, name: "line")
        #expect(try ImageCodec.decode(Data(contentsOf: jpeg[0])).image.width == 600)
    }

    @Test func singlePageTIFFRoundTrips() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = try Fixtures.data("small-color150-raw.png")
        let page = try processor.process(source, color: .color, adjustments: .identity)
        let urls = try await writer.write([page], as: .tiff, options: DocumentOptions(), to: directory, name: "single")
        #expect(urls.map(\.lastPathComponent) == ["single.tiff"])
        let reader = try #require(CGImageSourceCreateWithURL(urls[0] as CFURL, nil))
        #expect(CGImageSourceGetType(reader) as String? == UTType.tiff.identifier)
        #expect(CGImageSourceGetCount(reader) == 1)
        let image = try #require(CGImageSourceCreateImageAtIndex(reader, 0, nil))
        #expect(image.width == page.pixelWidth && image.height == page.pixelHeight)
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(reader, 0, nil) as? [CFString: Any])
        #expect((properties[kCGImagePropertyDPIWidth] as? NSNumber)?.intValue == page.dpi)
        let expected = try Pixels(page.data)
        let actual = try Pixels(Synthetic.encode(image, type: .png))
        #expect(expected.width == actual.width && expected.height == actual.height)
        #expect(abs(expected.value(x: 3, y: 3, channel: 0) - actual.value(x: 3, y: 3, channel: 0)) <= 2)
    }

    @Test func multiPageTIFFKeepsOrderSizeAndDPI() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let color = try processor.process(try Fixtures.data("small-color150-raw.png"), color: .color, adjustments: .identity)
        let gray = try processor.process(try Fixtures.data("gray-small.png"), color: .gray, adjustments: .identity)
        let line = try processor.process(Self.bilevelPNG(), color: .lineart, adjustments: .identity)
        let pages = [color, gray, line]
        let urls = try await writer.write(pages, as: .tiff, options: DocumentOptions(), to: directory, name: "multi")
        #expect(urls.count == 1)
        let reader = try #require(CGImageSourceCreateWithURL(urls[0] as CFURL, nil))
        #expect(CGImageSourceGetCount(reader) == 3)
        for (index, page) in pages.enumerated() {
            let image = try #require(CGImageSourceCreateImageAtIndex(reader, index, nil))
            #expect(image.width == page.pixelWidth && image.height == page.pixelHeight)
            let properties = try #require(CGImageSourceCopyPropertiesAtIndex(reader, index, nil) as? [CFString: Any])
            #expect((properties[kCGImagePropertyDPIWidth] as? NSNumber)?.intValue == page.dpi)
        }
        let again = try await writer.write(pages, as: .tiff, options: DocumentOptions(), to: directory, name: "multi")
        #expect(again[0].lastPathComponent == "multi (2).tiff")
    }
}
}
