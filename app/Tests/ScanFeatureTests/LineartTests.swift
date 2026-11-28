import Foundation
import MFCCore
import Testing
@testable import ScanFeature

@MainActor
@Suite struct LineartTests {
    static let lineartSource = SourceCapabilities(
        maxWidth: 2469, maxHeight: 3425, resolutions: [100, 300, 600],
        colors: [.lineart, .gray, .color], formats: ["image/png"]
    )

    static let graySource = SourceCapabilities(
        maxWidth: 2469, maxHeight: 3425, resolutions: [100, 300],
        colors: [.gray], formats: ["image/png"]
    )

    static func scanner(platen: SourceCapabilities, feeder: SourceCapabilities? = nil) -> FakeScanner {
        var sources: [ScanSource: SourceCapabilities] = [.platen: platen]
        if let feeder { sources[.feeder] = feeder }
        return FakeScanner(capabilities: ScannerCapabilities(makeAndModel: "Probe Model", sources: sources))
    }

    @Test func colorChoicesComeFromTheProbe() async {
        let session = await makeSession(Harness(scanner: Self.scanner(platen: Self.lineartSource, feeder: Self.graySource)))
        #expect(session.availableColors(for: .platen) == [.color, .gray, .lineart])
        #expect(session.availableColors(for: .feeder) == [.gray])
        #expect(session.availableSources == [.platen, .feeder])
        #expect(session.availableResolutions(for: .feeder) == [100, 300])
        #expect(session.capabilities?.makeAndModel == "Probe Model")
    }

    @Test func missingFeederIsNotOffered() async {
        let session = await makeSession(Harness(scanner: Self.scanner(platen: Self.graySource)))
        #expect(session.availableSources == [.platen])
        #expect(session.availableColors == [.gray])
    }

    @Test func lineartProfileProducesLineartRequestAndKeepsGeometry() async {
        let harness = Harness(scanner: Self.scanner(platen: Self.lineartSource))
        let session = await makeSession(harness)
        var draft = session.newProfileDraft()
        draft.name = "Line art"
        draft.color = .lineart
        draft.resolution = 600
        draft.output = .tiff
        await session.saveProfile(draft)
        #expect(session.profile.color == .lineart)
        #expect(session.profile.output == .tiff)
        let request = session.scanRequest
        #expect(request.color == .lineart)
        #expect(request.resolution == 600)
        #expect(request.region == ScanRegion(x: 0, y: 0, width: 2469, height: 3425))
    }

    @Test func unsupportedLineartFallsBackToTheFirstProbedColor() async {
        let session = await makeSession(Harness(scanner: Self.scanner(platen: Self.graySource)))
        session.profile.color = .lineart
        session.normalizeProfile()
        #expect(session.profile.color == .gray)
    }

    @Test func previewUsesGrayWhenProfileIsLineart() async {
        let harness = Harness(scanner: Self.scanner(platen: Self.lineartSource))
        let session = await makeSession(harness)
        session.profile.color = .lineart
        #expect(session.previewRequest?.color == .gray)
        session.profile.color = .color
        #expect(session.previewRequest?.color == .color)
    }

    @Test func lineartScanIsProcessedAndWrittenAsTIFF() async throws {
        let harness = Harness(scanner: Self.scanner(platen: Self.lineartSource))
        let session = await makeSession(harness)
        session.profile.color = .lineart
        session.profile.output = .tiff
        session.startScan()
        await session.finishScan()
        #expect(harness.scanner.requests.withLock { $0.last?.color } == .lineart)
        session.prepareSave()
        session.saveDestination = harness.directory.appendingPathComponent("out")
        #expect(await session.save())
        let call = try #require(harness.writer.calls.withLock { $0.last })
        #expect(call.format == .tiff)
        #expect(call.pages.first?.color == .lineart)
    }

    @Test func savedNamesAvoidExistingTIFFFiles() async throws {
        let harness = Harness()
        let session = await makeSession(harness)
        let directory = harness.directory.appendingPathComponent("names")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let first = session.renderedName(in: directory)
        try Data().write(to: directory.appendingPathComponent("\(first).tiff"))
        #expect(session.renderedName(in: directory) != first)
        try Data().write(to: directory.appendingPathComponent("\(session.renderedName(in: directory)).tif"))
        #expect(session.renderedName(in: directory) != first)
    }

    @Test func everyColorAndFormatHasADistinctKey() {
        #expect(Set(ScanColor.allCases.map { ScanText.key(for: $0) }).count == ScanColor.allCases.count)
        #expect(Set(OutputFormat.allCases.map { ScanText.key(for: $0) }).count == OutputFormat.allCases.count)
        #expect(ScanText.key(for: .lineart) == .colorLineart)
        #expect(ScanText.key(for: OutputFormat.tiff) == .formatTiff)
    }

    @Test func connectionMessagesDoNotMentionNetworks() throws {
        let data = try Data(contentsOf: Paths.app.appendingPathComponent("AppResources/Scan.xcstrings"))
        let text = String(decoding: data, as: UTF8.self).lowercased()
        for word in ["network", "escl", "wi-fi", "bonjour", "ip address", "same network", "сети"] {
            #expect(!text.contains(word), "\(word)")
        }
    }
}
