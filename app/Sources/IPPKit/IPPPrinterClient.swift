import Foundation
import MFCCore

public final class IPPPrinterClient: PrinterClient, Sendable {
    private let queue: String
    private let endpoint: URL
    private let transport: any HTTPTransport
    private let user: String
    private let counter: LockedValue<Int32>

    public init(queue: String = LocalQueue.defaultName, endpoint: URL = CUPSDefaultsStore.defaultLocalEndpoint ?? URL(fileURLWithPath: "/"),
                transport: any HTTPTransport = UnixSocketTransport(),
                user: String = NSUserName(), firstRequestID: Int32 = 1) {
        self.queue = queue
        self.endpoint = endpoint
        self.transport = transport
        self.user = user
        self.counter = LockedValue(firstRequestID)
    }

    private func nextRequestID() -> Int32 {
        counter.withLock { value in
            let current = value
            value = value == Int32.max ? 1 : value + 1
            return current
        }
    }

    private func printerURI() throws -> String {
        guard CUPSValidation.isValidName(queue) else { throw IPPError.invalidRequest("queue") }
        return "ipp://localhost/printers/\(queue)"
    }

    private func httpURL() throws -> URL {
        guard let url = LocalCUPS.queueURL(endpoint, queue: queue) else { throw IPPError.invalidRequest("queue") }
        return url
    }

    private func send(_ message: IPPMessage) async throws -> IPPMessage {
        let body = try IPPEncoder.encode(message)
        let response = try await transport.post(try httpURL(), body: body, contentType: "application/ipp")
        guard response.status == 200 else { throw IPPError.httpStatus(response.status) }
        let reply = try IPPDecoder.decode(response.body)
        guard reply.isSuccess else { throw IPPError.operationFailed(reply.code) }
        return reply
    }

    public func attributes() async throws -> PrinterAttributes {
        let reply = try await send(IPPRequests.getPrinterAttributes(
            requestID: nextRequestID(), printerURI: try printerURI(), user: user))
        return try IPPMapping.printerAttributes(from: reply)
    }

    public func jobs(which: JobFilter) async throws -> [PrintJob] {
        let reply = try await send(IPPRequests.getJobs(
            requestID: nextRequestID(), printerURI: try printerURI(), user: user, which: which))
        return IPPMapping.jobs(from: reply)
    }

    public func cancel(jobID: Int, user: String) async throws {
        _ = try await send(IPPRequests.cancelJob(
            requestID: nextRequestID(), printerURI: try printerURI(), user: user, jobID: jobID))
    }

    public func printPDF(_ data: Data, jobName: String, user: String, options: [String: String]) async throws -> Int {
        let reply = try await send(IPPRequests.printJob(
            requestID: nextRequestID(), printerURI: try printerURI(), user: user, jobName: jobName, document: data,
            options: options))
        guard let id = reply.group(IPPGroup.job)?.attribute("job-id")?.ints.first else {
            throw IPPError.missingAttribute("job-id")
        }
        return id
    }

    public func requestStatusRefresh(user: String) async throws {
        _ = try await send(IPPRequests.commandJob(
            requestID: nextRequestID(), printerURI: try printerURI(), user: user, command: .reportLevels))
    }

    public func setDeviceDefault(variable: String, value: String, user: String) async throws {
        _ = try await send(IPPRequests.commandJob(
            requestID: nextRequestID(), printerURI: try printerURI(), user: user,
            command: .setDefault(variable: variable, value: value)))
    }

    public func ppd() async throws -> PPDDocument {
        let url = try httpURL().appendingPathExtension("ppd")
        let response = try await transport.get(url)
        guard response.status == 200 else { throw IPPError.httpStatus(response.status) }
        let text = String(data: response.body, encoding: .utf8) ?? String(decoding: response.body, as: UTF8.self)
        return try PPDDocument.parse(text)
    }
}

enum IPPMapping {
    static func printerAttributes(from message: IPPMessage) throws -> PrinterAttributes {
        guard let group = message.group(IPPGroup.printer) else { throw IPPError.missingAttribute("printer group") }
        let state: PrinterState
        switch group.attribute("printer-state")?.ints.first {
        case 3: state = .idle
        case 4: state = .processing
        case 5: state = .stopped
        default: state = .unknown
        }
        return PrinterAttributes(
            name: group.attribute("printer-name")?.strings.first ?? "",
            makeAndModel: group.attribute("printer-make-and-model")?.strings.first ?? "",
            state: state,
            stateReasons: group.attribute("printer-state-reasons")?.strings ?? [],
            queuedJobCount: group.attribute("queued-job-count")?.ints.first ?? 0,
            markerLevels: group.attribute("marker-levels")?.ints ?? [],
            defaultMedia: group.attribute("media-default")?.strings.first ?? "",
            resolutions: (group.attribute("printer-resolution-supported")?.values ?? []).compactMap(resolutionText),
            uuid: group.attribute("printer-uuid")?.strings.first.map(stripUUIDPrefix),
            deviceStatus: deviceStatus(group),
            acceptsCommands: group.attribute("document-format-supported")?.strings.contains(DeviceCommand.documentFormat) ?? false
        )
    }

    static func deviceStatus(_ group: IPPGroup) -> DeviceStatus? {
        guard let attribute = group.attribute("marker-message"),
              var status = attribute.strings.lazy.compactMap({ DeviceStatus(markerMessage: $0) }).first else { return nil }
        if status.toner == .unknown, let level = group.attribute("marker-levels")?.ints.first {
            switch level {
            case -3: status.toner = .ok
            case 10: status.toner = .low
            case 0: status.toner = .empty
            default: break
            }
        }
        return status
    }

    static func stripUUIDPrefix(_ value: String) -> String {
        value.lowercased().hasPrefix("urn:uuid:") ? String(value.dropFirst("urn:uuid:".count)) : value
    }

    static func resolutionText(_ value: IPPValue) -> String? {
        guard case .resolution(let cross, let feed, let units) = value else { return nil }
        let suffix = units == 4 ? "dpcm" : "dpi"
        return cross == feed ? "\(cross)\(suffix)" : "\(cross)x\(feed)\(suffix)"
    }

    static func jobs(from message: IPPMessage) -> [PrintJob] {
        message.groups(IPPGroup.job).compactMap { group in
            guard let id = group.attribute("job-id")?.ints.first else { return nil }
            let state: JobState
            switch group.attribute("job-state")?.ints.first {
            case 3: state = .pending
            case 4: state = .held
            case 5: state = .processing
            case 6: state = .stopped
            case 7: state = .canceled
            case 8: state = .aborted
            case 9: state = .completed
            default: state = .unknown
            }
            return PrintJob(
                id: id,
                name: group.attribute("job-name")?.strings.first ?? "",
                user: group.attribute("job-originating-user-name")?.strings.first ?? "",
                state: state,
                sheets: group.attribute("job-media-sheets-completed")?.ints.first,
                createdAt: group.attribute("time-at-creation")?.ints.first.map { Date(timeIntervalSince1970: TimeInterval($0)) },
                completedAt: group.attribute("time-at-completed")?.ints.first.map { Date(timeIntervalSince1970: TimeInterval($0)) }
            )
        }
    }
}
