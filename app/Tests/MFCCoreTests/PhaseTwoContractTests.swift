import Foundation
import MFCCore
import Testing

private let legacyProfiles = """
[
  {
    "adjustments" : {
      "brightness" : 0,
      "contrast" : 1,
      "crop" : { "height" : 400, "width" : 300, "x" : 10, "y" : 20 },
      "rotation" : 0,
      "threshold" : 0.5
    },
    "color" : "gray",
    "document" : { "jpegQuality" : 0.9, "languages" : [ "ru-RU", "pl-PL", "en-US" ], "searchable" : false },
    "id" : "builtin.text",
    "isBuiltIn" : true,
    "name" : "Text B\\/W",
    "nameKey" : "profile.text",
    "nameTemplate" : "{profile} {date} {time}",
    "output" : "pdf",
    "paper" : "a4",
    "resolution" : 300,
    "source" : "platen",
    "transfer" : "jpeg"
  },
  {
    "adjustments" : { "brightness" : 0.1, "contrast" : 1.2, "rotation" : 90 },
    "color" : "color",
    "destinationPath" : "~\\/Scans\\/Receipts",
    "document" : { "jpegQuality" : 0.8, "languages" : [ "en-US" ], "searchable" : true },
    "id" : "custom.receipts",
    "isBuiltIn" : false,
    "name" : "Receipts",
    "nameTemplate" : "{profile} {date}",
    "output" : "jpeg",
    "paper" : "a5",
    "resolution" : 150,
    "source" : "feeder",
    "transfer" : "png"
  }
]
"""

@Suite struct LegacyDecodingTests {
    @Test func profilesFromVersion011Decode() async throws {
        let directory = Fixtures.temporaryDirectory()
        try Data(legacyProfiles.utf8).write(to: directory.appendingPathComponent("profiles.json"))
        let store = ProfileStore(directory: directory)
        let profiles = try await store.profiles()
        let text = try #require(profiles.first { $0.id == ScanProfile.textID })
        #expect(text.adjustments.threshold == 0.5)
        #expect(text.adjustments.crop == ScanRegion(x: 10, y: 20, width: 300, height: 400))
        #expect(!text.adjustments.autoCrop && !text.adjustments.deskew && text.adjustments.gamma == 1)
        #expect(!text.skipBlankPages)
        let receipts = try #require(profiles.first { $0.id == "custom.receipts" })
        #expect(receipts.source == .feeder && receipts.paper == .a5 && receipts.destinationPath == "~/Scans/Receipts")
        #expect(receipts.adjustments.rotation == 90 && receipts.adjustments.gamma == 1)
        #expect(!receipts.skipBlankPages)
    }

    @Test func newFieldsRoundTrip() async throws {
        let directory = Fixtures.temporaryDirectory()
        try Data(legacyProfiles.utf8).write(to: directory.appendingPathComponent("profiles.json"))
        let store = ProfileStore(directory: directory)
        var profile = try #require(try await store.profile(id: "custom.receipts"))
        profile.adjustments.autoCrop = true
        profile.adjustments.deskew = true
        profile.adjustments.gamma = 0.8
        profile.skipBlankPages = true
        try await store.save(profile)
        let reloaded = try #require(try await ProfileStore(directory: directory).profile(id: "custom.receipts"))
        #expect(reloaded == profile)
        #expect(reloaded.adjustments.autoCrop && reloaded.adjustments.deskew && reloaded.adjustments.gamma == 0.8)
        #expect(reloaded.skipBlankPages)
        #expect(!Adjustments(autoCrop: true).isIdentity && Adjustments(gamma: 0.9).isIdentity == false)
    }

    @Test func printerAttributesAndQueuesDecodeWithoutNewFields() throws {
        let attributes = Data("""
        {"name":"q","makeAndModel":"m","state":"idle","stateReasons":["none"],"queuedJobCount":0,
         "markerLevels":[-3],"defaultMedia":"iso_a4_210x297mm","resolutions":["600dpi"]}
        """.utf8)
        let decoded = try JSONDecoder().decode(PrinterAttributes.self, from: attributes)
        #expect(decoded.deviceStatus == nil && !decoded.acceptsCommands && decoded.uuid == nil)
        let queue = try JSONDecoder().decode(LocalQueue.self, from: Data("""
        {"name":"q","deviceURI":"ipp://h/printers/q","makeAndModel":"m"}
        """.utf8))
        #expect(queue.ppdDefaults.isEmpty && queue.ppdNickName.isEmpty && !queue.runsBrotherFilter)
    }

