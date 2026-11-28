import AppKit
import Foundation
import ImageIO
import MFCCore
import Observation

@Observable
@MainActor
public final class ScanSession {
    enum Phase: Equatable { case idle, previewing, scanning, saving, copying }
    enum ViewMode: Equatable { case preview, page }
    enum Issue: Equatable {
        case scan(ScanFailure)
        case save(String)
        case generic(String)
    }
    struct Progress: Equatable {
        var page: Int
        var bytes: Int
    }
    struct SkippedPage: Identifiable {
        let page: Page
        let position: Int
        var id: UUID { page.id }
    }
    struct Page: Identifiable {
        let id: UUID
        var data: Data
        var rotation: Int
        var thumbnail: NSImage?
    }

    static let fallbackResolutions = [100, 150, 200, 300, 600]

    @ObservationIgnored let dependencies: ScanDependencies
    @ObservationIgnored let clock: any NowProvider
    @ObservationIgnored private(set) var scanTask: Task<Void, Never>?
    @ObservationIgnored private var pagePreviewTask: Task<Void, Never>?

    var profiles: [ScanProfile] = []
    var profile: ScanProfile = ScanProfile.builtIn[0]
    var capabilities: ScannerCapabilities?
    var isLoaded = false
    var phase: Phase = .idle
    var mode: ViewMode = .preview
    var pages: [Page] = []
    var selectedPageID: UUID?
    var previewData: Data?
    var previewImage: NSImage?
    var pagePreviewData: Data?
    var pagePreviewImage: NSImage?
    var selection: CGRect?
    var progress: Progress?
    var issue: Issue?
    var saveName = ""
    var saveDestination: URL = ScanProfile.builtIn[0].destinationURL
    var savedURLs: [URL] = []
    var skippedPages: [SkippedPage] = []
    var copySettings = CopySettings()
    var copyJobID: Int?

    public init(dependencies: ScanDependencies, clock: any NowProvider = SystemNow()) {
        self.dependencies = dependencies
        self.clock = clock
    }

    var isBusy: Bool { phase != .idle }
    var canScan: Bool { phase == .idle && isLoaded }
    var canPreview: Bool { canScan && profile.source == .platen && capabilities?.sources[.platen] != nil }
    var canCopy: Bool { phase == .idle && isLoaded && dependencies.printer != nil }
    var canSave: Bool { phase == .idle && !pages.isEmpty }
    var selectedIndex: Int? { pages.firstIndex { $0.id == selectedPageID } }

    var availableSources: [ScanSource] {
        guard let capabilities else { return ScanSource.allCases }
        return ScanSource.allCases.filter { capabilities.sources[$0] != nil }
    }

    func availableResolutions(for source: ScanSource) -> [Int] {
        guard let capabilities else { return Self.fallbackResolutions }
        return (capabilities.sources[source]?.resolutions ?? []).sorted()
    }

    var availableResolutions: [Int] { availableResolutions(for: profile.source) }

    func availableColors(for source: ScanSource) -> [ScanColor] {
        guard let capabilities else { return ScanColor.allCases }
        return ScanColor.allCases.filter { capabilities.sources[source]?.colors.contains($0) ?? false }
    }

    var availableColors: [ScanColor] { availableColors(for: profile.source) }

    var sourceCapabilities: SourceCapabilities? { capabilities?.sources[profile.source] }

    var effectiveRegion: ScanRegion? {
        let source = sourceCapabilities
        if profile.source == .platen, let selection, let source {
            return ScanGeometry.region(for: selection, in: source)
        }
        return profile.request(capabilities: source).region
    }

    var scanRequest: ScanRequest {
        var request = profile.request(capabilities: sourceCapabilities)
        request.region = effectiveRegion
        return request
    }

    var previewRequest: ScanRequest? {
        guard let platen = capabilities?.sources[.platen] else { return nil }
        let resolution = platen.resolutions.contains(100) ? 100 : (platen.resolutions.min() ?? 100)
        let full = ScanRegion(x: 0, y: 0, width: platen.maxWidth, height: platen.maxHeight)
        let wanted: ScanColor = profile.color == .lineart && platen.colors.contains(.gray) ? .gray : profile.color
        let color = platen.colors.contains(wanted) ? wanted : (platen.colors.first ?? .gray)
        return ScanRequest(source: .platen, color: color, resolution: resolution, region: full, format: .jpeg)
    }

    func load() async {
        let stored = (try? await dependencies.profiles.profiles()) ?? ScanProfile.builtIn
        profiles = stored
        await loadCapabilities()
        let wanted = dependencies.settings.load().defaultProfileID
        select(profileID: stored.contains { $0.id == wanted } ? wanted : (stored.first?.id ?? ScanProfile.documentID))
        isLoaded = true
    }

