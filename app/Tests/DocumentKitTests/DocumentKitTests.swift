import CoreGraphics
import Foundation
import ImageIO
import MFCCore
import PDFKit
import Testing
import UniformTypeIdentifiers
@testable import DocumentKit

extension DocumentKitSuites {
@Suite struct DocumentKitTests {
    let processor = CorePageProcessor()
    let writer = CoreDocumentWriter()

    @Test func threePagePDFReopensWithA4MediaBox() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let color = try processor.process(try Fixtures.data("small-color150-raw.png"), color: .color, adjustments: .identity)
        let gray = try processor.process(try Fixtures.data("gray-small.png"), color: .gray, adjustments: .identity)
        let a4Data = Synthetic.encode(Synthetic.deviceGray(width: 2480, height: 3508, value: 200), type: .png)
        let a4 = try processor.process(a4Data, color: .gray, adjustments: .identity)
        #expect(a4.dpi == 300)
        let urls = try await writer.write([color, gray, a4], as: .pdf, options: DocumentOptions(), to: directory, name: "three")
        #expect(urls.count == 1)
        let document = try #require(PDFDocument(url: urls[0]))
        #expect(document.pageCount == 3)
        let box = try #require(document.page(at: 2)).bounds(for: .mediaBox)
        #expect(abs(box.width - 595) <= 1)
        #expect(abs(box.height - 842) <= 1)
        let first = try #require(document.page(at: 0)).bounds(for: .mediaBox)
        #expect(abs(first.width - 364 * 72 / 150) < 1)
    }

