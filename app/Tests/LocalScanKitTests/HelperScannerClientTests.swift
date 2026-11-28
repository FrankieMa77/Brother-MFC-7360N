import Foundation
import Testing
import MFCCore
@testable import LocalScanKit

@Suite struct HelperScannerClientTests {
    @Test func helperNameIsStable() {
        #expect(LocalScanKit.helperName == "mfc7360n-scan")
    }

    @Test func completeStreamYieldsPagesAndFinish() async throws {
        let sandbox = try Sandbox()
        let result = await collect(sandbox.client().scan(defaultRequest))
        #expect(result.failure == nil)
        #expect(result.pages.count == 2)
        #expect(result.finishedPages == 2)
        guard case .started(let url) = result.events.first else { Issue.record("no start"); return }
        #expect(url == sandbox.helper)
        var indices: [Int] = []
        for event in result.events { if case .page(let index, _) = event { indices.append(index) } }
        #expect(indices == [0, 1])
        let receiving = result.events.contains { if case .receiving = $0 { return true } else { return false } }
        #expect(receiving)
        let image = try #require(decode(result.pages[0]))
        #expect(image.width == 8 && image.height == 4)
    }

    @Test func colorAndLineartFramesConvert() async throws {
        var stream = StreamBuilder.page(width: 3, channels: 3, lines: 2, fill: 200)
        stream.append(StreamBuilder.page(width: 9, bits: 1, lines: 3, fill: 0xFF))
        stream.append(Data("F 2\n".utf8))
        let sandbox = try Sandbox(stream: stream)
        let result = await collect(sandbox.client().scan(defaultRequest))
        #expect(result.failure == nil)
        #expect(result.pages.count == 2)
        let color = try #require(decode(result.pages[0]))
        #expect(Array(color.pixels[0..<3]) == [200, 200, 200])
        let lineart = try #require(decode(result.pages[1]))
        #expect(lineart.width == 9 && lineart.height == 3)
        #expect(lineart.pixels[0] == 0)
    }

    @Test(arguments: [
        (10, ScanFailure.unreachable), (11, .busy), (12, .feederEmpty), (13, .jamOrCoverOpen),
        (14, .cancelled), (15, .server(status: 15)), (2, .server(status: 2)), (99, .server(status: 99)),
    ])
    func exitCodesMapToFailures(code: Int, expected: ScanFailure) async throws {
        let sandbox = try Sandbox(stream: Data(), exit: code)
        let result = await collect(sandbox.client().scan(defaultRequest))
        #expect(result.failure as? ScanFailure == expected)
    }

    @Test func partialPagesPrecedeExitFailure() async throws {
        var stream = StreamBuilder.page(width: 8, lines: 4)
        stream.append(Data("F 1\n".utf8))
        let sandbox = try Sandbox(stream: stream, exit: 12)
        let result = await collect(sandbox.client().scan(defaultRequest))
        #expect(result.pages.count == 1)
        #expect(result.failure as? ScanFailure == .feederEmpty)
    }

    @Test func malformedStreamsAreProtocolFailures() async throws {
        let complete = StreamBuilder.complete()
        let streams: [Data] = [
            complete.prefix(complete.count - 2),
            Data(),
            Data("P 8 8 1 150\nD 999999999999\n".utf8),
            Data("garbage garbage\n".utf8),
            Data([0xFF, 0x00, 0xFE]),
            Data("P 8 8 1 150\nD 0\nE 4\nF 1\n".utf8),
            complete + Data("extra\n".utf8),
        ]
        for stream in streams {
            let sandbox = try Sandbox(stream: stream)
            let result = await collect(sandbox.client().scan(defaultRequest))
            #expect(result.failure as? ScanFailure == .server(status: 500))
        }
    }

    @Test func zeroLengthDataChunkIsHarmless() async throws {
        var stream = Data("P 8 8 1 150\nD 0\nD 8\n".utf8)
        stream.append(Data(repeating: 9, count: 8))
        stream.append(Data("E 1\nF 1\n".utf8))
        let sandbox = try Sandbox(stream: stream)
        let result = await collect(sandbox.client().scan(defaultRequest))
        #expect(result.failure == nil)
        #expect(result.pages.count == 1)
    }

    @Test func missingHelperIsUnreachable() async {
        let client = HelperScannerClient(configuration: .init(helperURL: URL(fileURLWithPath: "/nonexistent/helper")))
        let result = await collect(client.scan(defaultRequest))
        #expect(result.failure as? ScanFailure == .unreachable)
        await #expect(throws: ScanFailure.unreachable) { _ = try await client.capabilities() }
    }

    @Test func crashedHelperReportsSignal() async throws {
        let sandbox = try Sandbox(mode: "crash")
        let result = await collect(sandbox.client().scan(defaultRequest))
        #expect(result.failure as? ScanFailure == .server(status: 128 + 9))
    }