    func loadCapabilities() async {
        do {
            capabilities = try await dependencies.scanner.capabilities()
        } catch {
            capabilities = nil
            issue = Self.issue(for: error)
        }
    }

    func reload() async {
        issue = nil
        await loadCapabilities()
        normalizeProfile()
    }

    func select(profileID: String) {
        guard let found = profiles.first(where: { $0.id == profileID }) ?? profiles.first else { return }
        profile = found
        normalizeProfile()
        selection = presetSelection(for: profile.paper)
        refreshPagePreview()
    }

    func normalizeProfile() {
        guard let capabilities else { return }
        if capabilities.sources[profile.source] == nil, let first = availableSources.first {
            profile.source = first
        }
        guard let source = capabilities.sources[profile.source] else { return }
        if !source.resolutions.contains(profile.resolution), let nearest = source.resolutions.min(by: {
            abs($0 - profile.resolution) < abs($1 - profile.resolution)
        }) {
            profile.resolution = nearest
        }
        if !source.colors.contains(profile.color), let first = source.colors.first {
            profile.color = first
        }
    }

    func setSource(_ source: ScanSource) {
        profile.source = source
        normalizeProfile()
        selection = presetSelection(for: profile.paper)
        if source == .feeder { mode = .page }
    }

    func setPaper(_ paper: PaperSize) {
        profile.paper = paper
        selection = presetSelection(for: paper)
    }

    func setSelection(_ rect: CGRect?) {
        selection = rect
    }

    func clearSelection() {
        profile.paper = .fullBed
        selection = nil
    }

    func setAdjustments(_ adjustments: Adjustments) {
        profile.adjustments = adjustments
        refreshPagePreview()
    }

    private func presetSelection(for paper: PaperSize) -> CGRect? {
        guard let platen = capabilities?.sources[.platen], let region = paper.region(clampedTo: platen) else { return nil }
        return ScanGeometry.selection(for: region, in: platen)
    }

    func startPreview() {
        guard canPreview, let request = previewRequest else { return }
        scanTask = Task { await runPreview(request) }
    }

    func runPreview(_ request: ScanRequest) async {
        phase = .previewing
        issue = nil
        savedURLs = []
        progress = nil
        do {
            for try await event in dependencies.scanner.scan(request) {
                switch event {
                case .receiving(_, let bytes): progress = Progress(page: 1, bytes: bytes)
                case .page(_, let data):
                    setPreview(data: data)
                default: break
                }
            }
        } catch {
            report(error, received: previewData == nil ? 0 : 1)
        }
        phase = .idle
        progress = nil
    }

    func setPreview(data: Data) {
        previewData = data
        previewImage = NSImage(data: data)
        mode = .preview
    }

    func startScan() {
        guard canScan else { return }
        scanTask = Task { await runScan() }
    }

    func runScan() async {
        if capabilities == nil { await loadCapabilities() }
        phase = .scanning
        issue = nil
        savedURLs = []
        copyJobID = nil
        progress = Progress(page: pages.count + 1, bytes: 0)
        let request = scanRequest
        var received = 0
        do {
            for try await event in dependencies.scanner.scan(request) {
                switch event {
                case .receiving(_, let bytes):
                    progress = Progress(page: pages.count + 1, bytes: bytes)
                case .page(_, let data):
                    received += 1
                    if request.source == .feeder && profile.skipBlankPages,
                       await Self.detectBlank(processor: dependencies.processor, data: data) {
                        skippedPages.append(SkippedPage(page: makePage(data: data), position: pages.count + skippedPages.count))
                    } else {
                        appendPage(data: data)
                    }
                    progress = Progress(page: pages.count + 1, bytes: 0)
                case .started, .finished:
                    break
                }
            }
        } catch {
            report(error, received: received)
        }
        phase = .idle
        progress = nil
    }

    func finishScan() async {
        await scanTask?.value
    }

    func cancel() {
        scanTask?.cancel()
    }

    private func report(_ error: Error, received: Int) {
        if error is CancellationError { return }
        if let failure = error as? ScanFailure {
            if failure == .cancelled { return }
            if failure == .feederEmpty && received > 0 { return }
        }
        issue = Self.issue(for: error)
    }

    static func issue(for error: Error) -> Issue {
        if let failure = error as? ScanFailure { return .scan(failure) }
        if error is URLError { return .scan(.unreachable) }
        return .generic(error.localizedDescription)
    }

    func makePage(data: Data) -> Page {
        Page(id: UUID(), data: data, rotation: 0, thumbnail: Self.thumbnail(for: data))
    }

