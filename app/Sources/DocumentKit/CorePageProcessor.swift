import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import MFCCore

public struct CorePageProcessor: PageProcessor {
    public let defaultDPI: Int
    public let jpegQuality: Double

    public init(defaultDPI: Int = 300, jpegQuality: Double = 0.9) {
        self.defaultDPI = defaultDPI
        self.jpegQuality = jpegQuality
    }

    static let context = CIContext(options: [
        .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any,
        .cacheIntermediates: false,
    ])

    public func process(_ pageData: Data, color: ScanColor, adjustments: Adjustments) throws -> ProcessedPage {
        let rotation = try Self.quarterTurns(adjustments.rotation)
        let decoded = try ImageCodec.decode(pageData)
        let source = decoded.image
        let dpi = decoded.dpi ?? defaultDPI
        let sourceIsGray = ImageCodec.isGray(source)
        let wantsGray = color != .color
        let wantsLineart = color == .lineart
        let sourceIsBilevel = decoded.depth == 1 && sourceIsGray

        if wantsLineart, sourceIsBilevel, adjustments.isIdentity, !decoded.isJPEG {
            return ProcessedPage(data: pageData, format: .png, pixelWidth: source.width, pixelHeight: source.height,
                                 dpi: dpi, color: .lineart)
        }

        if !wantsLineart, decoded.isTagged, adjustments.isIdentity, sourceIsGray == wantsGray {
            return ProcessedPage(
                data: pageData,
                format: decoded.isJPEG ? .jpeg : .png,
                pixelWidth: source.width,
                pixelHeight: source.height,
                dpi: dpi,
                color: color,
                isUnmodifiedJPEG: decoded.isJPEG
            )
        }

        if !wantsLineart, !decoded.isTagged, decoded.isJPEG, adjustments.isIdentity, sourceIsGray == wantsGray,
           let profile = (sourceIsGray ? ScannerProfiles.gray() : ScannerProfiles.rgb()).copyICCData() as Data? {
            return ProcessedPage(
                data: ImageCodec.embedProfile(profile, inJPEG: pageData),
                format: .jpeg,
                pixelWidth: source.width,
                pixelHeight: source.height,
                dpi: dpi,
                color: color,
                isUnmodifiedJPEG: true
            )
        }

        var input = source
        if !decoded.isTagged {
            let profile = sourceIsGray ? ScannerProfiles.gray() : ScannerProfiles.rgb()
            input = source.copy(colorSpace: profile) ?? source
        }

        var image = CIImage(cgImage: input)
        let white = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: image.extent)
        image = image.composited(over: white)

        if adjustments.deskew {
            image = Self.deskewed(image, dpi: dpi)
        }
        if adjustments.autoCrop {
            image = Self.autoCropped(image, dpi: dpi)
        }
        if let crop = adjustments.crop {
            let rect = try Self.cropRect(crop, width: Int(image.extent.width), height: Int(image.extent.height))
            image = image.cropped(to: CGRect(x: rect.minX, y: image.extent.height - rect.maxY,
                                             width: rect.width, height: rect.height))
        }
        image = Self.normalized(image)

        switch rotation {
        case 1: image = image.oriented(.right)
        case 2: image = image.oriented(.down)
        case 3: image = image.oriented(.left)
        default: break
        }

        if adjustments.brightness != 0 || adjustments.contrast != 1 || adjustments.gamma != 1 {
            let filter = CIFilter.colorControls()
            filter.inputImage = image
            filter.brightness = Float(adjustments.brightness)
            filter.contrast = Float(adjustments.contrast)
            filter.saturation = 1
            image = filter.outputImage ?? image
            if adjustments.gamma != 1 {
                let gamma = CIFilter.gammaAdjust()
                gamma.inputImage = image
                gamma.power = Float(min(max(adjustments.gamma, 0.1), 5))
                image = gamma.outputImage ?? image
            }
        }

        var outputGray = wantsGray
        if let threshold = wantsLineart ? (adjustments.threshold ?? 0.5) : adjustments.threshold {
            let mono = CIFilter.colorControls()
            mono.inputImage = image
            mono.saturation = 0
            let filter = CIFilter.colorThreshold()
            filter.inputImage = mono.outputImage ?? image
            filter.threshold = Float(min(max(threshold, 0), 1))
            image = filter.outputImage ?? image
            outputGray = true
        }

        let extent = image.extent.integral
        let width = Int(extent.width)
        let height = Int(extent.height)
        guard width > 0, height > 0 else { throw DocumentError.invalidAdjustment("empty result") }

