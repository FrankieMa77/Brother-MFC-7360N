import Foundation
import MFCCore
import Testing
@testable import ScanFeature

@MainActor
func makeSession(_ harness: Harness) async -> ScanSession {
    let session = ScanSession(
        dependencies: harness.dependencies,
        clock: FixedNow(Date(timeIntervalSince1970: 1_767_225_600))
    )
    await session.load()
    return session
}

@MainActor
@Suite struct ScanSessionTests {
    @Test func loadSelectsDefaultProfile() async {
        let session = await makeSession(Harness())
        #expect(session.profiles.count == 4)
        #expect(session.profile.id == ScanProfile.documentID)
        #expect(session.isLoaded)
        #expect(session.capabilities?.makeAndModel == "Brother MFC-7360N")
    }

    @Test func flatbedScansAccumulatePages() async {
        let session = await makeSession(Harness())
        session.setSource(.platen)
        for expected in 1...3 {
            session.startScan()
            await session.finishScan()
            #expect(session.pages.count == expected)
            #expect(session.phase == .idle)
        }
        #expect(session.issue == nil)
    }

    @Test func feederRunAppendsFourPages() async {
        let session = await makeSession(Harness())
        session.setSource(.feeder)
        session.startScan()
        await session.finishScan()
        #expect(session.pages.count == 4)
        #expect(session.selectedPageID == session.pages.last?.id)
    }

    @Test func cancelKeepsReceivedPagesAndReturnsToIdle() async throws {
        let session = await makeSession(Harness(scanner: FakeScanner(feeder: .hang(after: 2))))
        session.setSource(.feeder)
        session.startScan()
        for _ in 0..<200 where session.pages.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(session.pages.count == 2)
        #expect(session.phase == .scanning)
        session.cancel()
        await session.finishScan()
        #expect(session.pages.count == 2)
        #expect(session.phase == .idle)
        #expect(session.issue == nil)
    }

    @Test func failuresSurfaceAsIssues() async {
        let failures: [ScanFailure] = [.unreachable, .busy, .feederEmpty, .jamOrCoverOpen, .invalidTicket, .server(status: 500)]
        for failure in failures {
            let session = await makeSession(Harness(scanner: FakeScanner(platen: .failure(failure, after: 0))))
            session.setSource(.platen)
            session.startScan()
            await session.finishScan()
            #expect(session.issue == .scan(failure))
            #expect(session.phase == .idle)
        }
    }

    @Test func cancelledFailureShowsNoIssue() async {
        let session = await makeSession(Harness(scanner: FakeScanner(platen: .failure(.cancelled, after: 0))))
        session.setSource(.platen)
        session.startScan()
        await session.finishScan()
        #expect(session.issue == nil)
    }

    @Test func feederEmptyAfterPagesIsNormalEnd() async {
        let session = await makeSession(Harness(scanner: FakeScanner(feeder: .failure(.feederEmpty, after: 3))))
        session.setSource(.feeder)
        session.startScan()
        await session.finishScan()
        #expect(session.pages.count == 3)
        #expect(session.issue == nil)
    }

    @Test func feederEmptyWithoutPagesIsReported() async {
        let session = await makeSession(Harness(scanner: FakeScanner(feeder: .failure(.feederEmpty, after: 0))))
        session.setSource(.feeder)
        session.startScan()
        await session.finishScan()
        #expect(session.issue == .scan(.feederEmpty))
    }

    @Test func previewScansFullBedAt100DpiWithoutAddingPages() async {
        let harness = Harness()
        let session = await makeSession(harness)
        session.startPreview()
        await session.finishScan()
        let request = harness.scanner.requests.withLock { $0.last }
        #expect(request?.resolution == 100)
        #expect(request?.source == .platen)
        #expect(request?.region == ScanRegion(x: 0, y: 0, width: 2469, height: 3425))
        #expect(session.pages.isEmpty)
        #expect(session.previewImage != nil)
    }

    @Test func selectionBecomesScanRegionInRequest() async {
        let harness = Harness()
        let session = await makeSession(harness)
        session.setSelection(CGRect(x: 0, y: 0, width: 0.5, height: 1))
        session.startScan()
        await session.finishScan()
        let region = harness.scanner.requests.withLock { $0.last }?.region
        #expect(region != nil)
        #expect(abs((region?.width ?? 0) - 1234) <= 2)
        #expect(region?.height == 3425)
        #expect(region?.x == 0)
    }

    @Test func paperPresetProducesA4Region() async {
        let harness = Harness()
        let session = await makeSession(harness)
        session.setPaper(.a4)
        #expect(session.effectiveRegion == ScanRegion(x: 0, y: 0, width: 2469, height: 3425))
        session.clearSelection()
        #expect(session.effectiveRegion == nil)
    }