    func restoreSkipped(_ id: UUID? = nil) {
        let targets = skippedPages.filter { id == nil || $0.id == id }.sorted { $0.position < $1.position }
        guard !targets.isEmpty else { return }
        skippedPages.removeAll { skipped in targets.contains { $0.id == skipped.id } }
        for skipped in targets {
            pages.insert(skipped.page, at: min(skipped.position, pages.count))
        }
        if let last = targets.last {
            selectPage(last.id)
        }
    }

    func setSkipBlank(_ enabled: Bool) {
        profile.skipBlankPages = enabled
    }

    func appendPage(data: Data) {
        let page = makePage(data: data)
        pages.append(page)
        selectedPageID = page.id
        mode = .page
        refreshPagePreview(delay: 0)
    }

    func selectPage(_ id: UUID) {
        guard pages.contains(where: { $0.id == id }) else { return }
        selectedPageID = id
        mode = .page
        refreshPagePreview(delay: 0)
    }

    func rotatePage(_ id: UUID) {
        guard let index = pages.firstIndex(where: { $0.id == id }) else { return }
        pages[index].rotation = (pages[index].rotation + 90) % 360
        if id == selectedPageID { refreshPagePreview(delay: 0) }
    }

    func deletePage(_ id: UUID) {
        guard let index = pages.firstIndex(where: { $0.id == id }) else { return }
        pages.remove(at: index)
        if selectedPageID == id {
            selectedPageID = pages.isEmpty ? nil : pages[min(index, pages.count - 1)].id
            if pages.isEmpty { mode = .preview }
            refreshPagePreview(delay: 0)
        }
    }

    func movePage(_ id: UUID, before target: UUID?) {
        guard let from = pages.firstIndex(where: { $0.id == id }) else { return }
        let page = pages.remove(at: from)
        if let target, let to = pages.firstIndex(where: { $0.id == target }) {
            pages.insert(page, at: to)
        } else {
            pages.append(page)
        }
    }

    func shiftPage(_ id: UUID, by offset: Int) {
        guard let from = pages.firstIndex(where: { $0.id == id }) else { return }
        let to = min(max(from + offset, 0), pages.count - 1)
        guard to != from else { return }
        pages.insert(pages.remove(at: from), at: to)
    }

