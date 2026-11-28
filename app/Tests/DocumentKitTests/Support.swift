import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Darwin
import MFCCore
import Testing
import UniformTypeIdentifiers
@testable import DocumentKit

@Suite(.serialized) enum DocumentKitSuites {}

enum Fixtures {
    static func url(_ name: String) -> URL {
        var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while directory.path != "/" {
            let candidate = directory.appendingPathComponent("Fixtures/images/\(name)")
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            directory.deleteLastPathComponent()
        }
        fatalError("fixture \(name) not found")
    }

    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: url(name))
    }
}

func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("DocumentKitTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

enum Synthetic {
    static func stripProfile(_ png: Data) -> Data {
        let bytes = [UInt8](png)
        var result = Array(bytes[0..<8])
        var index = 8
        while index + 8 <= bytes.count {
            let length = Int(bytes[index]) << 24 | Int(bytes[index + 1]) << 16 | Int(bytes[index + 2]) << 8 | Int(bytes[index + 3])
            let type = String(decoding: bytes[(index + 4)..<(index + 8)], as: UTF8.self)
            let end = index + 12 + length
            if type != "iCCP" && type != "sRGB" && type != "gAMA" && type != "cHRM" {
                result.append(contentsOf: bytes[index..<end])
            }
            index = end
        }
        return Data(result)
    }

    static func encode(_ image: CGImage, type: UTType, dpi: Int = 300, quality: Double = 0.9) -> Data {
        let output = NSMutableData()
        let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi,
            kCGImageDestinationLossyCompressionQuality: quality,
        ] as CFDictionary)
        precondition(CGImageDestinationFinalize(destination))
        return output as Data
    }

    static func deviceGray(width: Int, height: Int, value: UInt8) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.setFillColor(gray: CGFloat(value) / 255, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    static func deviceRGB(width: Int, height: Int, red: UInt8, green: UInt8, blue: UInt8) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    static func gradientRGB(width: Int, height: Int, noise: Bool = false) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let pointer = context.data!.assumingMemoryBound(to: UInt8.self)
        let rowBytes = context.bytesPerRow
        var seed: UInt32 = 12345
        for y in 0..<height {
            let row = pointer + y * rowBytes
            for x in 0..<width {
                seed = seed &* 1664525 &+ 1013904223
                let grain = noise ? Int(seed >> 28) : 0
                row[x * 4] = UInt8(truncatingIfNeeded: x / 20 + y / 40 + grain)
                row[x * 4 + 1] = UInt8(truncatingIfNeeded: (x ^ y) >> 4)
                row[x * 4 + 2] = UInt8(truncatingIfNeeded: y / 30)
                row[x * 4 + 3] = 255
            }
        }
        return context.makeImage()!
    }

    static let paragraph = [
        "The quick brown fox jumps over the lazy dog near the river bank",
        "Pack my box with five dozen liquor jugs before the evening train",
        "How vexingly quick daft zebras jump across the frozen meadow today",
        "Sphinx of black quartz judge my vow and write this letter clearly",
        "Jackdaws love my big sphinx of quartz while the market is closed",
        "We promptly judged antique ivory buckles for the next prize round",
        "A wizard job is to vex chumps quickly in fog with a long spell",
        "Crazy Fredrick bought many very exquisite opal jewels last spring",
        "Amazingly few discotheques provide jukeboxes in the old town hall",
        "The five boxing wizards jump quickly over the sleeping garden gate",
    ]

    static func rotatedTextPage(angleDegrees: Double, width: Int = 2480, height: Int = 3508, fontSize: CGFloat = 58,
                                lines: [String] = paragraph) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
        context.rotate(by: angleDegrees * .pi / 180)
        context.translateBy(x: -CGFloat(width) / 2, y: -CGFloat(height) / 2)
        context.setFillColor(gray: 0, alpha: 1)
        let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
        for (index, text) in lines.enumerated() {
            let attributed = NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
            ])
            context.textPosition = CGPoint(x: CGFloat(width) * 0.1, y: CGFloat(height) * 0.8 - CGFloat(index) * fontSize * 2)
            CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
        }
        return context.makeImage()!
    }

    static func noisyPage(width: Int, height: Int, level: Int = 240, amplitude: Int = 6, draw: (CGContext) -> Void = { _ in }) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(gray: CGFloat(level) / 255, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        draw(context)
        let pointer = context.data!.assumingMemoryBound(to: UInt8.self)
        var seed: UInt32 = 987
        for y in 0..<height {
            let row = pointer + y * context.bytesPerRow
            for x in 0..<width {
                seed = seed &* 1664525 &+ 1013904223
                let delta = Int(seed >> 24) % (2 * amplitude + 1) - amplitude
                for c in 0..<3 { row[x * 4 + c] = UInt8(max(0, min(255, Int(row[x * 4 + c]) + delta))) }
            }
        }
        return context.makeImage()!
    }

    struct TextPage {
        var image: CGImage
        var lineRects: [CGRect]
    }

    static func textPage(lines: [String], width: Int = 2480, height: Int = 3508, fontSize: CGFloat = 80) -> TextPage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(gray: 0, alpha: 1)
        let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
        var rects: [CGRect] = []
        for (index, text) in lines.enumerated() {
            let attributed = NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
            ])
            let line = CTLineCreateWithAttributedString(attributed)
            let baseline = CGFloat(height) - 500 - CGFloat(index) * 300
            context.textPosition = CGPoint(x: 200, y: baseline)
            CTLineDraw(line, context)
            let bounds = CTLineGetBoundsWithOptions(line, [])
            rects.append(CGRect(x: 200 + bounds.minX, y: baseline + bounds.minY, width: bounds.width,
                                height: bounds.height))
        }
        return TextPage(image: context.makeImage()!, lineRects: rects)
    }
}

