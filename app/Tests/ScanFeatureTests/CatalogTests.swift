import Foundation
import MFCCore
import Testing
@testable import ScanFeature

enum Paths {
    static let app = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let catalog = app.appendingPathComponent("AppResources/Scan.xcstrings")
    static let sources = app.appendingPathComponent("Sources/ScanFeature")
}

struct Catalog {
    var entries: [String: [String: String]]

    init() throws {
        let data = try Data(contentsOf: Paths.catalog)
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: Any])
        var result: [String: [String: String]] = [:]
        for (key, value) in strings {
            let localizations = (value as? [String: Any])?["localizations"] as? [String: Any] ?? [:]
            var perLanguage: [String: String] = [:]
            for (language, unit) in localizations {
                if let text = ((unit as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String {
                    perLanguage[language] = text
                }
            }
            result[key] = perLanguage
        }
        entries = result
    }
}

@Suite struct CatalogTests {
    @Test func everyKeyHasEnglishAndRussian() throws {
        let catalog = try Catalog()
        #expect(!catalog.entries.isEmpty)
        for (key, languages) in catalog.entries {
            #expect(!(languages["en"] ?? "").isEmpty, "missing en for \(key)")
            #expect(!(languages["ru"] ?? "").isEmpty, "missing ru for \(key)")
        }
    }

    @Test func catalogAndKeyEnumMatchExactly() throws {
        let catalog = try Catalog()
        let enumKeys = Set(ScanKey.allCases.map(\.rawValue))
        #expect(enumKeys.subtracting(catalog.entries.keys).isEmpty)
        #expect(Set(catalog.entries.keys).subtracting(enumKeys).isEmpty)
    }

    @Test func placeholdersMatchBetweenLanguages() throws {
        let catalog = try Catalog()
        for (key, languages) in catalog.entries {
            let en = languages["en"] ?? ""
            let ru = languages["ru"] ?? ""
            #expect(en.components(separatedBy: "%@").count == ru.components(separatedBy: "%@").count, "placeholders differ for \(key)")
        }
    }

    @Test func sourcesUseOnlyCatalogKeys() throws {
        let files = try FileManager.default.contentsOfDirectory(at: Paths.sources, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" && $0.lastPathComponent != "ScanKey.swift" }
        let literal = try Regex(#"Text\(\s*""#)
        let localized = try Regex(#"String\(localized"#)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(text.firstMatch(of: literal) == nil, "literal Text in \(file.lastPathComponent)")
            #expect(text.firstMatch(of: localized) == nil, "String(localized:) in \(file.lastPathComponent)")
        }
    }

    @Test func everyFailureHasADistinctKey() {
        let failures: [ScanFailure] = [.unreachable, .busy, .feederEmpty, .jamOrCoverOpen, .invalidTicket, .cancelled, .server(status: 502)]
        let keys = failures.map { ScanText.key(for: $0) }
        #expect(Set(keys).count == failures.count)
        #expect(keys.allSatisfy { $0.rawValue.hasPrefix("error.") })
    }

    @Test func noCommentsInSources() throws {
        let roots = [Paths.sources, Paths.app.appendingPathComponent("Tests/ScanFeatureTests")]
        let pattern = try Regex(#"^\s*(//|/\*)"#).anchorsMatchLineEndings()
        for root in roots {
            for file in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) where file.pathExtension == "swift" {
                let text = try String(contentsOf: file, encoding: .utf8)
                #expect(text.firstMatch(of: pattern) == nil, "comment in \(file.lastPathComponent)")
            }
        }
    }
}