    @Test func controlsAreLimitedToCapabilities() async {
        let platen = SourceCapabilities(maxWidth: 2469, maxHeight: 3425, resolutions: [300, 150], colors: [.gray], formats: [])
        let capabilities = ScannerCapabilities(makeAndModel: "Limited", sources: [.platen: platen])
        let session = await makeSession(Harness(scanner: FakeScanner(capabilities: capabilities)))
        #expect(session.availableSources == [.platen])
        #expect(session.availableResolutions == [150, 300])
        #expect(session.availableColors == [.gray])
        session.select(profileID: ScanProfile.photoID)
        #expect(session.profile.resolution == 300)
        #expect(session.profile.color == .gray)
        session.setSource(.feeder)
        #expect(session.profile.source == .platen)
    }

    @Test func unreachableCapabilitiesAreReported() async {
        struct Down: ScannerClient {
            func capabilities() async throws -> ScannerCapabilities { throw ScanFailure.unreachable }
            func status() async throws -> ScannerStatus { throw ScanFailure.unreachable }
            func scan(_ request: ScanRequest) -> AsyncThrowingStream<ScanEvent, Error> {
                AsyncThrowingStream { $0.finish(throwing: ScanFailure.unreachable) }
            }
        }
        let base = Harness()
        let dependencies = ScanDependencies(
            scanner: Down(), processor: base.processor, writer: base.writer, profiles: base.dependencies.profiles,
            settings: base.dependencies.settings
        )
        let session = ScanSession(dependencies: dependencies)
        await session.load()
        #expect(session.issue == .scan(.unreachable))
        #expect(session.capabilities == nil)
    }

    @Test func saveWritesOnceInStripOrderWithRenderedNameAndDestination() async throws {
        let harness = Harness()
        let session = await makeSession(harness)
        let target = harness.directory.appendingPathComponent("out").path
        var profile = session.profile
        profile.destinationPath = target
        profile.nameTemplate = "{profile} {date}"
        await session.saveProfile(profile)
        session.setSource(.feeder)
        session.startScan()
        await session.finishScan()
        let ids = session.pages.map(\.id)
        session.movePage(ids[3], before: ids[0])
        session.rotatePage(ids[1])
        session.prepareSave()
        #expect(session.saveName == "Document 2026-01-01")
        let saved = await session.save()
        #expect(saved)
        let calls = harness.writer.calls.withLock { $0 }
        #expect(calls.count == 1)
        #expect(calls[0].pages.count == 4)
        #expect(calls[0].name == "Document 2026-01-01")
        #expect(calls[0].directory.path == URL(fileURLWithPath: target).path)
        #expect(calls[0].format == .pdf)
        #expect(calls[0].options.searchable)
        let calls2 = harness.processor.calls.withLock { $0 }.suffix(4)
        #expect(calls2.map(\.rotation) == [0, 0, 90, 0])
        #expect(session.pages.isEmpty)
        #expect(session.savedURLs.count == 1)
    }

    @Test func renderedNameAvoidsExistingFiles() async throws {
        let harness = Harness()
        let session = await makeSession(harness)
        var profile = session.profile
        profile.destinationPath = harness.directory.path
        profile.nameTemplate = "Fixed"
        await session.saveProfile(profile)
        try FileManager.default.createDirectory(at: harness.directory, withIntermediateDirectories: true)
        try Data().write(to: harness.directory.appendingPathComponent("Fixed.pdf"))
        session.prepareSave()
        #expect(session.saveName == "Fixed 2")
    }

    @Test func pageEditing() async {
        let session = await makeSession(Harness())
        session.setSource(.feeder)
        session.startScan()
        await session.finishScan()
        let ids = session.pages.map(\.id)
        session.movePage(ids[0], before: nil)
        #expect(session.pages.map(\.id) == [ids[1], ids[2], ids[3], ids[0]])
        session.shiftPage(ids[3], by: -2)
        #expect(session.pages.map(\.id) == [ids[3], ids[1], ids[2], ids[0]])
        session.rotatePage(ids[2])
        session.rotatePage(ids[2])
        #expect(session.pages.first { $0.id == ids[2] }?.rotation == 180)
        session.deletePage(ids[2])
        #expect(session.pages.count == 3)
        #expect(!session.pages.contains { $0.id == ids[2] })
    }

    @Test func adjustmentsDriveLivePreviewThroughProcessor() async {
        let harness = Harness()
        let session = await makeSession(harness)
        session.startScan()
        await session.finishScan()
        await session.waitForPagePreview()
        var adjustments = session.profile.adjustments
        adjustments.brightness = 0.25
        adjustments.threshold = 0.4
        session.setAdjustments(adjustments)
        await session.waitForPagePreview()
        let last = harness.processor.calls.withLock { $0.last }
        #expect(last?.brightness == 0.25)
        #expect(last?.threshold == 0.4)
        #expect(session.pagePreviewImage != nil)
    }

