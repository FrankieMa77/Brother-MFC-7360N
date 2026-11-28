import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import Vision

struct GrayBuffer {
    var width: Int
    var height: Int
    var bytes: [UInt8]

    func median(where include: (Int, Int) -> Bool) -> Double {
        var histogram = [Int](repeating: 0, count: 256)
        var total = 0
        for y in 0..<height {
            for x in 0..<width where include(x, y) {
                histogram[Int(bytes[y * width + x])] += 1
                total += 1
            }
        }
        guard total > 0 else { return 255 }
        var seen = 0
        for level in 0..<256 {
            seen += histogram[level]
            if seen * 2 >= total { return Double(level) }
        }
        return 255
    }

    func cgImage() -> CGImage? {
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

enum PageAnalysis {
    static let minimumSkew = 0.2
    static let maximumSkew = 10.0

    static func grayCopy(_ image: CIImage, scale: Double, context: CIContext) -> GrayBuffer? {
        let extent = image.extent
        let width = max(1, Int((extent.width * scale).rounded()))
        let height = max(1, Int((extent.height * scale).rounded()))
        var scaled = image.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        if scale < 1 {
            let filter = CIFilter.lanczosScaleTransform()
            filter.inputImage = scaled
            filter.scale = Float(scale)
            filter.aspectRatio = 1
            scaled = filter.outputImage ?? scaled
        }
        guard let space = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2) else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height)
        bytes.withUnsafeMutableBytes { pointer in
            context.render(scaled, toBitmap: pointer.baseAddress!, rowBytes: width,
                           bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .L8, colorSpace: space)
        }
        return GrayBuffer(width: width, height: height, bytes: bytes)
    }

    static func skewCorrection(_ gray: GrayBuffer) -> Double? {
        let text = textAngle(gray)
        let radians = text.flatMap { abs($0) * 180 / .pi >= minimumSkew ? $0 : nil } ?? projectionAngle(gray)
        guard let radians else { return nil }
        let degrees = abs(radians) * 180 / .pi
        guard degrees >= minimumSkew, degrees <= maximumSkew else { return nil }
        return radians
    }