    @Test func argumentsAndEnvironment() async throws {
        let sandbox = try Sandbox()
        let config = sandbox.directory.appendingPathComponent("saneconf")
        let client = sandbox.client(config: config)
        let request = ScanRequest(source: .feeder, color: .lineart, resolution: 300, region: ScanRegion(x: 1, y: 2, width: 100, height: 200))
        _ = await collect(client.scan(request))
        #expect(sandbox.read("args").trimmingCharacters(in: .whitespacesAndNewlines)
            == "scan --source adf --mode lineart --resolution 300 --area 0.08,0.17,8.47,16.93")
        #expect(sandbox.read("env").contains("SANE_CONFIG_DIR=\(config.path)"))
        _ = await collect(sandbox.client().scan(defaultRequest))
        #expect(sandbox.read("args").trimmingCharacters(in: .whitespacesAndNewlines)
            == "scan --source flatbed --mode gray --resolution 150")
    }

    @Test func secondScanIsRefusedWhileFirstRuns() async throws {
        let sandbox = try Sandbox(stream: StreamBuilder.page(width: 8, lines: 2), mode: "slow")
        let client = sandbox.client()
        let first = Task { await collect(client.scan(defaultRequest)) }
        #expect(await sandbox.waitFor("args"))
        let second = await collect(client.scan(defaultRequest))
        #expect(second.failure as? ScanFailure == .busy)
        await #expect(throws: ScanFailure.busy) { _ = try await client.capabilities() }
        #expect(try await client.status().state == .processing)
        client.cancel()
        let result = await first.value
        #expect(result.failure as? ScanFailure == .cancelled)
    }

    @Test func cancellingConsumerSendsSigterm() async throws {
        let sandbox = try Sandbox(stream: StreamBuilder.page(width: 8, lines: 2), mode: "slow")
        let client = sandbox.client()
        let task = Task { await collect(client.scan(defaultRequest)) }
        #expect(await sandbox.waitFor("args"))
        try await Task.sleep(for: .milliseconds(300))
        task.cancel()
        #expect(await sandbox.waitFor("terminated"))
        _ = await task.value
    }

    @Test func cancelWithoutJobIsNoop() throws {
        let sandbox = try Sandbox()
        sandbox.client().cancel()
    }

    @Test func stubbornHelperIsKilledAfterGrace() async throws {
        let sandbox = try Sandbox(stream: StreamBuilder.page(width: 8, lines: 2), mode: "ignoreterm")
        let client = sandbox.client(grace: 0.3)
        let task = Task { await collect(client.scan(defaultRequest)) }
        #expect(await sandbox.waitFor("args"))
        try await Task.sleep(for: .milliseconds(300))
        client.cancel()
        #expect(await sandbox.waitFor("terminated"))
        let result = await task.value
        #expect(result.failure as? ScanFailure == .server(status: 128 + 9))
    }

    @Test func silenceWatchdogKillsHelper() async throws {
        let sandbox = try Sandbox(mode: "silent")
        let result = await collect(sandbox.client(silence: 0.5).scan(defaultRequest))
        #expect(result.failure as? ScanFailure == .server(status: 408))
    }

    @Test func capabilitiesFromProbe() async throws {
        let sandbox = try Sandbox()
        let caps = try await sandbox.client().capabilities()
        #expect(caps.makeAndModel == "BROTHER MFC-7360N")
        #expect(Set(caps.sources.keys) == [.platen, .feeder])
        let platen = try #require(caps.sources[.platen])
        #expect(platen.resolutions == [100, 150, 200, 300, 600])
        #expect(platen.colors == [.color, .gray, .lineart])
        #expect(platen.maxWidth == 2469 && platen.maxHeight == 3425)
        #expect(sandbox.read("args").trimmingCharacters(in: .whitespacesAndNewlines) == "probe")
        #expect(try await sandbox.client().status().state == .idle)
    }

    @Test func probeFailuresPropagate() async throws {
        let missing = try Sandbox(exit: 10)
        await #expect(throws: ScanFailure.unreachable) { _ = try await missing.client().capabilities() }
        await #expect(throws: ScanFailure.unreachable) { _ = try await missing.client().status() }
        let bad = try Sandbox()
        try Data("not json".utf8).write(to: bad.file("probe.json"))
        await #expect(throws: ScanFailure.server(status: 500)) { _ = try await bad.client().capabilities() }
        try Data(#"{"device":"x","sources":["other"],"modes":["gray","weird"],"resolutions":[75],"maxAreaMm":{"width":1,"height":1}}"#.utf8)
            .write(to: bad.file("probe.json"))
        await #expect(throws: ScanFailure.server(status: 500)) { _ = try await bad.client().capabilities() }
        let huge = Data(repeating: 0x20, count: 1024 * 1024 + 10)
        try huge.write(to: bad.file("probe.json"))
        await #expect(throws: ScanFailure.server(status: 500)) { _ = try await bad.client().capabilities() }
    }

    @Test func probeWithGrayOnlyModes() async throws {
        let sandbox = try Sandbox()
        try Data(#"{"device":"x","sources":["flatbed"],"modes":["gray","weird"],"resolutions":[75],"maxAreaMm":{"width":10.4,"height":20.6}}"#.utf8)
            .write(to: sandbox.file("probe.json"))
        let caps = try await sandbox.client().capabilities()
        #expect(caps.sources[.feeder] == nil)
        #expect(caps.sources[.platen]?.colors == [.gray])
        #expect(caps.sources[.platen]?.maxHeight == 243)
    }

    @Test func realHelperSelftestDrivesFullScan() async throws {
        let path = ProcessInfo.processInfo.environment["MFC_SCAN_HELPER"]
            ?? URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/native/mfc7360n-scan").path
        let helper = URL(fileURLWithPath: path)
        try #require(FileManager.default.isExecutableFile(atPath: helper.path), "scan helper binary missing: \(path)")
        let client = HelperScannerClient(
            configuration: .init(helperURL: helper),
            scanArgumentsOverride: ["selftest"]
        )
        let result = await collect(client.scan(defaultRequest))
        #expect(result.failure == nil)
        #expect(result.pages.count == 2)
        #expect(result.finishedPages == 2)
        for page in result.pages { #expect(decode(page) != nil) }
    }

    @Test func areaConversionClampsToProbeLimits() {
        let limit = (width: 209.0, height: 290.0)
        let full = ScanRegion(x: 0, y: 0, width: 2469, height: 3425)
        #expect(HelperScannerClient.areaArgument(full, maxAreaMm: limit) == "0.00,0.00,209.00,289.98")
        #expect(HelperScannerClient.areaArgument(full, maxAreaMm: nil) == "0.00,0.00,209.04,289.98")
        let mid = ScanRegion(x: 300, y: 600, width: 1200, height: 900)
        #expect(HelperScannerClient.areaArgument(mid, maxAreaMm: limit) == "25.40,50.80,101.60,76.20")
        let beyond = ScanRegion(x: 3000, y: -5, width: 100, height: 100)
        #expect(HelperScannerClient.areaArgument(beyond, maxAreaMm: limit) == "209.00,0.00,0.00,8.47")
    }

    @Test func fullPageRegionStaysWithinProbeLimits() async throws {
        let sandbox = try Sandbox()
        let client = sandbox.client()
        let caps = try await client.capabilities()
        let platen = try #require(caps.sources[.platen])
        let request = ScanRequest(source: .platen, color: .gray, resolution: 300,
                                  region: ScanRegion(x: 0, y: 0, width: platen.maxWidth, height: platen.maxHeight))
        _ = await collect(client.scan(request))
        let parts = sandbox.read("args").trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ")
        let numbers = parts.last!.split(separator: ",").compactMap { Double($0) }
        #expect(numbers.count == 4)
        #expect(numbers[0] + numbers[2] <= 209.0 + 1e-9)
        #expect(numbers[1] + numbers[3] <= 290.0 + 1e-9)
    }

    @Test func probeRunsBeforeRegionScanWhenAreaUnknown() async throws {
        let sandbox = try Sandbox()
        let request = ScanRequest(source: .platen, color: .gray, resolution: 300,
                                  region: ScanRegion(x: 0, y: 0, width: 2469, height: 3425))
        _ = await collect(sandbox.client().scan(request))
        #expect(sandbox.read("args").contains("--area 0.00,0.00,209.00,289.98"))
    }

    @Test func probeShapesFromRealHelperDecode() throws {
        let real = #"{"device":"BROTHER MFC-7360N","name":"libusb:008:005","sources":["flatbed","adf"],"modes":["color","gray","lineart"],"resolutions":[100,150,200,300,600],"maxAreaMm":{"width":209.0,"height":290.0}}"#
        let caps = try #require(ProbeParser.capabilities(from: Data(real.utf8)))
        #expect(caps.makeAndModel == "BROTHER MFC-7360N")
        #expect(caps.sources[.platen]?.maxWidth == 2469)
        #expect(caps.sources[.feeder]?.maxHeight == 3425)
        let backend = #"{"device":"x","name":"y","sources":["Flatbed","Automatic Document Feeder(left aligned)"],"modes":["Color","Gray","Lineart"],"resolutions":[75],"maxAreaMm":{"width":1.0,"height":2.0}}"#
        let mixed = try #require(ProbeParser.capabilities(from: Data(backend.utf8)))
        #expect(Set(mixed.sources.keys) == [.platen, .feeder])
        #expect(mixed.sources[.platen]?.colors == [.color, .gray, .lineart])
    }
}
