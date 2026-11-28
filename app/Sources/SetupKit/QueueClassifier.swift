import Foundation
import MFCCore

public enum QueueClassifier {
    public static let nativeFilterPrefix = "/Library/Printers/MFCDesk/"
    public static let vendorFilterPrefix = "/Library/Printers/Brother/"

    public static func classify(ppd: String?) -> (driver: QueueDriverClass, name: String) {
        guard let ppd else { return (.other, "") }
        let name = nickName(ppd)
        let programs = filterPrograms(ppd)
        if programs.contains(where: { $0.hasPrefix(nativeFilterPrefix) }) { return (.native, name) }
        if programs.contains(where: isVendorProgram) { return (.vendorIntel, name) }
        return (.other, name)
    }

    public static func nickName(_ ppd: String) -> String {
        for line in ppd.split(whereSeparator: \.isNewline) where line.hasPrefix("*NickName:") {
            return quoted(String(line)) ?? ""
        }
        return ""
    }

    static func filterPrograms(_ ppd: String) -> [String] {
        ppd.split(whereSeparator: \.isNewline).compactMap { line in
            guard line.hasPrefix("*cupsFilter:") || line.hasPrefix("*cupsFilter2:"),
                  let value = quoted(String(line)),
                  let program = value.split(whereSeparator: { $0 == " " || $0 == "\t" }).last,
                  program != "-" else { return nil }
            return String(program)
        }
    }

    static func isVendorProgram(_ program: String) -> Bool {
        if program.hasPrefix(vendorFilterPrefix) { return true }
        let last = program.split(separator: "/").last.map(String.init) ?? program
        return last.lowercased().hasPrefix("brother") || last.lowercased().hasPrefix("brlpdwrapper")
    }

    static func quoted(_ line: String) -> String? {
        guard let first = line.firstIndex(of: "\"") else { return nil }
        let rest = line[line.index(after: first)...]
        guard let last = rest.lastIndex(of: "\"") else { return nil }
        return String(rest[rest.startIndex..<last])
    }
}
