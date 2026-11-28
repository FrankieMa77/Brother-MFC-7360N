import Foundation
import MFCCore

public enum LocalQueueControlError: Error, Sendable, Equatable {
    case invalidQueueName(String)
    case invalidDescription
    case invalidJobID(Int)
    case jobNotOnQueue(Int)
    case ppdUnavailable
    case commandFailed(tool: String, status: Int32, message: String)
}

public struct LocalQueueControl: QueueControl {
    public static let lpadmin = "/usr/sbin/lpadmin"
    public static let cupsenable = "/usr/sbin/cupsenable"
    public static let cupsdisable = "/usr/sbin/cupsdisable"
    public static let cancel = "/usr/bin/cancel"
    public static let environment = ["LC_ALL": "C"]

    private let queue: String
    private let launcher: any ProcessLauncher
    private let transport: any HTTPTransport
    private let localEndpoint: URL
    private let user: String

    public init(queue: String = LocalQueue.defaultName,
                launcher: any ProcessLauncher = SystemProcessLauncher(),
                localSocketPath: String = UnixSocketTransport.defaultPath,
                transport: (any HTTPTransport)? = nil,
                localEndpoint: URL = CUPSDefaultsStore.defaultLocalEndpoint ?? URL(fileURLWithPath: "/"),
                user: String = NSUserName()) {
        self.queue = queue
        self.launcher = launcher
        self.transport = transport ?? UnixSocketTransport(path: localSocketPath)
        self.localEndpoint = localEndpoint
        self.user = user
    }

    public func setDescription(info: String?, location: String?) async throws {
        try requireQueue()
        guard info != nil || location != nil else { throw LocalQueueControlError.invalidDescription }
        var arguments = ["-p", queue]
        if let info {
            guard Self.isValidDescription(info) else { throw LocalQueueControlError.invalidDescription }
            arguments += ["-D", info]
        }
        if let location {
            guard Self.isValidDescription(location) else { throw LocalQueueControlError.invalidDescription }
            arguments += ["-L", location]
        }
        try await run(Self.lpadmin, arguments)
    }

    public func pauseQueue() async throws {
        try requireQueue()
        try await run(Self.cupsdisable, [queue])
    }

    public func resumeQueue() async throws {
        try requireQueue()
        try await run(Self.cupsenable, [queue])
    }

    public func cancelJob(id: Int) async throws {
        try requireQueue()
        guard id > 0, id <= Int(Int32.max) else { throw LocalQueueControlError.invalidJobID(id) }
        guard let url = LocalCUPS.queueURL(localEndpoint, queue: queue) else { throw LocalQueueControlError.ppdUnavailable }
        let request = IPPRequests.getJobs(
            requestID: 1, printerURI: "ipp://localhost/printers/\(queue)", user: user, which: .active)
        let response = try await transport.post(url, body: try IPPEncoder.encode(request), contentType: "application/ipp")
        guard response.status == 200 else { throw IPPError.httpStatus(response.status) }
        let reply = try IPPDecoder.decode(response.body)
        guard reply.isSuccess else { throw IPPError.operationFailed(reply.code) }
        guard IPPMapping.jobs(from: reply).contains(where: { $0.id == id }) else {
            throw LocalQueueControlError.jobNotOnQueue(id)
        }
        try await run(Self.cancel, ["\(queue)-\(id)"])
    }

    static func isValidDescription(_ text: String) -> Bool {
        guard (1...127).contains(text.utf8.count) else { return false }
        return text.unicodeScalars.allSatisfy { scalar in
            scalar.properties.generalCategory != .control && scalar.properties.generalCategory != .format
                && scalar.properties.generalCategory != .lineSeparator && scalar.properties.generalCategory != .paragraphSeparator
        }
    }

    private func requireQueue() throws {
        guard CUPSValidation.isValidName(queue) else { throw LocalQueueControlError.invalidQueueName(queue) }
    }

    private func run(_ executable: String, _ arguments: [String]) async throws {
        let result = try await launcher.run(executable: executable, arguments: arguments, environment: Self.environment)
        guard result.exitCode == 0 else {
            throw LocalQueueControlError.commandFailed(
                tool: (executable as NSString).lastPathComponent, status: result.exitCode,
                message: result.standardError.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}
