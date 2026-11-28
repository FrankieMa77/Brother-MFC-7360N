import Foundation
import LocalScanKit

struct AppBundle: Sendable, Equatable {
    static let licenseFiles = ["LICENSE", "THIRD-PARTY-NOTICES.md"]

    var root: URL

    init(root: URL = Bundle.main.bundleURL) {
        self.root = root
    }

    var helperURL: URL { root.appendingPathComponent("Contents/Helpers/\(LocalScanKit.helperName)") }

    var setupDirectory: URL { root.appendingPathComponent("Contents/Resources/setup") }

    var setupScriptURL: URL { setupDirectory.appendingPathComponent("setup.sh") }

    var licensesDirectory: URL { root.appendingPathComponent("Contents/Resources/Licenses") }

    func licenseURL(_ name: String) -> URL { licensesDirectory.appendingPathComponent(name) }

    func bundledVersion() -> String {
        let text = (try? String(contentsOf: setupDirectory.appendingPathComponent("version"), encoding: .utf8)) ?? ""
        let first = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let trimmed = first.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "0" : trimmed
    }

    func licenseDocuments() -> [LicenseDocument] {
        Self.licenseFiles.map { name in
            LicenseDocument(name: name, text: try? String(contentsOf: licenseURL(name), encoding: .utf8))
        }
    }
}

struct LicenseDocument: Sendable, Equatable, Identifiable {
    var name: String
    var text: String?
    var id: String { name }
}

enum AboutInfo {
    static let author = "FrankieMa77"
    static let repositoryURL = URL(string: "https://github.com/FrankieMa77/Brother-MFC-7360N") ?? URL(fileURLWithPath: "/")
}

struct InstallLocation: Sendable, Equatable {
    var path: String

    init(path: String) {
        self.path = path
    }

    init(bundle: Bundle = .main) {
        self.init(path: bundle.bundleURL.resolvingSymlinksInPath().path)
    }

    var isTranslocated: Bool { path.contains("/AppTranslocation/") }

    var isOnMountedVolume: Bool { path.hasPrefix("/Volumes/") }

    var needsMove: Bool { isTranslocated || isOnMountedVolume }
}
