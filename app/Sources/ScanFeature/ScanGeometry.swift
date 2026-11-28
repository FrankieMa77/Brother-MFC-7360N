import CoreGraphics
import Foundation
import MFCCore

enum SelectionHandle: Equatable {
    case topLeft, top, topRight, left, right, bottomLeft, bottom, bottomRight
}

enum SelectionDragMode: Equatable {
    case create
    case move
    case resize(SelectionHandle)
}

enum ScanGeometry {
    static let minimumSelection: CGFloat = 0.02

    static func region(for selection: CGRect, in capabilities: SourceCapabilities) -> ScanRegion {
        let maxWidth = max(capabilities.maxWidth, 1)
        let maxHeight = max(capabilities.maxHeight, 1)
        let unit = selection.standardized.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        let valid = unit.isNull || unit.isEmpty ? CGRect(x: 0, y: 0, width: 1, height: 1) : unit
        let left = Int((valid.minX * Double(maxWidth)).rounded())
        let top = Int((valid.minY * Double(maxHeight)).rounded())
        let right = Int((valid.maxX * Double(maxWidth)).rounded())
        let bottom = Int((valid.maxY * Double(maxHeight)).rounded())
        let width = min(max(right - left, max(capabilities.minWidth, 1)), maxWidth)
        let height = min(max(bottom - top, max(capabilities.minHeight, 1)), maxHeight)
        let x = min(max(left, 0), maxWidth - width)
        let y = min(max(top, 0), maxHeight - height)
        return ScanRegion(x: x, y: y, width: width, height: height)
    }

    static func millimeters(_ units: Int) -> Int {
        Int((Double(units) * 25.4 / 300).rounded())
    }

    static func selection(for region: ScanRegion, in capabilities: SourceCapabilities) -> CGRect {
        let maxWidth = Double(max(capabilities.maxWidth, 1))
        let maxHeight = Double(max(capabilities.maxHeight, 1))
        return CGRect(x: Double(region.x) / maxWidth, y: Double(region.y) / maxHeight,
                      width: Double(region.width) / maxWidth, height: Double(region.height) / maxHeight)
    }

    static func fit(imageSize: CGSize, in container: CGSize) -> CGSize {
        guard imageSize.width > 0, imageSize.height > 0, container.width > 0, container.height > 0 else {
            return .zero
        }
        let scale = min(container.width / imageSize.width, container.height / imageSize.height)
        return CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
    }

    static func hit(point: CGPoint, selection: CGRect?, toleranceX: CGFloat, toleranceY: CGFloat) -> SelectionDragMode {
        guard let rect = selection else { return .create }
        let nearLeft = abs(point.x - rect.minX) <= toleranceX
        let nearRight = abs(point.x - rect.maxX) <= toleranceX
        let nearTop = abs(point.y - rect.minY) <= toleranceY
        let nearBottom = abs(point.y - rect.maxY) <= toleranceY
        let withinX = point.x >= rect.minX - toleranceX && point.x <= rect.maxX + toleranceX
        let withinY = point.y >= rect.minY - toleranceY && point.y <= rect.maxY + toleranceY
        guard withinX, withinY else { return .create }
        switch (nearLeft, nearRight, nearTop, nearBottom) {
        case (true, _, true, _): return .resize(.topLeft)
        case (_, true, true, _): return .resize(.topRight)
        case (true, _, _, true): return .resize(.bottomLeft)
        case (_, true, _, true): return .resize(.bottomRight)
        case (true, _, _, _): return .resize(.left)
        case (_, true, _, _): return .resize(.right)
        case (_, _, true, _): return .resize(.top)
        case (_, _, _, true): return .resize(.bottom)
        default: break
        }
        return rect.contains(point) ? .move : .create
    }

    static func apply(mode: SelectionDragMode, start: CGRect?, from origin: CGPoint, to point: CGPoint) -> CGRect? {
        let minimum = minimumSelection
        let current = CGPoint(x: min(max(point.x, 0), 1), y: min(max(point.y, 0), 1))
        let begin = CGPoint(x: min(max(origin.x, 0), 1), y: min(max(origin.y, 0), 1))
        switch mode {
        case .create:
            let rect = CGRect(x: min(begin.x, current.x), y: min(begin.y, current.y),
                              width: abs(current.x - begin.x), height: abs(current.y - begin.y))
            return rect.width < minimum || rect.height < minimum ? nil : rect
        case .move:
            guard let start else { return nil }
            let dx = point.x - origin.x
            let dy = point.y - origin.y
            let x = min(max(start.minX + dx, 0), 1 - start.width)
            let y = min(max(start.minY + dy, 0), 1 - start.height)
            return CGRect(x: x, y: y, width: start.width, height: start.height)
        case .resize(let handle):
            guard let start else { return nil }
            var left = start.minX, right = start.maxX, top = start.minY, bottom = start.maxY
            switch handle {
            case .topLeft, .left, .bottomLeft: left = min(max(current.x, 0), right - minimum)
            case .topRight, .right, .bottomRight: right = max(min(current.x, 1), left + minimum)
            default: break
            }
            switch handle {
            case .topLeft, .top, .topRight: top = min(max(current.y, 0), bottom - minimum)
            case .bottomLeft, .bottom, .bottomRight: bottom = max(min(current.y, 1), top + minimum)
            default: break
            }
            return CGRect(x: left, y: top, width: right - left, height: bottom - top)
        }
    }
}
