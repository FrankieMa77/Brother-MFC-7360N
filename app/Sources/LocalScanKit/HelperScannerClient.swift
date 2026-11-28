import Foundation
import MFCCore

public final class HelperScannerClient: ScannerClient {
    public struct Configuration: Sendable {
        public var helperURL: URL
        public var saneConfigDirectory: URL?
        public var silenceTimeout: TimeInterval
        public var killGrace: TimeInterval

        public init(
            helperURL: URL,
            saneConfigDirectory: URL? = nil,
            silenceTimeout: TimeInterval = 60,
            killGrace: TimeInterval = 5
        ) {
            self.helperURL = helperURL
            self.saneConfigDirectory = saneConfigDirectory
            self.silenceTimeout = silenceTimeout
            self.killGrace = killGrace
        }
    }

    private let configuration: Configuration
    private let active = LockedValue<HelperJob?>(nil)
    private let scanArgumentsOverride: [String]?
    private let maxArea = LockedValue<(width: Double, height: Double)?>(nil)

    public convenience init(configuration: Configuration) {
        self.init(configuration: configuration, scanArgumentsOverride: nil)
    }

    init(configuration: Configuration, scanArgumentsOverride: [String]?) {
        self.configuration = configuration
        self.scanArgumentsOverride = scanArgumentsOverride
    }

    public func cancel() {
        let job = active.withLock { $0 }
        job?.terminate()
    }

    public func capabilities() async throws -> ScannerCapabilities {
        guard let job = begin() else { throw ScanFailure.busy }
        defer { end(job) }
        let collector = ProbeCollector()
        let outcome = await HelperProcess.run(launch(["probe"]), job: job) { collector.append($0) }
        if let failure = failure(for: outcome) { throw failure }
        guard let result = ProbeParser.capabilities(from: collector.data) else {
            throw HelperExit.protocolViolation
        }
        if let area = ProbeParser.maxAreaMm(from: collector.data) { maxArea.withLock { $0 = area } }
        return result
    }

    public func status() async throws -> ScannerStatus {
        if active.withLock({ $0 != nil }) {
            return ScannerStatus(state: .processing)
        }
        _ = try await capabilities()
        return ScannerStatus(state: .idle)
    }

    public func scan(_ request: ScanRequest) -> AsyncThrowingStream<ScanEvent, Error> {
        AsyncThrowingStream { continuation in
            guard let job = begin() else {
                continuation.finish(throwing: ScanFailure.busy)
                return
            }
            let helperURL = configuration.helperURL
            Task.detached { [self] in
                let decoder = ScanDecoder(continuation: continuation)
                continuation.yield(.started(jobURL: helperURL))
                if scanArgumentsOverride == nil, request.region != nil, maxArea.withLock({ $0 }) == nil {
                    let collector = ProbeCollector()
                    let probeOutcome = await HelperProcess.run(self.launch(["probe"]), job: job) { collector.append($0) }
                    if let area = ProbeParser.maxAreaMm(from: collector.data), probeOutcome == .exited(0) {
                        maxArea.withLock { $0 = area }
                    }
                }
                let launch = self.launch(scanArgumentsOverride ?? Self.arguments(for: request, maxAreaMm: maxArea.withLock { $0 }))
                let outcome = await HelperProcess.run(launch, job: job) { decoder.consume($0) }
                var thrown = failure(for: outcome, decoder: decoder)
                if thrown == nil {
                    if decoder.complete() {
                        continuation.yield(.finished(pages: decoder.pageCount))
                    } else {
                        thrown = HelperExit.protocolViolation
                    }
                }
                end(job)
                continuation.finish(throwing: thrown)
            }
            continuation.onTermination = { reason in
                if case .cancelled = reason { job.terminate() }
            }
        }
    }

    static func areaArgument(_ region: ScanRegion, maxAreaMm: (width: Double, height: Double)?) -> String {
        let scale = 25.4 / 300.0
        var x = Double(max(0, region.x)) * scale
        var y = Double(max(0, region.y)) * scale
        var width = Double(max(0, region.width)) * scale
        var height = Double(max(0, region.height)) * scale
        if let limit = maxAreaMm {
            x = min(x, limit.width)
            y = min(y, limit.height)
            width = min(width, limit.width - x)
            height = min(height, limit.height - y)
        }
        return String(format: "%.2f,%.2f,%.2f,%.2f", x, y, width, height)
    }

    static func arguments(for request: ScanRequest, maxAreaMm: (width: Double, height: Double)? = nil) -> [String] {
        var result = [
            "scan",
            "--source", request.source == .feeder ? "adf" : "flatbed",
            "--mode", request.color.rawValue,
            "--resolution", String(request.resolution),
        ]
        if let region = request.region {
            result += ["--area", Self.areaArgument(region, maxAreaMm: maxAreaMm)]
        }
        return result
    }

    private func launch(_ arguments: [String]) -> HelperLaunch {
        var environment = ProcessInfo.processInfo.environment
        if let directory = configuration.saneConfigDirectory {
            environment["SANE_CONFIG_DIR"] = directory.path
        }
        return HelperLaunch(
            executable: configuration.helperURL,
            arguments: arguments,
            environment: environment,
            silenceTimeout: configuration.silenceTimeout
        )
    }

    private func begin() -> HelperJob? {
        active.withLock { current in
            guard current == nil else { return nil }
            let job = HelperJob(killGrace: configuration.killGrace)
            current = job
            return job
        }
    }

    private func end(_ job: HelperJob) {
        active.withLock { current in
            if current === job { current = nil }
        }
    }

    private func failure(for outcome: HelperOutcome, decoder: ScanDecoder? = nil) -> ScanFailure? {
        switch outcome {
        case .launchFailed: return .unreachable
        case .timedOut: return HelperExit.silenceTimeout
        case .aborted: return HelperExit.protocolViolation
        case .signaled(let value): return HelperExit.signalFailure(value)
        case .exited(let code):
            if let decoder, decoder.failed { return HelperExit.protocolViolation }
            return HelperExit.failure(for: code)
        }
    }
}

private final class ProbeCollector: @unchecked Sendable {
    static let limit = 1024 * 1024
    private let storage = LockedValue(Data())

    var data: Data { storage.withLock { $0 } }

    func append(_ chunk: Data) -> Bool {
        storage.withLock { value in
            value.append(chunk)
            return value.count <= Self.limit
        }
    }
}

private final class ScanDecoder: @unchecked Sendable {
    private var parser = FrameParser()
    private let continuation: AsyncThrowingStream<ScanEvent, Error>.Continuation
    private(set) var failed = false

    init(continuation: AsyncThrowingStream<ScanEvent, Error>.Continuation) {
        self.continuation = continuation
    }

    var pageCount: Int { parser.pages }

    func consume(_ chunk: Data) -> Bool {
        let frames: [StreamFrame]
        do {
            frames = try parser.feed(chunk)
        } catch {
            failed = true
            return false
        }
        for frame in frames {
            switch frame {
            case .progress(let page, let bytes):
                continuation.yield(.receiving(page: page, bytes: bytes))
            case .page(let index, let header, let lines, let data):
                guard let png = RasterConverter.png(header: header, lines: lines, data: data) else {
                    failed = true
                    return false
                }
                continuation.yield(.page(index: index, data: png))
            case .finished:
                break
            }
        }
        return true
    }

    func complete() -> Bool {
        (try? parser.finish()) != nil
    }
}

public enum LocalScanKit {
    public static let helperName = "mfc7360n-scan"
}
