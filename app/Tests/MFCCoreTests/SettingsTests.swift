import Foundation
import MFCCore
import Testing

@Suite struct SettingsTests {
    @Test func defaults() {
        #expect(AppSettings().defaultProfileID == ScanProfile.documentID)
    }

    @Test func storeFallsBackAndPersists() {
        let suite = "mfcdesk.tests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let store = AppSettingsStore(suiteName: suite)
        #expect(store.load() == AppSettings())
        store.save(AppSettings(defaultProfileID: ScanProfile.photoID))
        #expect(store.load() == AppSettings(defaultProfileID: ScanProfile.photoID))
    }

    @Test func localQueueFlagsBrotherDriver() {
        let brother = LocalQueue(name: "q", deviceURI: "ipp://example-mac/printers/q", makeAndModel: "Brother MFC-7360N CUPS v1.1", ppdNickName: "Brother MFC-7360N CUPS", runsBrotherFilter: true)
        let usb = LocalQueue(name: "u", deviceURI: "usb://Brother/MFC-7360N?serial=SERIAL0000000000", makeAndModel: "Brother MFC-7360N, brlaser")
        #expect(brother.usesBrotherDriver && !brother.isLocalUSBQueue)
        #expect(usb.isLocalUSBQueue && !usb.usesBrotherDriver)
    }

    @Test func paperRegions() {
        let capabilities = SourceCapabilities(maxWidth: 2469, maxHeight: 3425, resolutions: [], colors: [], formats: [])
        #expect(PaperSize.a5.region(clampedTo: capabilities) == ScanRegion(x: 0, y: 0, width: 1748, height: 2480))
        #expect(PaperSize.fullBed.region(clampedTo: capabilities) == nil)
    }
}

@Suite struct PassThroughQueueTests {
    @Test func nickNameAloneDoesNotFlagBrotherDriver() {
        let queue = LocalQueue(name: "q", deviceURI: "dnssd://x", makeAndModel: "Brother MFC-7360N CUPS", ppdNickName: "Brother MFC-7360N CUPS")
        #expect(!queue.usesBrotherDriver)
        #expect(PrinterAttributes(name: "n", makeAndModel: "m", state: .idle, stateReasons: [], queuedJobCount: 0,
                                  markerLevels: [], defaultMedia: "", resolutions: []).uuid == nil)
    }
}

@Suite struct ContractTests {
    @Test func lineartAndTiffAreDeclared() {
        #expect(ScanColor.allCases.contains(.lineart))
        #expect(OutputFormat(rawValue: "tiff") == .tiff)
        #expect(ScanColor(rawValue: "lineart") == .lineart)
    }

    @Test func setupTypesRoundTrip() throws {
        let receipt = SetupReceipt(version: "1.0.0", queue: LocalQueue.defaultName, createdQueue: true, files: ["a"])
        #expect(try JSONDecoder().decode(SetupReceipt.self, from: JSONEncoder().encode(receipt)) == receipt)
        let plan = SetupPlan(action: .createQueue, queue: LocalQueue.defaultName)
        #expect(try JSONDecoder().decode(SetupPlan.self, from: JSONEncoder().encode(plan)) == plan)
        let queue = SetupQueue(name: "q", deviceURI: "usb://Brother/MFC-7360N", driver: .vendorIntel)
        #expect(queue.id == "q" && QueueDriverClass.allCases.count == 4 && SetupAction.allCases.count == 4)
        #expect(SetupOutcome.cancelled != SetupOutcome.completed)
    }
}