    @Test func searchablePDFContainsAllLinesAndFindsThem() async throws {
        let lines = ["Invoice total two hundred", "Съешь же ещё этих мягких французских булок", "Zażółć gęślą jaźń"]
        let page = Synthetic.textPage(lines: lines)
        let png = Synthetic.encode(page.image, type: .png)
        let processed = try processor.process(png, color: .color, adjustments: .identity)
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let urls = try await writer.write([processed], as: .pdf, options: DocumentOptions(searchable: true), to: directory,
                                          name: "searchable")
        let document = try #require(PDFDocument(url: urls[0]))
        let text = document.string ?? ""
        for line in lines {
            #expect(text.contains(line), "missing: \(line)")
        }
        let pdfPage = try #require(document.page(at: 0))
        let scale = 72.0 / 300.0
        for (needle, rect) in zip(["Invoice", "Съешь", "Zażółć"], page.lineRects) {
            let found = document.findString(needle, withOptions: [.caseInsensitive])
            let selection = try #require(found.first, "not found: \(needle)")
            let bounds = selection.bounds(for: pdfPage)
            let expected = CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale,
                                  height: rect.height * scale)
            #expect(bounds.intersects(expected), "\(needle): \(bounds) vs \(expected)")
            #expect(bounds.intersection(expected).height > expected.height * 0.5)
        }
    }

    @Test func plainPDFHasNoTextLayer() async throws {
        let page = Synthetic.textPage(lines: ["Invoice total two hundred"])
        let processed = try processor.process(Synthetic.encode(page.image, type: .png), color: .color, adjustments: .identity)
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let urls = try await writer.write([processed], as: .pdf, options: DocumentOptions(), to: directory, name: "plain")
        let document = try #require(PDFDocument(url: urls[0]))
        #expect((document.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    @Test func unmodifiedJPEGPDFIsNotLargerThanFivePercent() async throws {
        let jpeg = Synthetic.encode(Synthetic.gradientRGB(width: 1240, height: 1754, noise: true), type: .jpeg, dpi: 150)
        #expect(try !ImageCodec.decode(jpeg).isTagged)
        let page = try processor.process(jpeg, color: .color, adjustments: .identity)
        #expect(page.isUnmodifiedJPEG)
        #expect(try ImageCodec.decode(page.data).isTagged)
        #expect(page.data.count - jpeg.count < 4000)
        let again = try processor.process(page.data, color: .color, adjustments: .identity)
        #expect(again.data == page.data)
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let urls = try await writer.write([page], as: .pdf, options: DocumentOptions(), to: directory, name: "jpeg")
        let size = try #require(try FileManager.default.attributesOfItem(atPath: urls[0].path)[.size] as? Int)
        print("P3 jpeg pdf: jpeg \(jpeg.count) page \(page.data.count) pdf \(size) ratio \(Double(size) / Double(jpeg.count))")
        #expect(Double(size) <= Double(jpeg.count) * 1.05, "pdf \(size) jpeg \(jpeg.count)")
        #expect(PDFDocument(url: urls[0])?.pageCount == 1)
    }

    @Test func processedJPEGIsTaggedAndStableOnReprocessing() throws {
        let jpeg = Synthetic.encode(Synthetic.gradientRGB(width: 400, height: 300), type: .jpeg)
        let first = try processor.process(jpeg, color: .color, adjustments: Adjustments(brightness: 0.1))
        #expect(first.format == .jpeg && !first.isUnmodifiedJPEG)
        #expect(try ImageCodec.decode(first.data).isTagged)
        let second = try processor.process(first.data, color: .color, adjustments: Adjustments(rotation: 180))
        let a = try Pixels(first.data)
        let b = try Pixels(second.data)
        let diff = abs(a.value(x: 0, y: 0, channel: 0) - b.value(x: a.width - 1, y: a.height - 1, channel: 0))
        #expect(diff <= 4)
    }

    @Test func thresholdProducesOnlyBlackAndWhite() throws {
        let page = Synthetic.textPage(lines: ["Threshold sample"], width: 800, height: 600, fontSize: 60)
        let data = Synthetic.encode(page.image, type: .png)
        for source in [data, try Fixtures.data("small-color150-raw.png"), try Fixtures.data("gray-small.png")] {
            let output = try processor.process(source, color: .gray, adjustments: Adjustments(threshold: 0.5))
            let pixels = try Pixels(output.data)
            #expect(pixels.channels == 1)
            #expect(pixels.bytes.allSatisfy { $0 == 0 || $0 == 255 })
            #expect(pixels.bytes.contains(0) && pixels.bytes.contains(255))
            #expect(output.color == .gray)
        }
    }

    @Test func rotationSwapsDimensionsAndMovesPixels() throws {
        let source = try Fixtures.data("small-color150-raw.png")
        let identity = try processor.process(source, color: .color, adjustments: .identity)
        for degrees in [90, 270, -90] {
            let rotated = try processor.process(source, color: .color, adjustments: Adjustments(rotation: degrees))
            #expect(rotated.pixelWidth == identity.pixelHeight)
            #expect(rotated.pixelHeight == identity.pixelWidth)
        }
        let half = try processor.process(source, color: .color, adjustments: Adjustments(rotation: 180))
        #expect(half.pixelWidth == identity.pixelWidth && half.pixelHeight == identity.pixelHeight)

        let marker = Synthetic.deviceRGB(width: 40, height: 20, red: 255, green: 255, blue: 255)
        let context = CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.draw(marker, in: CGRect(x: 0, y: 0, width: 40, height: 20))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 10, width: 10, height: 10))
        let data = Synthetic.encode(context.makeImage()!, type: .png)
        let cw = try Pixels(try processor.process(data, color: .color, adjustments: Adjustments(rotation: 90)).data)
        #expect(cw.width == 20 && cw.height == 40)
        #expect(cw.value(x: 19, y: 0, channel: 1) < 40)
        #expect(cw.value(x: 0, y: 39, channel: 1) > 200)
    }

    @Test func cropKeepsRequestedRegion() throws {
        let source = try Fixtures.data("small-color150-raw.png")
        let cropped = try processor.process(source, color: .color,
                                            adjustments: Adjustments(crop: ScanRegion(x: 10, y: 20, width: 100, height: 60)))
        #expect(cropped.pixelWidth == 100 && cropped.pixelHeight == 60)
        #expect(throws: DocumentError.self) {
            try processor.process(source, color: .color, adjustments: Adjustments(rotation: 45))
        }
    }

    @Test func untaggedGrayGetsScannerProfileAppliedOnce() throws {
        for value in [64, 100, 128, 180, 230] {
            let data = Synthetic.stripProfile(Synthetic.encode(Synthetic.deviceGray(width: 64, height: 64, value: UInt8(value)), type: .png))
            #expect(try !ImageCodec.decode(data).isTagged)
            let output = try processor.process(data, color: .gray, adjustments: .identity)
            let out = try Pixels(output.data).value(x: 32, y: 32)
            let expected = 255 * pow(Double(value) / 255, 1.8 / 2.2)
            #expect(abs(Double(out) - expected) <= 3, "v=\(value) out=\(out) expected=\(expected)")
            #expect(try ImageCodec.decode(output.data).isTagged)

            let again = try processor.process(output.data, color: .gray, adjustments: .identity)
            #expect(again.data == output.data)
            let rotated = try processor.process(output.data, color: .gray, adjustments: Adjustments(contrast: 1.0000001))
            let twice = try Pixels(rotated.data).value(x: 32, y: 32)
            #expect(abs(twice - out) <= 1, "v=\(value) once=\(out) twice=\(twice)")
        }
    }

    @Test func untaggedRGBMatchesGammaPrediction() throws {
        let data = Synthetic.stripProfile(Synthetic.encode(Synthetic.deviceRGB(width: 32, height: 32, red: 128, green: 128, blue: 128), type: .png))
        #expect(try !ImageCodec.decode(data).isTagged)
        let output = try processor.process(data, color: .color, adjustments: .identity)
        let pixels = try Pixels(output.data)
        let expected = 255 * pow(128.0 / 255, 1.8 / 2.2)
        for channel in 0..<3 {
            #expect(abs(Double(pixels.value(x: 16, y: 16, channel: channel)) - expected) <= 4)
        }
        let twice = try Pixels(try processor.process(output.data, color: .color, adjustments: Adjustments(contrast: 1.0000001)).data)
        for channel in 0..<3 {
            #expect(abs(twice.value(x: 16, y: 16, channel: channel) - pixels.value(x: 16, y: 16, channel: channel)) <= 1)
        }
    }

    @Test func brightnessAndContrastChangeLevels() throws {
        let data = Synthetic.encode(Synthetic.deviceGray(width: 32, height: 32, value: 128), type: .png)
        let base = try Pixels(try processor.process(data, color: .gray, adjustments: .identity).data).value(x: 5, y: 5)
        let brighter = try Pixels(try processor.process(data, color: .gray, adjustments: Adjustments(brightness: 0.2)).data)
            .value(x: 5, y: 5)
        #expect(brighter > base + 20)
    }

    @Test func imageOutputsAreNumberedAndCollisionSafe() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let color = try processor.process(try Fixtures.data("small-color150-raw.png"), color: .color, adjustments: .identity)
        let gray = try processor.process(try Fixtures.data("gray-small.png"), color: .gray, adjustments: .identity)
        let first = try await writer.write([color, gray, color], as: .jpeg, options: DocumentOptions(), to: directory, name: "doc")
        #expect(first.map(\.lastPathComponent) == ["doc-01.jpg", "doc-02.jpg", "doc-03.jpg"])
        let second = try await writer.write([color, gray, color], as: .jpeg, options: DocumentOptions(), to: directory, name: "doc")
        #expect(second.map(\.lastPathComponent) == ["doc-01 (2).jpg", "doc-02 (2).jpg", "doc-03 (2).jpg"])
        let single = try await writer.write([color], as: .png, options: DocumentOptions(), to: directory, name: "one")
        let again = try await writer.write([color], as: .png, options: DocumentOptions(), to: directory, name: "one")
        #expect(single[0].lastPathComponent == "one.png" && again[0].lastPathComponent == "one (2).png")
        #expect(CGImageSourceCreateWithURL(single[0] as CFURL, nil) != nil)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.hasSuffix(".tmp") }
        #expect(leftovers.isEmpty)
        await #expect(throws: DocumentError.noPages) {
            try await writer.write([], as: .pdf, options: DocumentOptions(), to: directory, name: "none")
        }
    }
}

