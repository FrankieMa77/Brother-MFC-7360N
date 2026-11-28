import CoreGraphics
import Foundation
import ImageIO
import MFCCore
import UniformTypeIdentifiers

struct DecodedImage {
    let image: CGImage
    let isTagged: Bool
    let isJPEG: Bool
    let dpi: Int?
    let depth: Int
}

enum ImageCodec {
    static func decode(_ data: Data) throws -> DecodedImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw DocumentError.decodeFailed
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let type = CGImageSourceGetType(source) as String?
        let tagged = hasProfile(data, type: type) ?? (properties[kCGImagePropertyProfileName] != nil)
        let dpi = (properties[kCGImagePropertyDPIWidth] as? NSNumber).map { Int($0.doubleValue.rounded()) }
        return DecodedImage(image: image, isTagged: tagged, isJPEG: type == UTType.jpeg.identifier,
                            dpi: dpi.flatMap { $0 > 0 ? $0 : nil },
                            depth: (properties[kCGImagePropertyDepth] as? NSNumber)?.intValue ?? image.bitsPerComponent)
    }

    static func encode(_ image: CGImage, format: TransferFormat, dpi: Int, quality: Double) throws -> Data {
        let type = format == .jpeg ? UTType.jpeg : UTType.png
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil) else {
            throw DocumentError.encodeFailed
        }
        var properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi,
        ]
        if format == .jpeg {
            properties[kCGImageDestinationLossyCompressionQuality] = min(max(quality, 0.05), 1)
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw DocumentError.encodeFailed }
        let encoded = output as Data
        if format == .jpeg, hasProfile(encoded, type: UTType.jpeg.identifier) != true,
           let profile = image.colorSpace?.copyICCData() as Data? {
            return embedProfile(profile, inJPEG: encoded)
        }
        return encoded
    }

    static func hasProfile(_ data: Data, type: String?) -> Bool? {
        let bytes = [UInt8](data.prefix(1 << 20))
        switch type {
        case UTType.png.identifier: return pngHasProfile(bytes)
        case UTType.jpeg.identifier: return jpegHasProfile(bytes)
        default: return nil
        }
    }

    private static func pngHasProfile(_ bytes: [UInt8]) -> Bool {
        var index = 8
        while index + 8 <= bytes.count {
            let length = Int(bytes[index]) << 24 | Int(bytes[index + 1]) << 16 | Int(bytes[index + 2]) << 8 | Int(bytes[index + 3])
            let type = String(decoding: bytes[(index + 4)..<(index + 8)], as: UTF8.self)
            if type == "iCCP" || type == "sRGB" { return true }
            if type == "IDAT" || type == "IEND" { return false }
            index += 12 + length
        }
        return false
    }

    private static func jpegHasProfile(_ bytes: [UInt8]) -> Bool {
        let signature = Array("ICC_PROFILE\0".utf8)
        var index = 2
        while index + 4 <= bytes.count, bytes[index] == 0xFF {
            let marker = bytes[index + 1]
            if marker == 0xDA || marker == 0xD9 { return false }
            let length = Int(bytes[index + 2]) << 8 | Int(bytes[index + 3])
            if marker == 0xE2, index + 4 + signature.count <= bytes.count,
               Array(bytes[(index + 4)..<(index + 4 + signature.count)]) == signature { return true }
            index += 2 + length
        }
        return false
    }

    static func embedProfile(_ profile: Data, inJPEG jpeg: Data) -> Data {
        let bytes = [UInt8](jpeg.prefix(1 << 20))
        guard profile.count <= 65_519, bytes.count > 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else { return jpeg }
        var index = 2
        while index + 4 <= bytes.count, bytes[index] == 0xFF, (0xE0...0xEF).contains(bytes[index + 1]) {
            index += 2 + (Int(bytes[index + 2]) << 8 | Int(bytes[index + 3]))
        }
        let length = 2 + 12 + 2 + profile.count
        var segment: [UInt8] = [0xFF, 0xE2, UInt8(length >> 8), UInt8(length & 0xFF)]
        segment.append(contentsOf: Array("ICC_PROFILE\0".utf8))
        segment.append(contentsOf: [1, 1])
        var result = Data(jpeg.prefix(index))
        result.append(contentsOf: segment)
        result.append(profile)
        result.append(jpeg.dropFirst(index))
        return result
    }

    static func packBilevel(_ gray: Data, width: Int, height: Int) throws -> CGImage {
        let rowBytes = (width + 7) / 8
        var packed = Data(count: rowBytes * height)
        gray.withUnsafeBytes { source in
            packed.withUnsafeMutableBytes { target in
                for row in 0..<height {
                    for column in 0..<width where source[row * width + column] >= 128 {
                        target[row * rowBytes + column / 8] |= UInt8(0x80 >> (column % 8))
                    }
                }
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2),
              let provider = CGDataProvider(data: packed as CFData),
              let result = CGImage(
                width: width, height: height, bitsPerComponent: 1, bitsPerPixel: 1, bytesPerRow: rowBytes,
                space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              ) else {
            throw DocumentError.encodeFailed
        }
        return result
    }

    static func bilevel(_ image: CGImage) throws -> CGImage {
        let width = image.width
        let height = image.height
        var gray = Data(count: width * height)
        let drawn: Bool = gray.withUnsafeMutableBytes { pointer in
            guard let context = CGContext(
                data: pointer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { throw DocumentError.encodeFailed }
        return try packBilevel(gray, width: width, height: height)
    }


    static func isGray(_ image: CGImage) -> Bool {
        image.colorSpace?.model == .monochrome
    }
}

public enum DocumentError: Error, Sendable, Equatable {
    case decodeFailed
    case encodeFailed
    case invalidAdjustment(String)
    case noPages
    case writeFailed(String)
}