    func refreshPagePreview(delay: Int = 120) {
        pagePreviewTask?.cancel()
        guard let index = selectedIndex else {
            pagePreviewData = nil
            pagePreviewImage = nil
            return
        }
        let pageID = pages[index].id
        let pageData = pages[index].data
        var adjustments = profile.adjustments
        adjustments.rotation = pages[index].rotation
        adjustments.crop = nil
        let color = profile.color
        let processor = dependencies.processor
        pagePreviewTask = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
            guard !Task.isCancelled else { return }
            let result = await Self.render(processor: processor, data: pageData, color: color, adjustments: adjustments)
            guard !Task.isCancelled, let self, self.selectedPageID == pageID else { return }
            self.pagePreviewData = result?.data ?? pageData
            self.pagePreviewImage = NSImage(data: result?.data ?? pageData)
        }
    }

    func waitForPagePreview() async {
        await pagePreviewTask?.value
    }

    func displayName(_ profile: ScanProfile) -> String {
        ScanText.profileName(profile)
    }

    func renderedName(in directory: URL) -> String {
        let extensions = ["pdf", "jpg", "jpeg", "png", "tiff", "tif"]
        return NameTemplate(profile.nameTemplate).resolve(profile: displayName(profile), clock: clock) { name in
            extensions.contains { FileManager.default.fileExists(atPath: directory.appendingPathComponent("\(name).\($0)").path) }
        }
    }

    func prepareSave() {
        saveDestination = profile.destinationURL
        saveName = renderedName(in: saveDestination)
        savedURLs = []
    }

    func updateSaveName() {
        saveName = renderedName(in: saveDestination)
    }

    @discardableResult
    func save() async -> Bool {
        guard canSave else { return false }
        phase = .saving
        issue = nil
        let jobs = pages.map { (data: $0.data, rotation: $0.rotation) }
        let base = profile.adjustments
        let color = profile.color
        let output = profile.output
        let options = profile.document
        let processor = dependencies.processor
        let destination = saveDestination
        let name = NameTemplate.sanitize(saveName)
        defer { phase = .idle }
        do {
            let processed = try await Self.renderAll(processor: processor, jobs: jobs, base: base, color: color)
            try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            let urls = try await dependencies.writer.write(processed, as: output, options: options, to: destination, name: name)
            savedURLs = urls.isEmpty ? [destination] : urls
            pages = []
            skippedPages = []
            selectedPageID = nil
            pagePreviewData = nil
            pagePreviewImage = nil
            mode = .preview
            return true
        } catch {
            issue = .save(error.localizedDescription)
            return false
        }
    }

    func reveal() {
        guard !savedURLs.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(savedURLs)
    }

    func openSaved() {
        for url in savedURLs { NSWorkspace.shared.open(url) }
    }

    func newProfileDraft() -> ScanProfile {
        var draft = profile
        draft.id = UUID().uuidString
        draft.name = ""
        draft.nameKey = nil
        draft.isBuiltIn = false
        return draft
    }

    func saveProfile(_ draft: ScanProfile) async {
        do {
            try await dependencies.profiles.save(draft)
            profiles = try await dependencies.profiles.profiles()
            select(profileID: draft.id)
        } catch {
            issue = .generic(error.localizedDescription)
        }
    }

    func deleteProfile(_ id: String) async {
        do {
            try await dependencies.profiles.delete(id: id)
            profiles = try await dependencies.profiles.profiles()
            select(profileID: profiles.contains { $0.id == id } ? id : (profiles.first?.id ?? ScanProfile.documentID))
        } catch {
            issue = .generic(error.localizedDescription)
        }
    }

    @concurrent
    static func detectBlank(processor: any PageProcessor, data: Data) async -> Bool {
        processor.isBlank(data, sensitivity: 1)
    }

    static func gamma(forLighten lighten: Double) -> Double {
        1 - 0.4 * min(max(lighten, 0), 1)
    }

    var copyRequest: ScanRequest {
        let source = capabilities?.sources[copySettings.source]
        let resolutions = source?.resolutions ?? []
        let resolution = resolutions.contains(copySettings.resolution)
            ? copySettings.resolution
            : (resolutions.min { abs($0 - copySettings.resolution) < abs($1 - copySettings.resolution) } ?? copySettings.resolution)
        let region = source.flatMap { PaperSize.a4.region(clampedTo: $0) }
            ?? PaperSize.a4.size.map { ScanRegion(x: 0, y: 0, width: $0.width, height: $0.height) }
        return ScanRequest(source: copySettings.source, color: .gray, resolution: resolution, region: region, format: .jpeg)
    }

    func prepareCopy() {
        var settings = copySettings
        if !availableSources.contains(settings.source), let first = availableSources.first { settings.source = first }
        copySettings = settings
        copyJobID = nil
    }

    func startCopy() {
        guard canCopy else { return }
        scanTask = Task { await runCopy() }
    }

    func runCopy() async {
        guard let printer = dependencies.printer else { return }
        phase = .copying
        issue = nil
        copyJobID = nil
        savedURLs = []
        progress = nil
        let request = copyRequest
        let settings = copySettings
        var received: [Data] = []
        var failed = false
        do {
            for try await event in dependencies.scanner.scan(request) {
                switch event {
                case .receiving(_, let bytes): progress = Progress(page: received.count + 1, bytes: bytes)
                case .page(_, let data): received.append(data)
                default: break
                }
            }
        } catch {
            failed = true
            report(error, received: received.count)
            if let failure = error as? ScanFailure, failure == .feederEmpty, !received.isEmpty { failed = false }
        }
        if !failed && !Task.isCancelled && !received.isEmpty {
            await submitCopy(received, settings: settings, printer: printer)
        }
        phase = .idle
        progress = nil
    }

    private func submitCopy(_ data: [Data], settings: CopySettings, printer: any PrinterClient) async {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("MFCDeskCopy-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        do {
            try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
            let adjustments = Adjustments(gamma: Self.gamma(forLighten: settings.lighten))
            let jobs = data.map { (data: $0, rotation: 0) }
            let processed = try await Self.renderAll(processor: dependencies.processor, jobs: jobs, base: adjustments, color: .gray)
            let urls = try await dependencies.writer.write(processed, as: .pdf, options: DocumentOptions(), to: temporary, name: "Copy")
            guard let url = urls.first else { throw CocoaError(.fileNoSuchFile) }
            let pdf = try Data(contentsOf: url)
            let options = ["copies": String(settings.copies), "media": "iso_a4_210x297mm"]
            copyJobID = try await printer.printPDF(pdf, jobName: "Copy", user: dependencies.userName, options: options)
        } catch {
            issue = Self.issue(for: error)
        }
    }

    @concurrent
    static func render(processor: any PageProcessor, data: Data, color: ScanColor,
                       adjustments: Adjustments) async -> ProcessedPage? {
        try? processor.process(data, color: color, adjustments: adjustments)
    }

    @concurrent
    static func renderAll(processor: any PageProcessor, jobs: [(data: Data, rotation: Int)], base: Adjustments,
                          color: ScanColor) async throws -> [ProcessedPage] {
        try jobs.map { job in
            var adjustments = base
            adjustments.rotation = job.rotation
            adjustments.crop = nil
            return try processor.process(job.data, color: color, adjustments: adjustments)
        }
    }

    static func thumbnail(for data: Data) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 240,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
}
