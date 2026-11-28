import CoreGraphics
import Foundation

enum ScannerProfiles {
    static let resourceDirectory = "/System/Library/Frameworks/ICADevices.framework/Resources"

    static func gray(directory: String = resourceDirectory) -> CGColorSpace {
        load("Scanner Gray Profile.icc", directory: directory, model: .monochrome) ?? fallbackGray
    }

    static func rgb(directory: String = resourceDirectory) -> CGColorSpace {
        load("Scanner RGB Profile.icc", directory: directory, model: .rgb) ?? fallbackRGB
    }

    static var fallbackGray: CGColorSpace {
        CGColorSpace(calibratedGrayWhitePoint: [0.9505, 1.0, 1.089], blackPoint: [0, 0, 0], gamma: 1.8)
            ?? CGColorSpaceCreateDeviceGray()
    }

    static var fallbackRGB: CGColorSpace {
        CGColorSpace(
            calibratedRGBWhitePoint: [0.9505, 1.0, 1.089],
            blackPoint: [0, 0, 0],
            gamma: [1.8, 1.8, 1.8],
            matrix: [0.4124, 0.2126, 0.0193, 0.3576, 0.7152, 0.1192, 0.1805, 0.0722, 0.9505]
        ) ?? CGColorSpaceCreateDeviceRGB()
    }

    private static func load(_ name: String, directory: String, model: CGColorSpaceModel) -> CGColorSpace? {
        let url = URL(fileURLWithPath: directory).appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url),
              let space = CGColorSpace(iccData: data as CFData),
              space.model == model else { return nil }
        return space
    }
}
