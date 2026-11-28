import AppKit
import SwiftUI

struct SelectionCanvas: View {
    let image: NSImage
    let selection: CGRect?
    let onChange: (CGRect?) -> Void

    @State private var dragMode: SelectionDragMode?
    @State private var dragStart: CGRect?
    @State private var dragOrigin: CGPoint = .zero

    var body: some View {
        GeometryReader { proxy in
            let fit = ScanGeometry.fit(imageSize: image.size, in: proxy.size)
            ZStack(alignment: .topLeading) {
                Image(nsImage: image)
                    .resizable()
                    .frame(width: fit.width, height: fit.height)
                    .shadow(radius: 3)
                if let selection {
                    overlay(selection, in: fit)
                }
            }
            .frame(width: fit.width, height: fit.height)
            .contentShape(Rectangle())
            .gesture(drag(in: fit))
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            .accessibilityLabel(Text(verbatim: ScanText.string(.previewSelection)))
        }
    }

    private func overlay(_ selection: CGRect, in size: CGSize) -> some View {
        let frame = CGRect(x: selection.minX * size.width, y: selection.minY * size.height,
                           width: selection.width * size.width, height: selection.height * size.height)
        return ZStack(alignment: .topLeading) {
            Path { path in
                path.addRect(CGRect(origin: .zero, size: size))
                path.addRect(frame)
            }
            .fill(Color.black.opacity(0.35), style: FillStyle(eoFill: true))
            Rectangle()
                .strokeBorder(Color.accentColor, lineWidth: 2)
                .frame(width: frame.width, height: frame.height)
                .offset(x: frame.minX, y: frame.minY)
            ForEach(Array(handlePoints(frame).enumerated()), id: \.offset) { _, point in
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().stroke(Color.accentColor, lineWidth: 2))
                    .frame(width: 10, height: 10)
                    .position(point)
            }
        }
        .allowsHitTesting(false)
    }

    private func handlePoints(_ f: CGRect) -> [CGPoint] {
        [
            CGPoint(x: f.minX, y: f.minY), CGPoint(x: f.midX, y: f.minY), CGPoint(x: f.maxX, y: f.minY),
            CGPoint(x: f.minX, y: f.midY), CGPoint(x: f.maxX, y: f.midY),
            CGPoint(x: f.minX, y: f.maxY), CGPoint(x: f.midX, y: f.maxY), CGPoint(x: f.maxX, y: f.maxY),
        ]
    }

    private func drag(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard size.width > 0, size.height > 0 else { return }
                let point = CGPoint(x: value.location.x / size.width, y: value.location.y / size.height)
                if dragMode == nil {
                    let origin = CGPoint(x: value.startLocation.x / size.width, y: value.startLocation.y / size.height)
                    dragOrigin = origin
                    dragStart = selection
                    dragMode = ScanGeometry.hit(point: origin, selection: selection,
                                                toleranceX: 10 / size.width, toleranceY: 10 / size.height)
                }
                guard let mode = dragMode else { return }
                if mode == .create {
                    let moved = abs(point.x - dragOrigin.x) > 0.005 || abs(point.y - dragOrigin.y) > 0.005
                    guard moved else { return }
                }
                onChange(ScanGeometry.apply(mode: mode, start: dragStart, from: dragOrigin, to: point))
            }
            .onEnded { value in
                let moved = abs(value.translation.width) > 3 || abs(value.translation.height) > 3
                if dragMode == .create, !moved { onChange(nil) }
                dragMode = nil
                dragStart = nil
            }
    }
}
