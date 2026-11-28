import Foundation
import MFCCore

enum HelperExit {
    static func failure(for code: Int32) -> ScanFailure? {
        switch code {
        case 0: return nil
        case 10: return .unreachable
        case 11: return .busy
        case 12: return .feederEmpty
        case 13: return .jamOrCoverOpen
        case 14: return .cancelled
        default: return .server(status: Int(code))
        }
    }

    static let protocolViolation = ScanFailure.server(status: 500)
    static let silenceTimeout = ScanFailure.server(status: 408)

    static func signalFailure(_ signal: Int32) -> ScanFailure {
        .server(status: 128 + Int(signal))
    }
}
