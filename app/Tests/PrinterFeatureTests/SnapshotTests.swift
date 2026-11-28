import AppKit
import Foundation
import MFCCore
import SwiftUI
import Testing

@testable import PrinterFeature

@MainActor
@Suite(.serialized) struct SnapshotTests {
    private func compiledBundle(language: String) throws -> Bundle {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("printer-strings-\(UUID().uuidString)")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["xcstringstool", "compile", "--output-directory", output.path, Paths.catalog.path]
        try process.run()
        process.waitUntilExit()
        return try #require(Bundle(path: output.appendingPathComponent("\(language).lproj").path))
    }

    private func render<Content: View>(_ view: Content, size: CGSize, name: String) throws {
        _ = NSApplication.shared
        let hosting = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = hosting
        window.appearance = NSAppearance(named: .aqua)
        window.orderBack(nil)
        for _ in 0..<20 { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        hosting.layoutSubtreeIfNeeded()
        let rep = try #require(hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds))
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        let data = try #require(rep.representation(using: .png, properties: [:]))
        try FileManager.default.createDirectory(at: Paths.snapshots, withIntermediateDirectories: true)
        try data.write(to: Paths.snapshots.appendingPathComponent("\(name).png"))
        #expect(data.count > 5000)
    }

    private func scenario(
        language: String, name: String, reasons: [String] = ["none"], reachable: Bool = true,
        jobsOnly: Bool = false, control: (any QueueControl)? = nil, supplies: (any SuppliesStore)? = nil,
        deviceStatus: DeviceStatus? = nil, acceptsCommands: Bool = false
    ) async throws {
        PrinterText.bundle = try compiledBundle(language: language)
        defer { PrinterText.bundle = .main }
        let jobs = [
            PrintJob(id: 12, name: "Invoice.pdf", user: "user", state: .processing, createdAt: Date()),
            PrintJob(id: 11, name: "Report.docx", user: "other", state: .pending, createdAt: Date()),
            PrintJob(id: 13, name: "", user: "", state: .pending, createdAt: Date()),
            PrintJob(id: 10, name: "Test page", user: "user", state: .completed, sheets: 1, completedAt: Date()),
        ]
        let (model, printer, _) = try await makeModel(
            jobs: jobs, reasons: reasons, control: control, supplies: supplies,
            deviceStatus: deviceStatus, acceptsCommands: acceptsCommands)
        await printer.setReachable(reachable)
        await model.refresh()
        if jobsOnly {
            try render(NavigationStack { JobsRootView(model: model) }, size: CGSize(width: 620, height: 520), name: name)
        } else {
            try render(NavigationStack { PrinterRootView(model: model) }, size: CGSize(width: 620, height: 1080), name: name)
        }
    }

    @Test func readyEnglish() async throws {
        try await scenario(language: "en", name: "printer-ready-en", reasons: ["toner-low-warning"])
    }

    @Test func mediaEmptyRussian() async throws {
        try await scenario(language: "ru", name: "printer-media-empty-ru", reasons: ["media-empty"])
    }

    private static let statusFixture = DeviceStatus(
        code: 40000, display: "Bereit", online: true, toner: .low, pageCount: 10108,
        variables: ["ECONOMODE": "OFF", "DENSITY": "0", "POWERSAVETIME": "3"], checkedAt: Date().addingTimeInterval(-120))

    @Test func supplies() async throws {
        let supplies = FakeSupplies()
        await supplies.setState(SuppliesState(records: [
            SupplyRecord(part: .toner, modelID: "TN-2220", installedAtPage: 9000, installedAt: Date()),
        ]))
        try await scenario(
            language: "en", name: "printer-supplies-en", control: FakeControl(), supplies: supplies,
            deviceStatus: Self.statusFixture, acceptsCommands: true)
    }

    @Test func statusRows() async throws {
        try await scenario(
            language: "en", name: "printer-status-en", reasons: ["toner-low-warning"],
            deviceStatus: Self.statusFixture, acceptsCommands: true)
    }

    @Test func noQueue() async throws {
        try await scenario(language: "en", name: "printer-noqueue-en")
    }

    @Test func setUpPrinter() async throws {
        try await scenario(language: "en", name: "printer-setup-en", reachable: false)
    }

    @Test func jobsList() async throws {
        try await scenario(language: "en", name: "printer-jobs-en", jobsOnly: true)
    }
}
