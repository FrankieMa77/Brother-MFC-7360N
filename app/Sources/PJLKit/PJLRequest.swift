import Foundation

public enum PJL {
    public static let uel = "\u{1B}%-12345X"
    public static let queries = ["@PJL INFO STATUS", "@PJL INFO PAGECOUNT", "@PJL INFO VARIABLES"]

    public static func request(writes: [SettingWrite] = []) -> Data {
        var text = uel
        for write in writes { text += "@PJL DEFAULT \(write.name)=\(write.value)\r\n" }
        for query in queries { text += query + "\r\n" }
        text += uel
        return Data(text.utf8)
    }
}

public struct SettingWrite: Equatable, Sendable {
    public enum Rule: Sendable {
        case integer(ClosedRange<Int>)
        case onOff
    }

    public static let whitelist: [String: Rule] = [
        "POWERSAVETIME": .integer(0...210),
        "POWERSAVE": .onOff,
        "ECONOMODE": .onOff,
        "DENSITY": .integer(-6...6),
    ]

    public let name: String
    public let value: String

    public init?(name: String, value: String) {
        guard let rule = SettingWrite.whitelist[name] else { return nil }
        switch rule {
        case .onOff:
            let upper = value.uppercased()
            guard upper == "ON" || upper == "OFF" else { return nil }
            self.value = upper
        case .integer(let range):
            let digits = value.hasPrefix("-") ? String(value.dropFirst()) : value
            guard !digits.isEmpty, digits.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }), digits.count <= 4,
                  let number = Int(value), range.contains(number) else { return nil }
            self.value = String(number)
        }
        self.name = name
    }
}

public enum FilterCommand: Equatable, Sendable {
    case report
    case setDefault(SettingWrite)
    case rejected(String)

    public static func parse(_ text: String) -> [FilterCommand] {
        var commands: [FilterCommand] = []
        for line in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
            let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard let first = tokens.first, !first.hasPrefix("#") else { continue }
            switch first {
            case "ReportLevels", "ReportStatus":
                commands.append(.report)
            case "SetDefault":
                if tokens.count == 3, let write = SettingWrite(name: tokens[1], value: tokens[2]) {
                    commands.append(.setDefault(write))
                } else {
                    commands.append(.rejected(tokens.dropFirst().joined(separator: " ")))
                }
            default:
                continue
            }
        }
        return commands
    }
}
