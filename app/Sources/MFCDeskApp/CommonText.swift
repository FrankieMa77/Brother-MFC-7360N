import Foundation

enum CommonText {
    static let table = "Common"

    static func string(_ key: String, _ arguments: [String] = [], bundle: Bundle = .main) -> String {
        let template = bundle.localizedString(forKey: key, value: key, table: table)
        guard !arguments.isEmpty else { return template }
        return String(format: template, arguments: arguments.map { $0 as CVarArg })
    }

    static func versionLine(bundle: Bundle = .main) -> String {
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        return string("about.version", [version], bundle: bundle)
    }
}