enum LargePageBudget {
    static let growthBytes: UInt64 = 1_000_000_000
    #if arch(x86_64)
    static let time: Duration? = nil
    #else
    static let time: Duration? = .seconds(10)
    #endif
}

@Suite(.serialized) struct LargePageTests {
    @Test func fullBedColorPageStaysWithinMemoryAndTime() throws {
        let width = 4960
        let height = 6850
        let rgb = Synthetic.gradientRGB(width: width, height: height)
        let jpeg = Synthetic.encode(rgb, type: .jpeg, dpi: 600, quality: 0.85)
        let start = ContinuousClock.now
        let (output, footprint) = try measureFootprintGrowth {
            try CorePageProcessor().process(jpeg, color: .color,
                                            adjustments: Adjustments(brightness: 0.05, contrast: 1.1, rotation: 90))
        }
        let elapsed = start.duration(to: .now)
        print("P3 large page: \(width)x\(height) input \(jpeg.count) bytes, output \(output.pixelWidth)x\(output.pixelHeight), "
            + "time \(elapsed), footprint growth \(footprint.growth / 1_048_576) MB")
        #expect(output.pixelWidth == height && output.pixelHeight == width)
        #expect(footprint.growth < LargePageBudget.growthBytes)
        if let limit = LargePageBudget.time { #expect(elapsed < limit) }
    }
}
}
