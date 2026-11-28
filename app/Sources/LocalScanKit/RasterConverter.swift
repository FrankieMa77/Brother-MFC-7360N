import Foundation
import ImageIO
import CoreGraphics

enum RasterConverter {
    static func png(header: PageHeader, lines: Int, data: Data) -> Data? {
        let width = header.width
        let pixels: Data
        let channels = header.channels
        if header.bits == 1 {
            pixels = expandLineart(data, width: width, lines: lines)
        } else {
            pixels = data
        }
        let space = channels == 3 ? CGColorSpaceCreateDeviceRGB() : CGColorSpaceCreateDeviceGray()
        let bitsPerPixel = channels * 8
        guard let provider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(
                width: width,
                height: lines,
                bitsPerComponent: 8,
                bitsPerPixel: bitsPerPixel,
                bytesPerRow: width * channels,
                space: space,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              )
        else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil) else {
            return nil
        }
        let properties: [CFString: Any] = [
            kCGImagePropertyDPIWidth: header.dpi,
            kCGImagePropertyDPIHeight: header.dpi,
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    private static func expandLineart(_ data: Data, width: Int, lines: Int) -> Data {
        let rowBytes = (width + 7) / 8
        var out = Data(count: width * lines)
        out.withUnsafeMutableBytes { destination in
            data.withUnsafeBytes { source in
                for row in 0..<lines {
                    for column in 0..<width {
                        let byte: UInt8 = source[row * rowBytes + column / 8]
                        let bit: UInt8 = (byte >> (7 - UInt8(column % 8))) & 1
                        let value: UInt8 = bit == 1 ? 0 : 255
                        destination[row * width + column] = value
                    }
                }
            }
        }
        return out
    }
}
