import Foundation
import MFCCore

public enum SetupValidation {
    public static let deviceURIPrefix = "usb://Brother/MFC-7360N"

    public static func isValidQueueName(_ name: String) -> Bool {
        let scalars = Array(name.unicodeScalars)
        guard (1...127).contains(scalars.count), isAlphanumeric(scalars[0]) else { return false }
        return scalars.dropFirst().allSatisfy { isAlphanumeric($0) || $0 == "." || $0 == "-" }
    }

    public static func isValidDeviceURI(_ uri: String) -> Bool {
        guard uri.hasPrefix(deviceURIPrefix) else { return false }
        let rest = uri.dropFirst(deviceURIPrefix.count)
        if rest.isEmpty { return true }
        guard rest.first == "?" else { return false }
        return rest.dropFirst().unicodeScalars.allSatisfy { isAlphanumeric($0) || "=&._%+-".unicodeScalars.contains($0) }
    }

    public static func isCandidateURI(_ uri: String) -> Bool {
        uri.hasPrefix(deviceURIPrefix)
    }

    public static func validate(_ plan: SetupPlan) throws {
        if plan.action != .uninstall {
            guard isValidQueueName(plan.queue) else { throw SetupError.invalidQueueName(plan.queue) }
        }
        if let uri = plan.deviceURI, !isValidDeviceURI(uri) {
            throw SetupError.invalidDeviceURI(uri)
        }
    }

    public static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let left = lhs.split(separator: ".").map { Int($0) ?? 0 }
        let right = rhs.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(left.count, right.count) {
            let a = index < left.count ? left[index] : 0
            let b = index < right.count ? right[index] : 0
            if a != b { return a < b ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }

    private static func isAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
        (scalar.value >= 0x30 && scalar.value <= 0x39) || (scalar.value >= 0x41 && scalar.value <= 0x5A)
            || (scalar.value >= 0x61 && scalar.value <= 0x7A) || scalar == "_"
    }
}

public enum SetupError: Error, Sendable, Equatable {
    case invalidQueueName(String)
    case invalidDeviceURI(String)
}