    @Test func protocolDefaultsKeepExistingConformersValid() async {
        struct Processor: PageProcessor {
            func process(_ pageData: Data, color: ScanColor, adjustments: Adjustments) throws -> ProcessedPage {
                ProcessedPage(data: pageData, format: .jpeg, pixelWidth: 1, pixelHeight: 1, dpi: 1, color: color)
            }
        }
        struct Printer: PrinterClient {
            func attributes() async throws -> PrinterAttributes { throw PrinterFeatureUnavailable() }
            func jobs(which: JobFilter) async throws -> [PrintJob] { [] }
            func cancel(jobID: Int, user: String) async throws {}
            func printPDF(_ data: Data, jobName: String, user: String, options: [String: String]) async throws -> Int { 1 }
            func ppd() async throws -> PPDDocument { PPDDocument(allOptions: []) }
        }
        #expect(!Processor().isBlank(Data(), sensitivity: 1))
        await #expect(throws: PrinterFeatureUnavailable.self) { try await Printer().requestStatusRefresh(user: "u") }
        await #expect(throws: PrinterFeatureUnavailable.self) {
            try await Printer().setDeviceDefault(variable: "DENSITY", value: "1", user: "u")
        }
    }

    @Test func dependenciesAcceptOldInitializers() {
        struct Scanner: ScannerClient {
            func capabilities() async throws -> ScannerCapabilities { ScannerCapabilities(makeAndModel: "", sources: [:]) }
            func status() async throws -> ScannerStatus { ScannerStatus(state: .idle) }
            func scan(_ request: ScanRequest) -> AsyncThrowingStream<ScanEvent, Error> { AsyncThrowingStream { $0.finish() } }
        }
        struct Processor: PageProcessor {
            func process(_ pageData: Data, color: ScanColor, adjustments: Adjustments) throws -> ProcessedPage {
                ProcessedPage(data: pageData, format: .jpeg, pixelWidth: 1, pixelHeight: 1, dpi: 1, color: color)
            }
        }
        struct Writer: DocumentWriter {
            func write(_ pages: [ProcessedPage], as format: OutputFormat, options: DocumentOptions, to directory: URL,
                       name: String) async throws -> [URL] { [] }
        }
        let dependencies = ScanDependencies(scanner: Scanner(), processor: Processor(), writer: Writer(),
                                            profiles: ProfileStore(directory: Fixtures.temporaryDirectory()),
                                            settings: AppSettingsStore())
        #expect(dependencies.printer == nil && dependencies.userName == NSUserName())
    }

    @Test func copySettingsClamp() throws {
        #expect(CopySettings(copies: 0).copies == 1 && CopySettings(copies: 99).copies == 20)
        #expect(CopySettings(lighten: 2).lighten == 1 && CopySettings(lighten: -1).lighten == 0)
        let decoded = try JSONDecoder().decode(CopySettings.self, from: Data("{\"copies\":3}".utf8))
        #expect(decoded == CopySettings(copies: 3))
        #expect(decoded.resolution == 300 && decoded.source == .platen)
    }
}

@Suite struct DeviceStatusTests {
    private let hv6 = "v1;code=40000;online=1;pages=10108;eco=OFF;density=0;sleep=3;psave=ON;at=1795900000;display=Energiesparen"

    @Test func parsesHardwareValues() throws {
        let status = try #require(DeviceStatus(markerMessage: hv6))
        #expect(status.code == 40000 && status.display == "Energiesparen" && status.online == true)
        #expect(status.pageCount == 10108 && status.toner == .unknown)
        #expect(status.variables == ["ECONOMODE": "OFF", "DENSITY": "0", "POWERSAVETIME": "3", "POWERSAVE": "ON"])
        #expect(status.checkedAt == Date(timeIntervalSince1970: 1_795_900_000))
        #expect(status.markerMessage == hv6)
        #expect(DeviceStatus(markerMessage: status.markerMessage) == status)
    }

    @Test func tonerDisplayEncodingAndTolerance() throws {
        let original = DeviceStatus(code: 40038, display: "Toner fast leer; \"x\"=%", online: false, toner: .low, pageCount: 5,
                                    variables: ["DENSITY": "-6"], checkedAt: Date(timeIntervalSince1970: 7))
        let text = original.markerMessage
        #expect(!text.dropFirst().contains(" ") && text.components(separatedBy: ";").count == 8)
        #expect(DeviceStatus(markerMessage: text) == original)
        let tolerant = try #require(DeviceStatus(markerMessage: "v1;code=1;future=yes;novalue;pages=x;toner=weird"))
        #expect(tolerant.code == 1 && tolerant.pageCount == nil && tolerant.toner == .unknown && tolerant.variables.isEmpty)
    }

    @Test func garbageGivesNil() {
        #expect(DeviceStatus(markerMessage: "") == nil)
        #expect(DeviceStatus(markerMessage: "hello") == nil)
        #expect(DeviceStatus(markerMessage: "v2;code=1") == nil)
        #expect(DeviceStatus(markerMessage: "v1") == nil)
        #expect(DeviceStatus(markerMessage: "code=40000;v1") == nil)
    }

    @Test func codableRoundTrip() throws {
        let status = try #require(DeviceStatus(markerMessage: hv6))
        #expect(try JSONDecoder().decode(DeviceStatus.self, from: JSONEncoder().encode(status)) == status)
        #expect(try JSONDecoder().decode(DeviceStatus.self, from: Data("{}".utf8)) == DeviceStatus())
    }
}
