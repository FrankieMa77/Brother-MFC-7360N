import CoreGraphics
import MFCCore
import Testing
@testable import ScanFeature

@Suite struct GeometryTests {
    let bed = FakeScanner.defaultSource

    @Test func leftHalfMapsToHalfBedWidth() {
        let region = ScanGeometry.region(for: CGRect(x: 0, y: 0, width: 0.5, height: 1), in: bed)
        #expect(abs(region.width - 1234) <= 2)
        #expect(region.x == 0)
        #expect(region.height == 3425)
    }

    @Test func regionNeverExceedsCapabilities() {
        let rects = [
            CGRect(x: -0.5, y: -0.5, width: 3, height: 3),
            CGRect(x: 0.9, y: 0.9, width: 0.5, height: 0.5),
            CGRect(x: 0.999, y: 0.999, width: 0.0001, height: 0.0001),
            CGRect(x: 0.3, y: 0.2, width: -0.2, height: -0.1),
            CGRect(x: 5, y: 5, width: 1, height: 1),
        ]
        for rect in rects {
            let region = ScanGeometry.region(for: rect, in: bed)
            #expect(region.x >= 0 && region.y >= 0)
            #expect(region.width >= 1 && region.height >= 1)
            #expect(region.x + region.width <= bed.maxWidth)
            #expect(region.y + region.height <= bed.maxHeight)
        }
    }

    @Test func minimumSizeIsHonored() {
        var capabilities = bed
        capabilities.minWidth = 100
        capabilities.minHeight = 100
        let region = ScanGeometry.region(for: CGRect(x: 0.99, y: 0.99, width: 0.01, height: 0.01), in: capabilities)
        #expect(region.width >= 100 && region.height >= 100)
        #expect(region.x + region.width <= bed.maxWidth)
    }

    @Test func millimetersRoundWholeUnits() {
        #expect(ScanGeometry.millimeters(1531) == 130)
        #expect(ScanGeometry.millimeters(1883) == 159)
        #expect(ScanGeometry.millimeters(2480) == 210)
        #expect(ScanGeometry.millimeters(3508) == 297)
    }

    @Test func selectionRoundTrip() {
        let region = ScanRegion(x: 100, y: 200, width: 1000, height: 2000)
        let rect = ScanGeometry.selection(for: region, in: bed)
        let back = ScanGeometry.region(for: rect, in: bed)
        #expect(abs(back.x - 100) <= 1 && abs(back.width - 1000) <= 1)
        #expect(abs(back.y - 200) <= 1 && abs(back.height - 2000) <= 1)
    }

    @Test func createMoveResize() {
        let created = ScanGeometry.apply(mode: .create, start: nil, from: CGPoint(x: 0.2, y: 0.2), to: CGPoint(x: 0.6, y: 0.5))
        #expect(abs((created?.width ?? 0) - 0.4) < 1e-9 && abs((created?.height ?? 0) - 0.3) < 1e-9 && created?.minX == 0.2)
        let tiny = ScanGeometry.apply(mode: .create, start: nil, from: CGPoint(x: 0.2, y: 0.2), to: CGPoint(x: 0.201, y: 0.5))
        #expect(tiny == nil)
        let start = CGRect(x: 0.2, y: 0.2, width: 0.4, height: 0.3)
        let moved = ScanGeometry.apply(mode: .move, start: start, from: CGPoint(x: 0.3, y: 0.3), to: CGPoint(x: 0.9, y: 0.3))
        #expect(moved?.maxX == 1)
        #expect(abs((moved?.width ?? 0) - 0.4) < 1e-9)
        let resized = ScanGeometry.apply(mode: .resize(.bottomRight), start: start, from: CGPoint(x: 0.6, y: 0.5), to: CGPoint(x: 2, y: 0.8))
        #expect(resized?.maxX == 1)
        #expect(resized?.maxY == 0.8)
        #expect(resized?.minX == 0.2)
        let inverted = ScanGeometry.apply(mode: .resize(.left), start: start, from: CGPoint(x: 0.2, y: 0.3), to: CGPoint(x: 0.9, y: 0.3))
        #expect((inverted?.width ?? 0) >= ScanGeometry.minimumSelection)
    }

    @Test func hitTesting() {
        let rect = CGRect(x: 0.2, y: 0.2, width: 0.4, height: 0.3)
        #expect(ScanGeometry.hit(point: CGPoint(x: 0.2, y: 0.2), selection: rect, toleranceX: 0.02, toleranceY: 0.02) == .resize(.topLeft))
        #expect(ScanGeometry.hit(point: CGPoint(x: 0.6, y: 0.35), selection: rect, toleranceX: 0.02, toleranceY: 0.02) == .resize(.right))
        #expect(ScanGeometry.hit(point: CGPoint(x: 0.4, y: 0.35), selection: rect, toleranceX: 0.02, toleranceY: 0.02) == .move)
        #expect(ScanGeometry.hit(point: CGPoint(x: 0.9, y: 0.9), selection: rect, toleranceX: 0.02, toleranceY: 0.02) == .create)
        #expect(ScanGeometry.hit(point: CGPoint(x: 0.4, y: 0.4), selection: nil, toleranceX: 0.02, toleranceY: 0.02) == .create)
    }
}