    @Test func profileEditingPersists() async {
        let harness = Harness()
        let session = await makeSession(harness)
        var draft = session.newProfileDraft()
        draft.name = "Receipts"
        draft.resolution = 150
        await session.saveProfile(draft)
        #expect(session.profiles.count == 5)
        #expect(session.profile.name == "Receipts")
        await session.deleteProfile(draft.id)
        #expect(session.profiles.count == 4)
    }

    @Test func blankPagesAreSkippedAndRestorable() async {
        let harness = Harness(scanner: FakeScanner(feeder: .pages(4), blank: [1, 3]))
        let session = await makeSession(harness)
        session.setSource(.feeder)
        session.setSkipBlank(true)
        session.startScan()
        await session.finishScan()
        #expect(session.pages.count == 2)
        #expect(session.skippedPages.count == 2)
        session.prepareSave()
        _ = await session.save()
        #expect(harness.writer.calls.withLock { $0 }.last?.pages.count == 2)

        let again = await makeSession(Harness(scanner: FakeScanner(feeder: .pages(4), blank: [1, 3])))
        again.setSource(.feeder)
        again.setSkipBlank(true)
        again.startScan()
        await again.finishScan()
        again.restoreSkipped()
        #expect(again.pages.count == 4)
        #expect(again.skippedPages.isEmpty)
        #expect(again.pages.map { $0.data == TestImage.blank } == [false, true, false, true])
    }

    @Test func blankPagesAreKeptWhenFlagIsOff() async {
        let session = await makeSession(Harness(scanner: FakeScanner(feeder: .pages(4), blank: [1, 3])))
        session.setSource(.feeder)
        session.startScan()
        await session.finishScan()
        #expect(session.pages.count == 4)
        #expect(session.skippedPages.isEmpty)
    }

    @Test func togglesWriteIntoProfileAdjustments() async {
        let harness = Harness()
        let session = await makeSession(harness)
        var adjustments = session.profile.adjustments
        adjustments.autoCrop = true
        adjustments.deskew = true
        session.setAdjustments(adjustments)
        #expect(session.profile.adjustments.autoCrop)
        #expect(session.profile.adjustments.deskew)
        session.startScan()
        await session.finishScan()
        session.prepareSave()
        _ = await session.save()
        let last = harness.processor.calls.withLock { $0.last }
        #expect(last?.autoCrop == true && last?.deskew == true)
    }

    @Test func gammaFollowsLightenSlider() {
        #expect(ScanSession.gamma(forLighten: 0) == 1)
        #expect(abs(ScanSession.gamma(forLighten: 1) - 0.6) < 1e-9)
        #expect(abs(ScanSession.gamma(forLighten: 0.5) - 0.8) < 1e-9)
    }

    @Test func copyPrintsOnceWithCopiesMediaAndGamma() async {
        let harness = Harness()
        let session = await makeSession(harness)
        session.prepareCopy()
        #expect(harness.printer?.calls.withLock { $0.count } == 0)
        session.copySettings = CopySettings(copies: 3, source: .platen, lighten: 0.5)
        session.startCopy()
        await session.finishScan()
        let prints = harness.printer?.calls.withLock { $0 } ?? []
        #expect(prints.count == 1)
        #expect(prints.first?.options["copies"] == "3")
        #expect(prints.first?.options["media"] == "iso_a4_210x297mm")
        #expect(prints.first?.user == "tester")
        #expect(prints.first?.data == Data("%PDF-fake".utf8))
        let request = harness.scanner.requests.withLock { $0.last }
        #expect(request?.color == .gray && request?.resolution == 300)
        #expect(request?.region == ScanRegion(x: 0, y: 0, width: 2469, height: 3425))
        let adjustments = harness.processor.calls.withLock { $0.last }
        #expect(abs((adjustments?.gamma ?? 0) - 0.8) < 1e-9)
        let writes = harness.writer.calls.withLock { $0 }
        #expect(writes.count == 1 && writes[0].format == .pdf)
        #expect(!FileManager.default.fileExists(atPath: writes[0].directory.path))
        #expect(session.copyJobID == 77)
        #expect(session.pages.isEmpty)
        #expect(session.phase == .idle)
    }

    @Test func cancelDuringCopyScanPrintsNothing() async throws {
        let harness = Harness(scanner: FakeScanner(platen: .hang(after: 1)))
        let session = await makeSession(harness)
        session.startCopy()
        for _ in 0..<200 where session.phase != .copying { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(100))
        session.cancel()
        await session.finishScan()
        #expect(harness.printer?.calls.withLock { $0.count } == 0)
        #expect(harness.writer.calls.withLock { $0.count } == 0)
        #expect(session.phase == .idle)
        #expect(session.issue == nil)
    }

    @Test func copyIsDisabledWithoutPrinter() async {
        let harness = Harness(printer: nil)
        let session = await makeSession(harness)
        #expect(!session.canCopy)
        session.startCopy()
        await session.finishScan()
        #expect(harness.scanner.requests.withLock { $0.isEmpty })
    }
}
