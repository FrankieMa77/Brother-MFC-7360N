import Foundation

struct PageHeader: Equatable, Sendable {
    var width: Int
    var bits: Int
    var channels: Int
    var dpi: Int

    var rowBytes: Int { (width * bits * channels + 7) / 8 }
}

enum StreamFrame: Equatable, Sendable {
    case progress(page: Int, bytes: Int)
    case page(index: Int, header: PageHeader, lines: Int, data: Data)
    case finished(pages: Int)
}

struct StreamProtocolError: Error, Equatable, Sendable {
    var reason: String
}

struct FrameParser: Sendable {
    static let maxHeaderLength = 64
    static let maxChunkLength = 64 * 1024 * 1024
    static let maxPageBytes = 1024 * 1024 * 1024
    static let maxWidth = 100_000

    private enum Mode {
        case header
        case payload(remaining: Int)
        case done
    }

    private var mode = Mode.header
    private var buffer = Data()
    private var current: PageHeader?
    private var pageData = Data()
    private var pagesCompleted = 0

    var isFinished: Bool {
        if case .done = mode { return true }
        return false
    }

    var pages: Int { pagesCompleted }

    mutating func feed(_ chunk: Data) throws -> [StreamFrame] {
        var frames: [StreamFrame] = []
        var input = chunk
        while !input.isEmpty {
            switch mode {
            case .done:
                throw StreamProtocolError(reason: "data after end of stream")
            case .header:
                guard let newline = input.firstIndex(of: 0x0A) else {
                    buffer.append(input)
                    if buffer.count > Self.maxHeaderLength {
                        throw StreamProtocolError(reason: "header too long")
                    }
                    input = Data()
                    continue
                }
                buffer.append(input[input.startIndex..<newline])
                input = Data(input[input.index(after: newline)...])
                if buffer.count > Self.maxHeaderLength {
                    throw StreamProtocolError(reason: "header too long")
                }
                let line = buffer
                buffer = Data()
                if let frame = try handleHeader(line) {
                    frames.append(frame)
                }
            case .payload(let remaining):
                let take = min(remaining, input.count)
                pageData.append(input.prefix(take))
                input = Data(input.dropFirst(take))
                if take == remaining {
                    mode = .header
                } else {
                    mode = .payload(remaining: remaining - take)
                }
                frames.append(.progress(page: pagesCompleted, bytes: pageData.count))
            }
        }
        return frames
    }

    func finish() throws {
        guard isFinished else {
            throw StreamProtocolError(reason: "stream ended before final frame")
        }
    }

    private mutating func handleHeader(_ line: Data) throws -> StreamFrame? {
        guard let text = String(data: line, encoding: .utf8) else {
            throw StreamProtocolError(reason: "header is not text")
        }
        let parts = text.split(separator: " ", omittingEmptySubsequences: false)
        guard let tag = parts.first, tag.count == 1 else {
            throw StreamProtocolError(reason: "unknown frame")
        }
        let numbers = try parts.dropFirst().map { part -> Int in
            guard let value = Int(part), value >= 0 else {
                throw StreamProtocolError(reason: "bad number")
            }
            return value
        }
        switch tag {
        case "P": return try startPage(numbers)
        case "D": return try startChunk(numbers)
        case "E": return try endPage(numbers)
        case "F": return try endStream(numbers)
        default: throw StreamProtocolError(reason: "unknown frame")
        }
    }

    private mutating func startPage(_ numbers: [Int]) throws -> StreamFrame? {
        guard current == nil else { throw StreamProtocolError(reason: "page inside page") }
        guard numbers.count == 4 else { throw StreamProtocolError(reason: "bad page header") }
        let header = PageHeader(width: numbers[0], bits: numbers[1], channels: numbers[2], dpi: numbers[3])
        guard header.width > 0, header.width <= Self.maxWidth, header.dpi > 0 else {
            throw StreamProtocolError(reason: "bad page geometry")
        }
        let supported = (header.bits == 1 && header.channels == 1)
            || (header.bits == 8 && (header.channels == 1 || header.channels == 3))
        guard supported else { throw StreamProtocolError(reason: "unsupported sample format") }
        current = header
        pageData = Data()
        return nil
    }

    private mutating func startChunk(_ numbers: [Int]) throws -> StreamFrame? {
        guard current != nil else { throw StreamProtocolError(reason: "data outside page") }
        guard numbers.count == 1 else { throw StreamProtocolError(reason: "bad data header") }
        let length = numbers[0]
        guard length <= Self.maxChunkLength, pageData.count + length <= Self.maxPageBytes else {
            throw StreamProtocolError(reason: "oversized data")
        }
        if length > 0 {
            mode = .payload(remaining: length)
        }
        return nil
    }

    private mutating func endPage(_ numbers: [Int]) throws -> StreamFrame? {
        guard let header = current else { throw StreamProtocolError(reason: "end without page") }
        guard numbers.count == 1, numbers[0] > 0 else { throw StreamProtocolError(reason: "bad end header") }
        let lines = numbers[0]
        guard pageData.count == lines * header.rowBytes else {
            throw StreamProtocolError(reason: "page size mismatch")
        }
        let frame = StreamFrame.page(index: pagesCompleted, header: header, lines: lines, data: pageData)
        pagesCompleted += 1
        current = nil
        pageData = Data()
        return frame
    }

    private mutating func endStream(_ numbers: [Int]) throws -> StreamFrame? {
        guard current == nil else { throw StreamProtocolError(reason: "stream ended inside page") }
        guard numbers.count == 1, numbers[0] == pagesCompleted else {
            throw StreamProtocolError(reason: "page count mismatch")
        }
        mode = .done
        return .finished(pages: pagesCompleted)
    }
}
