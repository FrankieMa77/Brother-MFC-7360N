import Foundation

public struct CUPSPrinterEntry: Sendable, Equatable {
    public var name: String
    public var deviceURI: String
    public var makeAndModel: String

    public init(name: String, deviceURI: String, makeAndModel: String = "") {
        self.name = name
        self.deviceURI = deviceURI
        self.makeAndModel = makeAndModel
    }
}

public enum LocalCUPS {
    static let clientErrorNotFound: UInt16 = 0x0406

    static func queueURL(_ endpoint: URL, queue: String) -> URL? {
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
        components?.path = "/printers/\(queue)"
        return components?.url
    }

    public static func printers(transport: any HTTPTransport = UnixSocketTransport(),
                                endpoint: URL = CUPSDefaultsStore.defaultLocalEndpoint ?? URL(fileURLWithPath: "/")) async throws -> [CUPSPrinterEntry] {
        let body = try IPPEncoder.encode(IPPRequests.cupsGetPrinters(requestID: 1))
        let response = try await transport.post(endpoint, body: body, contentType: "application/ipp")
        guard response.status == 200 else { throw IPPError.httpStatus(response.status) }
        let reply = try IPPDecoder.decode(response.body)
        if reply.code == clientErrorNotFound { return [] }
        guard reply.isSuccess else { throw IPPError.operationFailed(reply.code) }
        return reply.groups(IPPGroup.printer).compactMap { group in
            guard let name = group.attribute("printer-name")?.strings.first, !name.isEmpty,
                  let uri = group.attribute("device-uri")?.strings.first else { return nil }
            return CUPSPrinterEntry(name: name, deviceURI: uri,
                                    makeAndModel: group.attribute("printer-make-and-model")?.strings.first ?? "")
        }
    }

    public static func ppdText(queue: String, transport: any HTTPTransport = UnixSocketTransport(),
                               endpoint: URL = CUPSDefaultsStore.defaultLocalEndpoint ?? URL(fileURLWithPath: "/")) async -> String? {
        guard CUPSValidation.isValidName(queue),
              let url = queueURL(endpoint, queue: queue),
              let body = try? IPPEncoder.encode(IPPRequests.cupsGetPPD(requestID: 1, printerURI: "ipp://localhost/printers/\(queue)")),
              let response = try? await transport.post(url, body: body, contentType: "application/ipp"),
              response.status == 200,
              let reply = try? IPPDecoder.decode(response.body), reply.isSuccess, !reply.payload.isEmpty else { return nil }
        let text = String(decoding: reply.payload, as: UTF8.self)
        return text.hasPrefix("*PPD-Adobe") ? text : nil
    }
}
