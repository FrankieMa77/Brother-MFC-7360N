import Foundation
import MFCCore

public enum DeviceCondition: String, Sendable, Equatable {
    case ready, sleeping, tonerLow, tonerEnd, coverOpen, outOfPaper, paperJam, other
}

public enum StatusCode {
    public static let table: [(codes: ClosedRange<Int>, condition: DeviceCondition)] = [
        (40000...40000, .sleeping),
        (10001...10001, .ready),
        (10023...10027, .ready),
        (10006...10006, .tonerLow),
        (40038...40038, .tonerLow),
        (40309...40310, .tonerEnd),
        (40021...40021, .coverOpen),
        (40022...40022, .paperJam),
        (41000...41999, .outOfPaper),
        (42000...42999, .paperJam),
    ]

    public static let tonerEndWords = ["replace", "empty", "end", "leer", "ersetz", "wechsel", "austausch", "замен", "пуст"]

    public static func condition(code: Int?, display: String?) -> DeviceCondition {
        if let code, let row = table.first(where: { $0.codes.contains(code) }) { return row.condition }
        if let lower = display?.lowercased(), lower.contains("toner") || lower.contains("тонер"),
           tonerEndWords.contains(where: { lower.contains($0) }) {
            return .tonerEnd
        }
        return .other
    }

    public static func toner(for condition: DeviceCondition) -> TonerState {
        switch condition {
        case .ready, .sleeping: .ok
        case .tonerLow: .low
        case .tonerEnd: .empty
        default: .unknown
        }
    }

    public static func markerLevel(for toner: TonerState) -> Int {
        switch toner {
        case .ok: -3
        case .low: 10
        case .empty: 0
        case .unknown: -1
        }
    }
}

extension PJLReply {
    public var condition: DeviceCondition { StatusCode.condition(code: code, display: display) }

    public func deviceStatus(checkedAt: Date?) -> DeviceStatus {
        var status = DeviceStatus()
        status.code = code
        status.display = display
        status.online = online
        status.toner = StatusCode.toner(for: condition)
        status.pageCount = pageCount
        status.checkedAt = checkedAt
        for (_, name) in DeviceStatus.variableKeys {
            if let variable = variable(name), !variable.value.isEmpty { status.variables[name] = variable.value }
        }
        return status
    }

    public func stderrLines(checkedAt: Date) -> [String] {
        let status = deviceStatus(checkedAt: checkedAt)
        var lines: [String] = []
        switch status.toner {
        case .ok: lines.append("STATE: -toner-low-warning,toner-empty-error")
        case .low: lines.append("STATE: +toner-low-warning"); lines.append("STATE: -toner-empty-error")
        case .empty: lines.append("STATE: +toner-empty-error"); lines.append("STATE: -toner-low-warning")
        case .unknown: break
        }
        lines.append("ATTR: marker-levels=\(StatusCode.markerLevel(for: status.toner)) marker-message=\"\(status.markerMessage)\"")
        return lines
    }
}
