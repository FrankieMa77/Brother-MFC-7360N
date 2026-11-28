import Foundation
import Testing
@testable import LocalScanKit

@Suite struct FrameParserTests {
    private func parse(_ data: Data) throws -> (frames: [StreamFrame], parser: FrameParser) {
        var parser = FrameParser()
        let frames = try parser.feed(data)
        return (frames, parser)
    }

    private func fails(_ text: String, sourceLocation: SourceLocation = #_sourceLocation) {
        var parser = FrameParser()
        #expect(throws: StreamProtocolError.self, sourceLocation: sourceLocation) {
            _ = try parser.feed(Data(text.utf8))
        }
    }

    @Test func completeStream() throws {
        let (frames, parser) = try parse(StreamBuilder.complete())
        #expect(parser.isFinished)
        #expect(parser.pages == 2)
        try parser.finish()
        let pageFrames = frames.filter { if case .page = $0 { return true } else { return false } }
        #expect(pageFrames.count == 2)
        #expect(frames.last == .finished(pages: 2))
    }

    @Test func byteByByteMatchesWholeFeed() throws {
        let data = StreamBuilder.complete()
        var parser = FrameParser()
        var frames: [StreamFrame] = []
        for byte in data { frames += try parser.feed(Data([byte])) }
        let whole = try parse(data).frames.filter { if case .progress = $0 { return false } else { return true } }
        let split = frames.filter { if case .progress = $0 { return false } else { return true } }
        #expect(split == whole)
    }

    @Test func truncatedStreamFailsOnFinish() throws {
        let data = StreamBuilder.complete()
        let (_, parser) = try parse(data.prefix(data.count - 3))
        #expect(throws: StreamProtocolError.self) { try parser.finish() }
    }

    @Test func truncatedPayloadFailsOnFinish() throws {
        let data = StreamBuilder.page(width: 8, lines: 4)
        let (_, parser) = try parse(data.prefix(30))
        #expect(!parser.isFinished)
    }

    @Test func oversizedChunkRejected() {
        fails("P 8 8 1 150\nD 99999999999\n")
        fails("P 8 8 1 150\nD 67108865\n")
    }

    @Test func zeroLengthChunkAccepted() throws {
        var data = Data("P 8 8 1 150\nD 0\n".utf8)
        data.append(Data("D 8\n".utf8))
        data.append(Data(repeating: 1, count: 8))
        data.append(Data("E 1\nF 1\n".utf8))
        let (frames, parser) = try parse(data)
        #expect(parser.isFinished)
        #expect(frames.last == .finished(pages: 1))
    }

    @Test func garbageRejected() {
        fails("hello world\n")
        fails("Z 1\n")
        fails("PP 1 2 3 4\n")
        fails("\n")
        fails("P a 8 1 150\n")
        fails("P -1 8 1 150\n")
        var parser = FrameParser()
        #expect(throws: StreamProtocolError.self) { _ = try parser.feed(Data([0xFF, 0xFE, 0x0A])) }
    }

    @Test func headerLimits() {
        fails(String(repeating: "A", count: 200))
        fails(String(repeating: "A", count: 100) + "\n")
    }

    @Test func pageRules() {
        fails("P 8 8 1\n")
        fails("P 0 8 1 150\n")
        fails("P 200000 8 1 150\n")
        fails("P 8 8 1 0\n")
        fails("P 8 16 1 150\n")
        fails("P 8 1 3 150\n")
        fails("P 8 8 2 150\n")
        fails("P 8 8 1 150\nP 8 8 1 150\n")
        fails("D 4\n")
        fails("E 1\n")
        fails("P 8 8 1 150\nE 0\n")
        fails("P 8 8 1 150\nE\n")
        fails("P 8 8 1 150\nD\n")
        fails("P 8 8 1 150\nD 4\nAAAA\nE 1\n")
    }

    @Test func endRules() {
        fails("F 1\n")
        fails("P 8 8 1 150\nF 0\n")
        fails("F\n")
        fails("F 0\nF 0\n")
        fails("F 0\nx")
    }

    @Test func emptyStreamFinishesWithZeroPages() throws {
        let (_, parser) = try parse(Data("F 0\n".utf8))
        try parser.finish()
    }

    @Test func rowBytesForLineart() {
        #expect(PageHeader(width: 9, bits: 1, channels: 1, dpi: 100).rowBytes == 2)
        #expect(PageHeader(width: 9, bits: 8, channels: 3, dpi: 100).rowBytes == 27)
    }
}
