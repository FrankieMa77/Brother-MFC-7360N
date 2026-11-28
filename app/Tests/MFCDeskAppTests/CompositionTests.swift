import Foundation
import LocalScanKit
import MFCCore
import SetupFeature
import Testing
@testable import MFCDeskApp

struct FakeRegistry: USBDeviceRegistry {
    var present: Bool

    func containsDevice(vendorID: Int, productID: Int) -> Bool {
        present && vendorID == 0x04F9 && productID == 0x0270
    }
}

struct Sandbox {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("mfcdesk-app-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    var bundle: AppBundle { AppBundle(root: root.appendingPathComponent("MFC Desk.app")) }

    func write(_ relative: String, _ text: String, executable: Bool = false) throws {
        let url = bundle.root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        if executable { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path) }
    }

    func dependencies(location: InstallLocation = InstallLocation(path: "/Applications/MFC Desk.app"),
                      present: Bool = true) -> AppDependencies {
        Composition.makeDependencies(
            settings: AppSettingsStore(suiteName: "mfcdesk.tests.\(UUID().uuidString)"), userName: "user",
            profileDirectory: root.appendingPathComponent("profiles"), bundle: bundle, location: location,
            suppliesFile: root.appendingPathComponent("supplies.json"),
            saneConfigDirectory: root.appendingPathComponent("sane"), registry: FakeRegistry(present: present))
    }
}

@Suite struct CompositionTests {
    @Test func dependenciesWireEveryFeature() throws {
        let sandbox = try Sandbox()
        let dependencies = sandbox.dependencies()
        #expect(dependencies.scan.userName == "user")
        #expect(dependencies.printing.userName == "user")
        #expect(dependencies.printing.control != nil)
        #expect(dependencies.printing.supplies != nil)
        #expect(dependencies.presence.isConnected())
        #expect(FileManager.default.fileExists(atPath: sandbox.root.appendingPathComponent("sane").path))
    }

    @Test func scannerRunsTheBundledHelper() async throws {
        let sandbox = try Sandbox()
        try sandbox.write("Contents/Helpers/mfc7360n-scan", """
        #!/bin/sh
        printf '%s' '{"device":"MFC","sources":["flatbed"],"modes":["gray"],"resolutions":[300],"maxAreaMm":{"width":209.0,"height":290.0}}'
        """, executable: true)
        let capabilities = try await sandbox.dependencies().scanner.capabilities()
        #expect(capabilities.sources[.platen]?.colors == [.gray])
    }

    @Test func missingHelperReportsUnreachable() async throws {
        let sandbox = try Sandbox()
        await #expect(throws: ScanFailure.self) { _ = try await sandbox.dependencies().scanner.capabilities() }
    }

    @Test func setupUsesBundledScriptAndVersion() throws {
        let sandbox = try Sandbox()
        try sandbox.write("Contents/Resources/setup/version", "2.5.1\n")
        #expect(sandbox.bundle.bundledVersion() == "2.5.1")
        #expect(sandbox.bundle.setupScriptURL.path.hasSuffix("Contents/Resources/setup/setup.sh"))
        _ = sandbox.dependencies().setup
    }
}

@Suite struct AppBundleTests {
    @Test func versionFallsBackToZero() throws {
        let sandbox = try Sandbox()
        #expect(sandbox.bundle.bundledVersion() == "0")
        try sandbox.write("Contents/Resources/setup/version", "\n")
        #expect(sandbox.bundle.bundledVersion() == "0")
    }

    @Test func helperPathIsInsideHelpers() throws {
        let sandbox = try Sandbox()
        #expect(sandbox.bundle.helperURL.path.hasSuffix("MFC Desk.app/Contents/Helpers/mfc7360n-scan"))
    }

    @Test func licenseDocumentsReadBundledFiles() throws {
        let sandbox = try Sandbox()
        try sandbox.write("Contents/Resources/Licenses/LICENSE", "public domain")
        let documents = sandbox.bundle.licenseDocuments()
        #expect(documents.map(\.name) == ["LICENSE", "THIRD-PARTY-NOTICES.md"])
        #expect(documents[0].text == "public domain")
        #expect(documents[1].text == nil)
        #expect(documents[0].id == "LICENSE")
    }

