import Foundation
import MFCCore

public enum IPPRequests {
    public static let jobsRequestedAttributes = [
        "job-id", "job-name", "job-state", "job-state-reasons", "job-originating-user-name",
        "job-media-sheets-completed", "time-at-creation", "time-at-completed",
    ]

    static let keywordJobOptions: Set<String> = [
        "sides", "media", "media-source", "media-type", "output-bin", "print-color-mode",
    ]
    static let integerJobOptions: Set<String> = ["copies", "number-up", "job-priority"]

    public static func operationGroup(printerURI: String, user: String, extra: [IPPAttribute] = []) -> IPPGroup {
        IPPGroup(tag: IPPGroup.operation, attributes: [
            IPPAttribute("attributes-charset", .charset("utf-8")),
            IPPAttribute("attributes-natural-language", .naturalLanguage("en")),
            IPPAttribute("printer-uri", .uri(printerURI)),
            IPPAttribute("requesting-user-name", .name(user)),
        ] + extra)
    }

    public static let cupsGetPrinters: UInt16 = 0x4002

    public static func cupsGetPrinters(requestID: Int32) -> IPPMessage {
        IPPMessage(code: cupsGetPrinters, requestID: requestID, groups: [
            IPPGroup(tag: IPPGroup.operation, attributes: [
                IPPAttribute("attributes-charset", .charset("utf-8")),
                IPPAttribute("attributes-natural-language", .naturalLanguage("en")),
                IPPAttribute("requested-attributes", [
                    IPPValue.keyword("printer-name"), .keyword("device-uri"), .keyword("printer-make-and-model"),
                ]),
            ]),
        ])
    }

    public static let cupsGetPPD: UInt16 = 0x400F

    public static func cupsGetPPD(requestID: Int32, printerURI: String) -> IPPMessage {
        IPPMessage(code: cupsGetPPD, requestID: requestID, groups: [
            IPPGroup(tag: IPPGroup.operation, attributes: [
                IPPAttribute("attributes-charset", .charset("utf-8")),
                IPPAttribute("attributes-natural-language", .naturalLanguage("en")),
                IPPAttribute("printer-uri", .uri(printerURI)),
            ]),
        ])
    }

    public static func getPrinterAttributes(requestID: Int32, printerURI: String, user: String) -> IPPMessage {
        IPPMessage(code: IPPOperation.getPrinterAttributes, requestID: requestID, groups: [
            operationGroup(printerURI: printerURI, user: user, extra: [
                IPPAttribute("requested-attributes", .keyword("all")),
            ]),
        ])
    }

    public static func getJobs(requestID: Int32, printerURI: String, user: String, which: JobFilter) -> IPPMessage {
        let whichJobs: String
        switch which {
        case .active: whichJobs = "not-completed"
        case .completed: whichJobs = "completed"
        case .all: whichJobs = "all"
        }
        return IPPMessage(code: IPPOperation.getJobs, requestID: requestID, groups: [
            operationGroup(printerURI: printerURI, user: user, extra: [
                IPPAttribute("which-jobs", .keyword(whichJobs)),
                IPPAttribute("my-jobs", .boolean(false)),
                IPPAttribute("requested-attributes", jobsRequestedAttributes.map { IPPValue.keyword($0) }),
            ]),
        ])
    }

    public static func cancelJob(requestID: Int32, printerURI: String, user: String, jobID: Int) throws -> IPPMessage {
        guard jobID > 0, jobID <= Int(Int32.max) else { throw IPPError.invalidRequest("job id") }
        return IPPMessage(code: IPPOperation.cancelJob, requestID: requestID, groups: [
            operationGroup(printerURI: printerURI, user: user, extra: [
                IPPAttribute("job-id", .integer(Int32(jobID))),
            ]),
        ])
    }

    public static func commandJob(requestID: Int32, printerURI: String, user: String,
                                  command: DeviceCommand) throws -> IPPMessage {
        IPPMessage(code: IPPOperation.printJob, requestID: requestID, groups: [
            operationGroup(printerURI: printerURI, user: user, extra: [
                IPPAttribute("job-name", .name("MFC Desk command")),
                IPPAttribute("document-format", .mimeMediaType(DeviceCommand.documentFormat)),
            ]),
        ], payload: try command.body())
    }

    public static func printJob(requestID: Int32, printerURI: String, user: String, jobName: String, document: Data,
                                options: [String: String]) -> IPPMessage {
        var groups = [
            operationGroup(printerURI: printerURI, user: user, extra: [
                IPPAttribute("job-name", .name(jobName)),
                IPPAttribute("document-format", .mimeMediaType("application/pdf")),
            ]),
        ]
        if !options.isEmpty {
            let attributes = options.keys.sorted().map { key -> IPPAttribute in
                let value = options[key] ?? ""
                if integerJobOptions.contains(key), let number = Int32(value) {
                    return IPPAttribute(key, .integer(number))
                }
                if keywordJobOptions.contains(key) { return IPPAttribute(key, .keyword(value)) }
                return IPPAttribute(key, .name(value))
            }
            groups.append(IPPGroup(tag: IPPGroup.job, attributes: attributes))
        }
        return IPPMessage(code: IPPOperation.printJob, requestID: requestID, groups: groups, payload: document)
    }
}
