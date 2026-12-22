import CoreGraphics
import Foundation
import ImageIO
import MFCCore
import UniformTypeIdentifiers

enum TestImage {
    static let blank = jpeg(width: 300, height: 300, seed: 0, plain: true)

    static func jpeg(width: Int, height: Int, seed: Int, plain: Bool = false) -> Data {
        let space = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return Data() }
        context.setFillColor(CGColor(red: 0.97, green: 0.97, blue: 0.95, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard !plain else { return encode(context) }
        context.setFillColor(CGColor(red: 0.15, green: 0.2, blue: 0.35, alpha: 1))
        context.fill(CGRect(x: width / 10, y: height - height / 8, width: width / 3, height: height / 30))
        context.setFillColor(CGColor(gray: 0.5, alpha: 1))
        let lines = 24
        for line in 0..<lines {
            let length = CGFloat(width) * (0.4 + 0.45 * CGFloat((line * 37 + seed * 53) % 100) / 100)
            let y = CGFloat(height) * (0.8 - 0.032 * CGFloat(line))
            context.fill(CGRect(x: CGFloat(width) / 10, y: y, width: length, height: CGFloat(height) / 90))
        }
        return encode(context)
    }

    static func encode(_ context: CGContext) -> Data {
        guard let image = context.makeImage() else { return Data() }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
            return Data()
        }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return output as Data
    }
}

enum Script: Sendable {
    case pages(Int)
    case failure(ScanFailure, after: Int)
    case hang(after: Int)
}

final class FakeScanner: ScannerClient {
    let capabilitiesValue: ScannerCapabilities
    let platenScript: Script
    let blankIndices: Set<Int>
    let feederScript: Script
    let requests = LockedValue<[ScanRequest]>([])

    init(capabilities: ScannerCapabilities = FakeScanner.defaultCapabilities, platen: Script = .pages(1),
         feeder: Script = .pages(4), blank: Set<Int> = []) {
        self.blankIndices = blank
        self.capabilitiesValue = capabilities
        self.platenScript = platen
        self.feederScript = feeder
    }

    static let defaultSource = SourceCapabilities(
        maxWidth: 2469, maxHeight: 3425, resolutions: [100, 150, 200, 300, 600],
        colors: [.gray, .color], formats: ["image/jpeg"]
    )

    static let defaultCapabilities = ScannerCapabilities(
        makeAndModel: "Brother MFC-7360N", sources: [.platen: defaultSource, .feeder: defaultSource]
    )

    func capabilities() async throws -> ScannerCapabilities { capabilitiesValue }

    func status() async throws -> ScannerStatus { ScannerStatus(state: .idle) }

    func scan(_ request: ScanRequest) -> AsyncThrowingStream<ScanEvent, Error> {
        requests.withLock { $0.append(request) }
        let script = request.source == .feeder ? feederScript : platenScript
        let isPreview = request.resolution <= 100 && request.source == .platen
        return AsyncThrowingStream { continuation in
            let task = Task {
                continuation.yield(.started(jobURL: URL(string: "http://fake.example/job")!))
                var count = 0
                func emit() {
                    let width = isPreview ? 247 : 620
                    let height = isPreview ? 343 : 877
                    let data = blankIndices.contains(count) ? TestImage.blank : TestImage.jpeg(width: width, height: height, seed: count)
                    continuation.yield(.receiving(page: count, bytes: data.count))
                    continuation.yield(.page(index: count, data: data))
                    count += 1
                }
                switch script {
                case .pages(let total):
                    for _ in 0..<total { emit() }
                    continuation.yield(.finished(pages: total))
                    continuation.finish()
                case .failure(let failure, let after):
                    for _ in 0..<after { emit() }
                    continuation.finish(throwing: failure)
                case .hang(let after):
                    for _ in 0..<after { emit() }
                    while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
                    continuation.finish(throwing: ScanFailure.cancelled)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

final class FakeProcessor: PageProcessor {
    let calls = LockedValue<[Adjustments]>([])

    func isBlank(_ pageData: Data, sensitivity: Double) -> Bool {
        pageData == TestImage.blank
    }

    func process(_ pageData: Data, color: ScanColor, adjustments: Adjustments) throws -> ProcessedPage {
        calls.withLock { $0.append(adjustments) }
        return ProcessedPage(data: pageData, format: .jpeg, pixelWidth: 620, pixelHeight: 877, dpi: 75, color: color)
    }
}

struct WriteCall: Sendable {
    var pages: [ProcessedPage]
    var format: OutputFormat
    var options: DocumentOptions
    var directory: URL
    var name: String
}

struct PrintCall: Sendable {
    var data: Data
    var jobName: String
    var user: String
    var options: [String: String]
}

struct FakePrinterError: Error {}

final class FakePrinter: PrinterClient {
    let calls = LockedValue<[PrintCall]>([])

    func attributes() async throws -> PrinterAttributes { throw FakePrinterError() }
    func jobs(which: JobFilter) async throws -> [PrintJob] { [] }
    func cancel(jobID: Int, user: String) async throws {}
    func printPDF(_ data: Data, jobName: String, user: String, options: [String: String]) async throws -> Int {
        calls.withLock { $0.append(PrintCall(data: data, jobName: jobName, user: user, options: options)) }
        return 77
    }
    func ppd() async throws -> PPDDocument { throw FakePrinterError() }
    func requestStatusRefresh(user: String) async throws {}
    func setDeviceDefault(variable: String, value: String, user: String) async throws {}
}

final class FakeWriter: DocumentWriter {
    let calls = LockedValue<[WriteCall]>([])

    func write(_ pages: [ProcessedPage], as format: OutputFormat, options: DocumentOptions, to directory: URL,
               name: String) async throws -> [URL] {
        calls.withLock { $0.append(WriteCall(pages: pages, format: format, options: options, directory: directory, name: name)) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("\(name).pdf")
        try Data("%PDF-fake".utf8).write(to: url)
        return [url]
    }
}

struct Harness {
    let scanner: FakeScanner
    let processor = FakeProcessor()
    let writer = FakeWriter()
    let printer: FakePrinter?
    let directory: URL
    let dependencies: ScanDependencies

    init(scanner: FakeScanner = FakeScanner(), printer: FakePrinter? = FakePrinter()) {
        self.scanner = scanner
        self.printer = printer
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("ScanFeatureTests-\(UUID().uuidString)")
        dependencies = ScanDependencies(
            scanner: scanner, processor: processor, writer: writer,
            profiles: ProfileStore(directory: directory.appendingPathComponent("profiles")),
            settings: AppSettingsStore(suiteName: "ScanFeatureTests-\(UUID().uuidString)"),
            printer: printer, userName: "tester"
        )
    }
}
