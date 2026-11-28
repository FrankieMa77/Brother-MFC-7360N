import CoreGraphics
import CoreText
import Foundation

enum TestPage {
    static let pageWidth: CGFloat = 595
    static let pageHeight: CGFloat = 842

    static func makePDF(title: String, generatedAt: Date, machine: String) -> Data? {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data) else { return nil }
        var mediaBox = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { return nil }

        func drawText(_ text: String, x: CGFloat, y: CGFloat, size: CGFloat, bold: Bool = false) {
            let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
            ]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
            ctx.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(line, ctx)
        }

        ctx.beginPDFPage(nil)
        ctx.setStrokeColor(gray: 0, alpha: 1)
        ctx.setLineWidth(1)
        ctx.stroke(mediaBox.insetBy(dx: 18, dy: 18))
        for (x, y) in [(18.0, 18.0), (577.0, 18.0), (18.0, 824.0), (577.0, 824.0)] {
            ctx.move(to: CGPoint(x: x - 10, y: y))
            ctx.addLine(to: CGPoint(x: x + 10, y: y))
            ctx.move(to: CGPoint(x: x, y: y - 10))
            ctx.addLine(to: CGPoint(x: x, y: y + 10))
        }
        ctx.strokePath()

        let stamp = ISO8601DateFormatter().string(from: generatedAt)
        drawText(title, x: 50, y: 780, size: 22, bold: true)
        drawText("Generated \(stamp) on \(machine)", x: 50, y: 755, size: 11)
        drawText("Pangram: The quick brown fox jumps over the lazy dog 0123456789", x: 50, y: 720, size: 12)
        drawText("Кириллица: Съешь же ещё этих мягких французских булок, да выпей чаю.", x: 50, y: 700, size: 12)
        drawText("Polski: Zażółć gęślą jaźń. Deutsch: Größenmaßstäbe für Übungsräume.", x: 50, y: 680, size: 12)
        for (index, size) in [6.0, 8.0, 10.0, 14.0, 18.0].enumerated() {
            drawText("Size \(Int(size)) pt: Hamburgefonstiv", x: 50, y: 640 - CGFloat(index) * 24, size: size)
        }

        drawText("Gray ramp 0% to 100%", x: 50, y: 500, size: 11, bold: true)
        for step in 0...20 {
            ctx.setFillColor(gray: 1 - CGFloat(step) / 20, alpha: 1)
            ctx.fill(CGRect(x: 50 + CGFloat(step) * 23.5, y: 455, width: 23.5, height: 35))
        }
        ctx.setStrokeColor(gray: 0, alpha: 1)
        ctx.stroke(CGRect(x: 50, y: 455, width: 23.5 * 21, height: 35))

        drawText("Line widths 0.25 / 0.5 / 1 / 2 / 4 pt", x: 50, y: 420, size: 11, bold: true)
        for (index, width) in [0.25, 0.5, 1.0, 2.0, 4.0].enumerated() {
            ctx.setLineWidth(width)
            ctx.move(to: CGPoint(x: 50, y: 400 - CGFloat(index) * 14))
            ctx.addLine(to: CGPoint(x: 545, y: 400 - CGFloat(index) * 14))
            ctx.strokePath()
        }

        drawText("Fine pattern (alternating 1 pt bars)", x: 50, y: 320, size: 11, bold: true)
        ctx.setFillColor(gray: 0, alpha: 1)
        for offset in stride(from: 0, to: 240, by: 2) {
            ctx.fill(CGRect(x: 50 + CGFloat(offset), y: 260, width: 1, height: 50))
        }
        for offset in stride(from: 0, to: 50, by: 2) {
            ctx.fill(CGRect(x: 305, y: 260 + CGFloat(offset), width: 240, height: 1))
        }

        drawText("Solid black block", x: 50, y: 225, size: 11, bold: true)
        ctx.fill(CGRect(x: 50, y: 120, width: 200, height: 95))
        ctx.setLineWidth(1)
        ctx.strokeEllipse(in: CGRect(x: 305, y: 120, width: 240, height: 95))

        drawText("Corner marks sit 1/4 inch (18 pt) from each paper edge.", x: 50, y: 80, size: 10)
        ctx.endPDFPage()
        ctx.closePDF()
        return data as Data
    }
}