    static func textAngle(_ gray: GrayBuffer) -> Double? {
        guard let image = gray.cgImage() else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return nil }
        var angles: [Double] = []
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first, candidate.string.count >= 3,
                  let box = try? candidate.boundingBox(for: candidate.string.startIndex..<candidate.string.endIndex) else {
                continue
            }
            let dx = (box.bottomRight.x - box.bottomLeft.x) * Double(gray.width)
            let dy = (box.bottomRight.y - box.bottomLeft.y) * Double(gray.height)
            guard dx > Double(gray.width) * 0.05 else { continue }
            angles.append(atan2(dy, dx))
        }
        guard angles.count >= 5 else { return nil }
        angles.sort()
        return -angles[angles.count / 2]
    }

    static func projectionAngle(_ gray: GrayBuffer) -> Double? {
        let background = gray.median { _, _ in true }
        let limit = UInt8(max(0, min(255, background * 0.6)))
        var points: [(Double, Double)] = []
        let step = max(1, gray.width * gray.height / 200_000)
        var counter = 0
        for y in 0..<gray.height {
            for x in 0..<gray.width where gray.bytes[y * gray.width + x] < limit {
                counter += 1
                if counter % step == 0 { points.append((Double(x), Double(gray.height - y))) }
            }
        }
        guard points.count >= 200 else { return nil }
        let bins = gray.width + gray.height + 4
        let offset = Double(gray.width) * 0.2
        func score(_ angle: Double) -> Double {
            let sine = sin(angle)
            let cosine = cos(angle)
            var histogram = [Double](repeating: 0, count: bins)
            for (x, y) in points {
                let index = Int(x * sine + y * cosine + offset)
                if index >= 0, index < bins { histogram[index] += 1 }
            }
            return histogram.reduce(0) { $0 + $1 * $1 }
        }
        var best = 0.0
        var bestScore = score(0)
        let zeroScore = bestScore
        var angle = -5.0
        while angle <= 5.0001 {
            let value = score(angle * .pi / 180)
            if value > bestScore { bestScore = value; best = angle }
            angle += 0.5
        }
        let center = best
        angle = center - 0.5
        while angle <= center + 0.5001 {
            let value = score(angle * .pi / 180)
            if value > bestScore { bestScore = value; best = angle }
            angle += 0.05
        }
        guard bestScore > zeroScore * 1.1 else { return 0 }
        return best * .pi / 180
    }

    static func contentRect(_ gray: GrayBuffer, margin: Int) -> CGRect? {
        let ring = max(1, Int(Double(min(gray.width, gray.height)) * 0.01))
        let background = gray.median { x, y in
            x < ring || y < ring || x >= gray.width - ring || y >= gray.height - ring
        }
        var rows = [Int](repeating: 0, count: gray.height)
        var columns = [Int](repeating: 0, count: gray.width)
        for y in 0..<gray.height {
            for x in 0..<gray.width where abs(Double(gray.bytes[y * gray.width + x]) - background) > 40 {
                rows[y] += 1
                columns[x] += 1
            }
        }
        guard let top = rows.firstIndex(where: { $0 >= 2 }), let bottom = rows.lastIndex(where: { $0 >= 2 }),
              let left = columns.firstIndex(where: { $0 >= 2 }), let right = columns.lastIndex(where: { $0 >= 2 }) else {
            return nil
        }
        let minX = max(0, left - margin)
        let minY = max(0, top - margin)
        let maxX = min(gray.width, right + 1 + margin)
        let maxY = min(gray.height, bottom + 1 + margin)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    static func segmentedRect(_ gray: GrayBuffer) -> CGRect? {
        guard let image = gray.cgImage() else { return nil }
        let request = VNDetectDocumentSegmentationRequest()
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil,
              let observation = request.results?.first, observation.confidence >= 0.9 else { return nil }
        let xs = [observation.topLeft.x, observation.topRight.x, observation.bottomLeft.x, observation.bottomRight.x]
        let ys = [observation.topLeft.y, observation.topRight.y, observation.bottomLeft.y, observation.bottomRight.y]
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return nil }
        let coverage = (maxX - minX) * (maxY - minY)
        guard coverage >= 0.2, coverage <= 0.95 else { return nil }
        return CGRect(x: minX * Double(gray.width), y: (1 - maxY) * Double(gray.height),
                      width: (maxX - minX) * Double(gray.width), height: (maxY - minY) * Double(gray.height))
    }

    static func inkFraction(_ gray: GrayBuffer, pool: Int) -> Double {
        let cellsX = gray.width / pool
        let cellsY = gray.height / pool
        guard cellsX > 0, cellsY > 0 else { return 0 }
        var cells = [UInt8](repeating: 255, count: cellsX * cellsY)
        for cy in 0..<cellsY {
            for cx in 0..<cellsX {
                var lowest: UInt8 = 255
                for y in (cy * pool)..<((cy + 1) * pool) {
                    let row = y * gray.width
                    for x in (cx * pool)..<((cx + 1) * pool) {
                        lowest = min(lowest, gray.bytes[row + x])
                    }
                }
                cells[cy * cellsX + cx] = lowest
            }
        }
        let borderX = Int((Double(cellsX) * 0.04).rounded(.up))
        let borderY = Int((Double(cellsY) * 0.04).rounded(.up))
        var histogram = [Int](repeating: 0, count: 256)
        var total = 0
        for y in borderY..<max(borderY, cellsY - borderY) {
            for x in borderX..<max(borderX, cellsX - borderX) {
                histogram[Int(cells[y * cellsX + x])] += 1
                total += 1
            }
        }
        guard total > 0 else { return 0 }
        var seen = 0
        var background = 255
        for level in 0..<256 {
            seen += histogram[level]
            if seen * 2 >= total { background = level; break }
        }
        let limit = Int(Double(background) * 0.7)
        var ink = 0
        for level in 0..<min(256, limit) { ink += histogram[level] }
        return Double(ink) / Double(total)
    }
}