    @Test func aboutInfoNamesAuthorAndRepository() {
        #expect(AboutInfo.author == "FrankieMa77")
        #expect(AboutInfo.repositoryURL.absoluteString == "https://github.com/FrankieMa77/Brother-MFC-7360N")
    }

    @Test func installLocationDetection() {
        #expect(!InstallLocation(path: "/Applications/MFC Desk.app").needsMove)
        #expect(!InstallLocation(path: "/Applications/Tools/MFC Desk.app").needsMove)
        #expect(InstallLocation(path: "/private/var/folders/x/AppTranslocation/ABC/d/MFC Desk.app").isTranslocated)
        #expect(InstallLocation(path: "/Volumes/MFC Desk 1.0.0/MFC Desk.app").isOnMountedVolume)
        #expect(InstallLocation(path: "/Volumes/MFC Desk 1.0.0/MFC Desk.app").needsMove)
        #expect(InstallLocation(path: "/private/var/folders/x/AppTranslocation/ABC/d/MFC Desk.app").needsMove)
        #expect(!InstallLocation().path.isEmpty)
    }

    @Test func commonTextLooksUpKeysAndFormats() {
        #expect(CommonText.string("no.such.key") == "no.such.key")
        #expect(CommonText.string("no.such.%@", ["x"]) == "no.such.x")
        #expect(!CommonText.versionLine().isEmpty)
    }
}

@MainActor
@Suite struct AppModelTests {
    @Test func destinationsAreUniqueAndComplete() {
        #expect(Destination.allCases == [.scan, .printer, .jobs, .setup, .about])
        #expect(Set(Destination.allCases.map(\.titleKey)).count == 5)
        #expect(Set(Destination.allCases.map(\.symbol)).count == 5)
        #expect(Destination.setup.id == .setup)
    }

    @Test func setupPresentationAndRefresh() throws {
        let model = AppModel(dependencies: try Sandbox().dependencies())
        #expect(model.current == .scan)
        model.selection = nil
        #expect(model.current == .scan)
        model.presentSetup()
        #expect(model.setupPresented)
        model.finishSetup(.cancelled)
        #expect(!model.setupPresented && model.refreshToken == 0)
        model.presentSetup()
        model.finishSetup(.completed)
        #expect(!model.setupPresented && model.refreshToken == 1)
    }

    @Test func moveNoticeShowsUntilDismissed() throws {
        let sandbox = try Sandbox()
        let moved = AppModel(dependencies: sandbox.dependencies(location: InstallLocation(path: "/Volumes/X/MFC Desk.app")))
        #expect(moved.showsMoveNotice)
        moved.dismissMoveNotice()
        #expect(!moved.showsMoveNotice)
        let installed = AppModel(dependencies: sandbox.dependencies())
        #expect(!installed.showsMoveNotice)
    }

    @Test func deviceUpdatesAreTracked() async throws {
        let model = AppModel(dependencies: try Sandbox().dependencies())
        #expect(model.deviceConnected == nil)
        let stream = AsyncStream<Bool> { continuation in
            continuation.yield(false)
            continuation.yield(true)
            continuation.finish()
        }
        await model.watchDevice(stream)
        #expect(model.deviceConnected == true)
    }

    @Test func liveWatchReportsPresence() async throws {
        let model = AppModel(dependencies: try Sandbox().dependencies(present: true))
        let task = Task { await model.watchDevice() }
        for _ in 0..<100 where model.deviceConnected == nil { try await Task.sleep(for: .milliseconds(20)) }
        task.cancel()
        #expect(model.deviceConnected == true)
    }

    @Test func licensesComeFromTheBundle() throws {
        let sandbox = try Sandbox()
        try sandbox.write("Contents/Resources/Licenses/THIRD-PARTY-NOTICES.md", "notices")
        let model = AppModel(dependencies: sandbox.dependencies())
        #expect(model.licenses().last?.text == "notices")
    }
}