struct Pixels {
    var width: Int
    var height: Int
    var channels: Int
    var bytes: [UInt8]

    init(_ data: Data) throws {
        let image = try ImageCodec.decode(data).image
        let w = image.width
        let h = image.height
        let gray = ImageCodec.isGray(image)
        let n = gray ? 1 : 4
        var storage = [UInt8](repeating: 0, count: w * h * n)
        let drawn: Bool = storage.withUnsafeMutableBytes { pointer in
            guard let context = CGContext(
                data: pointer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                bytesPerRow: w * n,
                space: gray ? (image.colorSpace ?? CGColorSpaceCreateDeviceGray()) : CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: gray ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        precondition(drawn)
        width = w
        height = h
        channels = n
        bytes = storage
    }

    func value(x: Int, y: Int, channel: Int = 0) -> Int {
        Int(bytes[(y * width + x) * channels + channel])
    }
}

func currentFootprintBytes() -> UInt64 {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let status = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return status == KERN_SUCCESS ? info.phys_footprint : 0
}

struct FootprintGrowth {
    var baseline: UInt64
    var peak: UInt64

    var growth: UInt64 { peak > baseline ? peak - baseline : 0 }
}

func measureFootprintGrowth<T>(_ work: () throws -> T) rethrows -> (value: T, footprint: FootprintGrowth) {
    let baseline = currentFootprintBytes()
    let peak = LockedPeak(baseline)
    let sampler = Thread {
        while !Thread.current.isCancelled {
            peak.record(currentFootprintBytes())
            Thread.sleep(forTimeInterval: 0.001)
        }
    }
    sampler.start()
    defer { sampler.cancel() }
    let value = try work()
    peak.record(currentFootprintBytes())
    return (value, FootprintGrowth(baseline: baseline, peak: peak.value))
}

final class LockedPeak: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: UInt64

    init(_ initial: UInt64) {
        stored = initial
    }

    func record(_ sample: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        stored = max(stored, sample)
    }

    var value: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}
