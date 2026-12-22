import CoreGraphics
import CoreImage
import Foundation
import MFCCore
import CoreText
import Testing
import UniformTypeIdentifiers
@testable import DocumentKit

extension DocumentKitSuites {
@Suite struct PageAnalysisTests {
    let processor = CorePageProcessor()

    func residualDegrees(_ data: Data) throws -> Double {
        let image = CIImage(cgImage: try ImageCodec.decode(data).image)
        let gray = try #require(PageAnalysis.grayCopy(image, scale: 100.0 / 300.0, context: CorePageProcessor.context))
        return abs((PageAnalysis.projectionAngle(gray) ?? 0) * 180 / .pi)
    }

    @Test func deskewRemovesSkewAndLeavesStraightPagesAlone() throws {
        for angle in [3.0, -4.5] {
            let data = Synthetic.encode(Synthetic.rotatedTextPage(angleDegrees: angle), type: .png)
            let before = try residualDegrees(data)
            let output = try processor.process(data, color: .gray, adjustments: Adjustments(deskew: true))
            let after = try residualDegrees(output.data)
            print("P3 deskew \(angle): before \(before) after \(after)")
            #expect(abs(before - abs(angle)) < 0.3)
            #expect(after <= 0.3, "angle \(angle) residual \(after)")
            #expect(output.pixelWidth == 2480 && output.pixelHeight == 3508)
        }
        let straight = Synthetic.encode(Synthetic.rotatedTextPage(angleDegrees: 0), type: .png)
        let plain = try processor.process(straight, color: .gray, adjustments: Adjustments(brightness: 0.0001))
        let deskewed = try processor.process(straight, color: .gray, adjustments: Adjustments(brightness: 0.0001, deskew: true))
        #expect(plain.data == deskewed.data)

        let empty = Synthetic.encode(Synthetic.noisyPage(width: 1240, height: 1754), type: .png)
        let a = try processor.process(empty, color: .gray, adjustments: Adjustments(brightness: 0.0001))
        let b = try processor.process(empty, color: .gray, adjustments: Adjustments(brightness: 0.0001, deskew: true))
        #expect(a.data == b.data)
    }

    @Test func deskewWorksWithFewTextLines() throws {
        let few = Array(Synthetic.paragraph.prefix(3))
        let data = Synthetic.encode(Synthetic.rotatedTextPage(angleDegrees: 3, lines: few), type: .png)
        let before = try residualDegrees(data)
        let output = try processor.process(data, color: .gray, adjustments: Adjustments(deskew: true))
        let after = try residualDegrees(output.data)
        print("P3 deskew few lines: before \(before) after \(after)")
        #expect(before > 2)
        #expect(after <= 0.3)
    }

    @Test func autoCropFollowsContentBlock() throws {
        let block = CGRect(x: 600, y: 1200, width: 900, height: 700)
        let page = Synthetic.noisyPage(width: 2480, height: 3508) { context in
            context.setFillColor(gray: 0.15, alpha: 1)
            context.fill(block)
        }
        let data = Synthetic.encode(page, type: .png)
        let output = try processor.process(data, color: .gray, adjustments: Adjustments(autoCrop: true))
        let margin = 3.0 / 25.4 * 300
        let tolerance = 2.0 / 25.4 * 300
        print("P3 autocrop: \(output.pixelWidth)x\(output.pixelHeight) expected \(block.width + 2 * margin)x\(block.height + 2 * margin)")
        #expect(abs(Double(output.pixelWidth) - (block.width + 2 * margin)) <= tolerance)
        #expect(abs(Double(output.pixelHeight) - (block.height + 2 * margin)) <= tolerance)
        let pixels = try Pixels(output.data)
        #expect(pixels.value(x: pixels.width / 2, y: pixels.height / 2) < 120)
        #expect(pixels.value(x: 3, y: 3) > 180)

        let full = Synthetic.noisyPage(width: 1240, height: 1754, level: 90, amplitude: 4)
        let fullOut = try processor.process(Synthetic.encode(full, type: .png), color: .gray, adjustments: Adjustments(autoCrop: true))
        #expect(fullOut.pixelWidth == 1240 && fullOut.pixelHeight == 1754)

        let empty = Synthetic.noisyPage(width: 1240, height: 1754)
        let emptyOut = try processor.process(Synthetic.encode(empty, type: .png), color: .gray, adjustments: Adjustments(autoCrop: true))
        #expect(emptyOut.pixelWidth == 1240 && emptyOut.pixelHeight == 1754)
    }

    @Test func blankDetection() throws {
        let width = 1240
        let height = 1754
        let blank = Synthetic.encode(Synthetic.noisyPage(width: width, height: height), type: .jpeg)
        #expect(processor.isBlank(blank, sensitivity: 1))

        let text = Synthetic.encode(Synthetic.noisyPage(width: width, height: height) { context in
            let font = CTFontCreateWithName("Helvetica" as CFString, 21, nil)
            let attributed = NSAttributedString(string: "Total amount due on receipt of this invoice is 318.40",
                                                attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            context.setFillColor(gray: 0, alpha: 1)
            context.textPosition = CGPoint(x: 200, y: 900)
            CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
        }, type: .jpeg)
        #expect(!processor.isBlank(text, sensitivity: 1))

        let streak = Synthetic.encode(Synthetic.noisyPage(width: width, height: height) { context in
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(CGRect(x: 20, y: 0, width: 15, height: height))
            context.fill(CGRect(x: 0, y: height - 30, width: width, height: 12))
        }, type: .jpeg)
        #expect(processor.isBlank(streak, sensitivity: 1))
        #expect(!processor.isBlank(Data([1, 2, 3]), sensitivity: 1))
    }

    @Test func gammaRaisesMidGrayAsPredicted() throws {
        let space = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!
        let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.setFillColor(gray: 128.0 / 255, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        let data = Synthetic.encode(context.makeImage()!, type: .png)
        #expect(try ImageCodec.decode(data).isTagged)
        let base = try Pixels(try processor.process(data, color: .gray, adjustments: Adjustments(brightness: 0.0001)).data).value(x: 9, y: 9)
        let output = try processor.process(data, color: .gray, adjustments: Adjustments(gamma: 0.7))
        let value = try Pixels(output.data).value(x: 9, y: 9)
        let expected = 255 * pow(128.0 / 255, 0.7)
        print("P3 gamma 0.7: base \(base) out \(value) expected \(expected)")
        #expect(abs(Double(value) - expected) <= 3)
        let identity = try processor.process(data, color: .gray, adjustments: Adjustments())
        #expect(identity.data == data)
    }
}
}

extension DocumentKitSuites.LargePageTests {
    @Test func fullBedPageWithDeskewAndAutoCropStaysWithinTimeBudget() throws {
        let page = Synthetic.rotatedTextPage(angleDegrees: 2, width: 4960, height: 6850, fontSize: 120)
        let jpeg = Synthetic.encode(page, type: .jpeg, dpi: 600, quality: 0.85)
        let start = ContinuousClock.now
        let (output, footprint) = try measureFootprintGrowth {
            try CorePageProcessor().process(jpeg, color: .color, adjustments: Adjustments(autoCrop: true, deskew: true))
        }
        let elapsed = start.duration(to: .now)
        print("P3 600dpi deskew+autocrop: \(output.pixelWidth)x\(output.pixelHeight) in \(elapsed), footprint growth \(footprint.growth / 1_048_576) MB")
        if let limit = DocumentKitSuites.LargePageBudget.time { #expect(elapsed < limit) }
        #expect(footprint.growth < DocumentKitSuites.LargePageBudget.growthBytes)
    }
}
