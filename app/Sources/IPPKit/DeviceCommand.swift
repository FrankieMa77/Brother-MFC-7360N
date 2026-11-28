import Foundation

public enum DeviceCommand: Sendable, Equatable {
    case reportLevels
    case setDefault(variable: String, value: String)

    public static let documentFormat = "application/vnd.cups-command"

    public func body() throws -> Data {
        switch self {
        case .reportLevels:
            return Data("#CUPS-COMMAND\nReportLevels\n".utf8)
        case .setDefault(let variable, let value):
            guard Self.isAllowed(variable: variable, value: value) else {
                throw IPPError.invalidRequest("device default")
            }
            return Data("#CUPS-COMMAND\nSetDefault \(variable) \(value)\n".utf8)
        }
    }

    public static func isAllowed(variable: String, value: String) -> Bool {
        switch variable {
        case "POWERSAVETIME": return canonicalInteger(value, in: 0...210)
        case "DENSITY": return canonicalInteger(value, in: -6...6)
        case "POWERSAVE", "ECONOMODE": return value == "ON" || value == "OFF"
        default: return false
        }
    }

    private static func canonicalInteger(_ text: String, in range: ClosedRange<Int>) -> Bool {
        guard let number = Int(text), String(number) == text else { return false }
        return range.contains(number)
    }
}
