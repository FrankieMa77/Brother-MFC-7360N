import Foundation
import MFCCore
import SwiftUI

public enum PrinterText {
    nonisolated(unsafe) public static var bundle: Bundle = .main

    public static let table = "Printer"

    static func lookup(_ key: String, in bundle: Bundle) -> String {
        bundle.localizedString(forKey: key, value: key, table: table)
    }

    static func string(_ key: String, _ arguments: [String] = []) -> String {
        format(lookup(key, in: bundle), arguments)
    }

    static func format(_ template: String, _ arguments: [String]) -> String {
        guard !arguments.isEmpty else { return template }
        return String(format: template, arguments: arguments.map { $0 as CVarArg })
    }
}

extension Text {
    init(printer key: LocalizedStringKey) {
        self.init(key, tableName: PrinterText.table, bundle: PrinterText.bundle)
    }
}

enum Message: Equatable, Sendable {
    case key(String, [String] = [])
    case verbatim(String)

    var catalogKey: String? {
        if case .key(let key, _) = self { return key }
        return nil
    }

    func resolved(in bundle: Bundle = PrinterText.bundle) -> String {
        switch self {
        case .key(let key, let arguments):
            PrinterText.format(PrinterText.lookup(key, in: bundle), arguments)
        case .verbatim(let text):
            text
        }
    }
}

enum Reasons {
    static let known: Set<String> = [
        "media-empty", "media-needed", "media-jam", "toner-low", "toner-empty", "cover-open", "door-open",
        "paused", "offline", "moving-to-paused", "shutdown", "connecting-to-device", "input-tray-missing",
        "marker-supply-low", "marker-supply-empty", "spool-area-full",
    ]

    static let severitySuffixes = ["-error", "-warning", "-report"]

    static func base(_ keyword: String) -> String {
        for suffix in severitySuffixes where keyword.hasSuffix(suffix) {
            return String(keyword.dropLast(suffix.count))
        }
        return keyword
    }

    static func messages(for keywords: [String]) -> [Message] {
        let cleaned = keywords.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let active = cleaned.filter { $0 != "none" }
        if active.isEmpty { return [.key("reason.none")] }
        return active.map { keyword in
            let name = base(keyword)
            return known.contains(name) ? .key("reason.\(name)") : .key("reason.unknown", [keyword])
        }
    }
}

enum OptionNames {
    static func option(_ option: PPDOption) -> Message {
        .key("option.\(option.keyword)")
    }

    static func choice(_ choice: PPDChoice, of option: PPDOption) -> Message {
        if option.keyword == "brlaserDensityAdjust" {
            return density(choice)
        }
        return .key("choice.\(option.keyword).\(choice.keyword)")
    }

    static func density(_ choice: PPDChoice) -> Message {
        guard let value = Int(choice.keyword) else { return .verbatim(choice.label) }
        let offset = value - 100
        if offset == 0 { return .key("choice.density.default") }
        let signed = offset > 0 ? "+\(offset)" : "\(offset)"
        return .key(offset < 0 ? "choice.density.lighter" : "choice.density.darker", [signed])
    }

    static func fallback(option: PPDOption, languageCode: String?) -> String {
        languageCode.flatMap { option.translations[$0] } ?? option.label
    }

    static func fallback(choice: PPDChoice, languageCode: String?) -> String {
        languageCode.flatMap { choice.translations[$0] } ?? choice.label
    }

    static func optionTitle(_ option: PPDOption) -> String {
        let message = Self.option(option)
        let resolved = message.resolved()
        if resolved == message.catalogKey {
            return fallback(option: option, languageCode: Locale.current.language.languageCode?.identifier)
        }
        return resolved
    }

    static func choiceTitle(_ choice: PPDChoice, of option: PPDOption) -> String {
        let message = Self.choice(choice, of: option)
        let resolved = message.resolved()
        if resolved == message.catalogKey {
            return fallback(choice: choice, languageCode: Locale.current.language.languageCode?.identifier)
        }
        return resolved
    }
}
