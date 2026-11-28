import CoreGraphics
import CoreText
import Foundation
import MFCCore
import Vision

public struct RecognizedLine: Sendable, Equatable {
    public var text: String
    public var box: CGRect

    public init(text: String, box: CGRect) {
        self.text = text
        self.box = box
    }

    func attributed(font: CTFont) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
        ]))
    }
}

public struct TextRecognizer: Sendable {
    public let languages: [String]

    public init(languages: [String] = DocumentOptions.defaultLanguages) {
        self.languages = languages
    }

    public func recognize(_ image: CGImage) throws -> [RecognizedLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let supported = Set((try? request.supportedRecognitionLanguages()) ?? [])
        let usable = languages.filter { supported.contains($0) }
        if !usable.isEmpty { request.recognitionLanguages = usable }
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let text = observation.topCandidates(1).first?.string, !text.isEmpty else { return nil }
            return RecognizedLine(text: text, box: observation.boundingBox)
        }
    }

    public func recognize(_ data: Data) throws -> [RecognizedLine] {
        try recognize(ImageCodec.decode(data).image)
    }

    static func drawInvisibleText(_ lines: [RecognizedLine], in context: CGContext, size: CGSize) {
        context.saveGState()
        context.setTextDrawingMode(.invisible)
        context.setFillColor(gray: 0, alpha: 1)
        for line in lines {
            let rect = CGRect(x: line.box.minX * size.width, y: line.box.minY * size.height,
                              width: line.box.width * size.width, height: line.box.height * size.height)
            guard rect.width > 0, rect.height > 0 else { continue }
            let probe = CTFontCreateWithName("Helvetica" as CFString, 100, nil)
            let probeBounds = CTLineGetBoundsWithOptions(line.attributed(font: probe), [])
            guard probeBounds.width > 0 else { continue }
            let fontSize = 100 * rect.width / probeBounds.width
            let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
            let ctLine = line.attributed(font: font)
            let bounds = CTLineGetBoundsWithOptions(ctLine, [])
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: rect.minX - bounds.minX, y: rect.midY - bounds.midY)
            CTLineDraw(ctLine, context)
        }
        context.restoreGState()
    }
}
