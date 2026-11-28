import Foundation
import Testing
@testable import LocalScanKit

@Suite struct RasterConverterTests {
    @Test func grayConvertsToPNG() throws {
        let header = PageHeader(width: 4, bits: 8, channels: 1, dpi: 200)
        let data = Data([0, 64, 128, 255, 0, 64, 128, 255])
        let png = try #require(RasterConverter.png(header: header, lines: 2, data: data))
        #expect(png.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]))
        let image = try #require(decode(png))
        #expect(image.width == 4 && image.height == 2)
        #expect(image.pixels[0] == 0)
        #expect(image.pixels[3 * 4] == 255)
        #expect(abs(image.pixels[2 * 4].distance(to: 128)) <= 2)
        #expect(image.dpi.map { Int($0.rounded()) } == 200)
    }

    @Test func colorConvertsToPNG() throws {
        let header = PageHeader(width: 2, bits: 8, channels: 3, dpi: 150)
        let data = Data([255, 0, 0, 0, 255, 0])
        let png = try #require(RasterConverter.png(header: header, lines: 1, data: data))
        let image = try #require(decode(png))
        #expect(image.width == 2 && image.height == 1)
        #expect(Array(image.pixels[0..<3]) == [255, 0, 0])
        #expect(Array(image.pixels[4..<7]) == [0, 255, 0])
    }

    @Test func lineartOneBitConvertsToPNG() throws {
        let header = PageHeader(width: 10, bits: 1, channels: 1, dpi: 300)
        let data = Data([0b1010_0000, 0b1100_0000, 0b0000_0000, 0b0100_0000])
        let png = try #require(RasterConverter.png(header: header, lines: 2, data: data))
        let image = try #require(decode(png))
        #expect(image.width == 10 && image.height == 2)
        #expect(image.pixels[0] == 0)
        #expect(image.pixels[4] == 255)
        #expect(image.pixels[8 * 4] == 0)
        #expect(image.pixels[(10 + 9) * 4] == 0)
        #expect(image.pixels[(10 + 1) * 4] == 255)
    }

    @Test func invalidGeometryYieldsNil() {
        let header = PageHeader(width: 4, bits: 8, channels: 1, dpi: 100)
        #expect(RasterConverter.png(header: header, lines: 0, data: Data()) == nil)
    }
}
