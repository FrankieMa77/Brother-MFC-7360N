import AppKit
import MFCCore
import SwiftUI
import Testing
@testable import ScanFeature

@MainActor
enum Snapshot {
    static let outputDirectory = Paths.app.deletingLastPathComponent().appendingPathComponent("build/ui-snapshots")

    static func compileCatalog() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ScanStrings-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["xcstringstool", "compile", "--output-directory", directory.path, Paths.catalog.path]
        try process.run()
        process.waitUntilExit()
        return directory
    }

    static func render(session: ScanSession, name: String, size: CGSize = CGSize(width: 1180, height: 760)) throws {
        let content = ScanContentView(session: session, showSave: .constant(false), showCopy: .constant(false), editorDraft: .constant(nil))
        try render(view: content, name: name, size: size)
    }

    static func render<Content: View>(view content: Content, name: String, size: CGSize) throws {
        _ = NSApplication.shared
        let hosting = NSHostingView(rootView: content.frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = hosting
        window.appearance = NSAppearance(named: .aqua)
        window.orderBack(nil)
        for _ in 0..<20 { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        hosting.layoutSubtreeIfNeeded()
        let rep = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        try png.write(to: outputDirectory.appendingPathComponent("\(name).png"))
        #expect(png.count > 5000)
    }
}

@MainActor
@Suite(.serialized) struct SnapshotTests {
    @Test func writeSnapshots() async throws {
        let strings = try Snapshot.compileCatalog()
        let english = Bundle(url: strings.appendingPathComponent("en.lproj"))
        let russian = Bundle(url: strings.appendingPathComponent("ru.lproj"))
        try #require(english != nil && russian != nil)
        for (language, bundle) in [("en", english!), ("ru", russian!)] {
            ScanText.bundle = bundle
            let suffix = language == "en" ? "" : "-ru"

            let empty = await makeSession(Harness())
            try Snapshot.render(session: empty, name: "scan-empty\(suffix)")

            let preview = await makeSession(Harness())
            preview.setPreview(data: TestImage.jpeg(width: 494, height: 686, seed: 3))
            preview.setSelection(CGRect(x: 0.12, y: 0.1, width: 0.62, height: 0.55))
            try Snapshot.render(session: preview, name: "scan-preview\(suffix)")

            let pages = await makeSession(Harness())
            for seed in 0..<3 { pages.appendPage(data: TestImage.jpeg(width: 620, height: 877, seed: seed)) }
            pages.selectPage(pages.pages[1].id)
            await pages.waitForPagePreview()
            try Snapshot.render(session: pages, name: "scan-pages\(suffix)")

            let failed = await makeSession(Harness())
            failed.issue = .scan(.jamOrCoverOpen)
            try Snapshot.render(session: failed, name: "scan-error\(suffix)")

            let feeder = await makeSession(Harness(scanner: FakeScanner(feeder: .pages(4), blank: [1, 3])))
            feeder.setSource(.feeder)
            feeder.setSkipBlank(true)
            var adjustments = feeder.profile.adjustments
            adjustments.autoCrop = true
            adjustments.deskew = true
            feeder.setAdjustments(adjustments)
            feeder.startScan()
            await feeder.finishScan()
            await feeder.waitForPagePreview()
            try Snapshot.render(session: feeder, name: "scan-inspector\(suffix)", size: CGSize(width: 1180, height: 980))

            let copy = await makeSession(Harness())
            copy.copySettings = CopySettings(copies: 2, source: .platen, lighten: 0.3)
            try Snapshot.render(view: CopySheet(session: copy, isPresented: .constant(true)), name: "scan-copy\(suffix)", size: CGSize(width: 440, height: 420))
        }
        ScanText.bundle = .main
    }
}
