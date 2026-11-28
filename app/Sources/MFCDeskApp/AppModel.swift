import Foundation
import MFCCore
import Observation
import SetupFeature

enum Destination: String, CaseIterable, Identifiable {
    case scan, printer, jobs, setup, about

    var id: Destination { self }

    var titleKey: String {
        switch self {
        case .scan: "sidebar.scan"
        case .printer: "sidebar.printer"
        case .jobs: "sidebar.jobs"
        case .setup: "sidebar.setup"
        case .about: "sidebar.about"
        }
    }

    var symbol: String {
        switch self {
        case .scan: "scanner"
        case .printer: "printer"
        case .jobs: "list.bullet.rectangle"
        case .setup: "wrench.and.screwdriver"
        case .about: "info.circle"
        }
    }
}

@MainActor
@Observable
final class AppModel {
    var selection: Destination? = .scan
    var setupPresented = false
    var licensesPresented = false
    private(set) var refreshToken = 0
    private(set) var deviceConnected: Bool?
    private(set) var moveNoticeDismissed = false

    let dependencies: AppDependencies

    init(dependencies: AppDependencies) {
        self.dependencies = dependencies
    }

    var showsMoveNotice: Bool { dependencies.location.needsMove && !moveNoticeDismissed }

    var current: Destination { selection ?? .scan }

    func presentSetup() {
        setupPresented = true
    }

    func finishSetup(_ outcome: SetupOutcome) {
        setupPresented = false
        if outcome == .completed { refreshToken += 1 }
    }

    func dismissMoveNotice() {
        moveNoticeDismissed = true
    }

    func watchDevice(_ updates: AsyncStream<Bool>) async {
        for await connected in updates { deviceConnected = connected }
    }

    func watchDevice() async {
        await watchDevice(dependencies.presence.updates())
    }

    func licenses() -> [LicenseDocument] {
        dependencies.bundle.licenseDocuments()
    }
}