        let rendered = try Self.render(image, extent: extent, gray: outputGray, bilevel: wantsLineart)
        let format: TransferFormat = decoded.isJPEG && adjustments.threshold == nil && !wantsLineart ? .jpeg : .png
        let data = try ImageCodec.encode(rendered, format: format, dpi: dpi, quality: jpegQuality)
        return ProcessedPage(
            data: data,
            format: format,
            pixelWidth: width,
            pixelHeight: height,
            dpi: dpi,
            color: wantsLineart ? .lineart : (outputGray ? .gray : .color)
        )
    }

    public func isBlank(_ pageData: Data, sensitivity: Double) -> Bool {
        guard let decoded = try? ImageCodec.decode(pageData), sensitivity > 0 else { return false }
        let image = CIImage(cgImage: decoded.image)
        let longSide = Double(max(decoded.image.width, decoded.image.height))
        let scale = min(1, 2400 / longSide)
        guard let gray = PageAnalysis.grayCopy(image, scale: scale, context: Self.context) else { return false }
        let side = Double(max(gray.width, gray.height))
        let blockSize = max(1, Int((side / 600).rounded(.up)))
        return PageAnalysis.inkFraction(gray, pool: blockSize) < 0.002 / sensitivity
    }

    private static func normalized(_ image: CIImage) -> CIImage {
        image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
    }

    private static func deskewed(_ image: CIImage, dpi: Int) -> CIImage {
        let scale = min(1, 100 / Double(max(dpi, 1)))
        guard let gray = PageAnalysis.grayCopy(image, scale: scale, context: context),
              let correction = PageAnalysis.skewCorrection(gray) else { return image }
        let extent = image.extent
        let center = CGPoint(x: extent.midX, y: extent.midY)
        let transform = CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: correction)
            .translatedBy(x: -center.x, y: -center.y)
        let white = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: extent)
        return image.transformed(by: transform, highQualityDownsample: false)
            .composited(over: white)
            .cropped(to: extent)
    }

    private static func autoCropped(_ image: CIImage, dpi: Int) -> CIImage {
        let image = normalized(image)
        let scale = min(1, 75 / Double(max(dpi, 1)))
        guard let gray = PageAnalysis.grayCopy(image, scale: scale, context: context) else { return image }
        let pageArea = Double(gray.width * gray.height)
        var rect = PageAnalysis.segmentedRect(gray)
        if rect == nil {
            let margin = Int((3.0 / 25.4 * 75).rounded())
            if let box = PageAnalysis.contentRect(gray, margin: margin) {
                let coverage = Double(box.width * box.height) / pageArea
                if coverage <= 0.97, coverage >= 0.05 { rect = box }
            }
        }
        guard let rect else { return image }
        let factor = Double(image.extent.width) / Double(gray.width)
        let factorY = Double(image.extent.height) / Double(gray.height)
        let crop = CGRect(x: rect.minX * factor, y: image.extent.height - rect.maxY * factorY,
                          width: rect.width * factor, height: rect.height * factorY)
        return image.cropped(to: crop.intersection(image.extent))
    }

    private static func render(_ image: CIImage, extent: CGRect, gray: Bool, bilevel: Bool = false) throws -> CGImage {
        let width = Int(extent.width)
        let height = Int(extent.height)
        let bytesPerPixel = gray ? 1 : 4
        let rowBytes = width * bytesPerPixel
        var buffer = Data(count: rowBytes * height)
        guard let space = gray ? CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)
                               : CGColorSpace(name: CGColorSpace.sRGB) else {
            throw DocumentError.encodeFailed
        }
        buffer.withUnsafeMutableBytes { (pointer: UnsafeMutableRawBufferPointer) in
            context.render(image, toBitmap: pointer.baseAddress!, rowBytes: rowBytes, bounds: extent,
                           format: gray ? .L8 : .RGBA8, colorSpace: space)
        }
        if bilevel { return try ImageCodec.packBilevel(buffer, width: width, height: height) }
        guard let provider = CGDataProvider(data: buffer as CFData),
              let result = CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: bytesPerPixel * 8,
                bytesPerRow: rowBytes, space: space,
                bitmapInfo: CGBitmapInfo(rawValue: gray ? CGImageAlphaInfo.none.rawValue
                                                        : CGImageAlphaInfo.noneSkipLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              ) else {
            throw DocumentError.encodeFailed
        }
        return result
    }

    private static func quarterTurns(_ degrees: Int) throws -> Int {
        guard degrees % 90 == 0 else { throw DocumentError.invalidAdjustment("rotation \(degrees)") }
        return ((degrees / 90) % 4 + 4) % 4
    }

    private static func cropRect(_ crop: ScanRegion, width: Int, height: Int) throws -> CGRect {
        let x = min(max(crop.x, 0), width)
        let y = min(max(crop.y, 0), height)
        let w = min(crop.width, width - x)
        let h = min(crop.height, height - y)
        guard w > 0, h > 0 else { throw DocumentError.invalidAdjustment("crop outside image") }
        return CGRect(x: x, y: y, width: w, height: h)
    }
}
