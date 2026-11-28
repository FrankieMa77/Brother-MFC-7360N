import Foundation
import MFCCore

public enum CUPSError: Error, Sendable, Equatable {
    case invalidName(String)
    case usbQueueProtected(String)
    case invalidOption(String)
    case invalidChoice(option: String, choice: String)
    case commandFailed(tool: String, status: Int32, message: String)
}

public enum CUPSValidation {
    public static func isValidName(_ name: String) -> Bool {
        let scalars = Array(name.unicodeScalars)
        guard (1...127).contains(scalars.count) else { return false }
        func alphanumeric(_ scalar: Unicode.Scalar) -> Bool {
            (scalar.value >= 0x30 && scalar.value <= 0x39) || (scalar.value >= 0x41 && scalar.value <= 0x5A)
                || (scalar.value >= 0x61 && scalar.value <= 0x7A) || scalar == "_"
        }
        guard alphanumeric(scalars[0]) else { return false }
        return scalars.dropFirst().allSatisfy { alphanumeric($0) || $0 == "." || $0 == "-" }
    }

    static func isValidToken(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars)
        guard (1...255).contains(scalars.count) else { return false }
        return scalars.allSatisfy { scalar in
            (scalar.value >= 0x30 && scalar.value <= 0x39) || (scalar.value >= 0x41 && scalar.value <= 0x5A)
                || (scalar.value >= 0x61 && scalar.value <= 0x7A) || "_.+-".unicodeScalars.contains(scalar)
        }
    }
}

public enum CUPSParsing {
    static let brotherFilterPrefix = "/Library/Printers/Brother/"

    public static func ppdNickName(_ ppd: String) -> String {
        for line in ppd.split(whereSeparator: \.isNewline) where line.hasPrefix("*NickName:") {
            return quotedValue(String(line)) ?? ""
        }
        return ""
    }

    public static func runsBrotherFilter(_ ppd: String) -> Bool {
        ppd.split(whereSeparator: \.isNewline).contains { line in
            guard line.hasPrefix("*cupsFilter:") || line.hasPrefix("*cupsFilter2:"),
                  let value = quotedValue(String(line)),
                  let program = value.split(whereSeparator: { $0 == " " || $0 == "\t" }).last else { return false }
            return program != "-" && program.hasPrefix(brotherFilterPrefix)
        }
    }

    static func quotedValue(_ line: String) -> String? {
        guard let first = line.firstIndex(of: "\"") else { return nil }
        let rest = line[line.index(after: first)...]
        guard let last = rest.lastIndex(of: "\"") else { return nil }
        return String(rest[rest.startIndex..<last])
    }

    public static func parseListedDefaults(_ output: String) -> [String: String] {
        var result: [String: String] = [:]
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            guard let colon = line.firstIndex(of: ":") else { continue }
            let head = line[line.startIndex..<colon]
            let keyword = String(head.split(separator: "/", maxSplits: 1).first ?? "")
            guard !keyword.isEmpty else { continue }
            let choices = line[line.index(after: colon)...].split(separator: " ")
            if let chosen = choices.first(where: { $0.hasPrefix("*") }) {
                result[keyword] = String(chosen.dropFirst())
            }
        }
        return result
    }
}

public struct CUPSDefaultsStore: QueueDefaultsStore {
    public static let lpoptions = "/usr/bin/lpoptions"
    public static let lpadmin = "/usr/sbin/lpadmin"
    public static let environment = ["LC_ALL": "C"]

    public static let defaultLocalEndpoint = URL(string: "http://localhost/")

    private let launcher: any ProcessLauncher
    private let transport: any HTTPTransport
    private let ppdFileReader: @Sendable (String) -> String?
    private let localEndpoint: URL
    private let ppdProvider: @Sendable (String) async throws -> PPDDocument

    public init(launcher: any ProcessLauncher = SystemProcessLauncher(),
                localSocketPath: String = UnixSocketTransport.defaultPath, transport: (any HTTPTransport)? = nil,
                ppdFileReader: @escaping @Sendable (String) -> String? = CUPSDefaultsStore.readInstalledPPD,
                localEndpoint: URL = CUPSDefaultsStore.defaultLocalEndpoint ?? URL(fileURLWithPath: "/"),
                ppdProvider: @escaping @Sendable (String) async throws -> PPDDocument) {
        self.launcher = launcher
        self.transport = transport ?? UnixSocketTransport(path: localSocketPath)
        self.ppdFileReader = ppdFileReader
        self.localEndpoint = localEndpoint
        self.ppdProvider = ppdProvider
    }

    public init(launcher: any ProcessLauncher = SystemProcessLauncher(),
                localSocketPath: String = UnixSocketTransport.defaultPath, transport: (any HTTPTransport)? = nil,
                ppdFileReader: @escaping @Sendable (String) -> String? = CUPSDefaultsStore.readInstalledPPD,
                localEndpoint: URL = CUPSDefaultsStore.defaultLocalEndpoint ?? URL(fileURLWithPath: "/"),
                printer: any PrinterClient) {
        self.init(launcher: launcher, localSocketPath: localSocketPath, transport: transport,
                  ppdFileReader: ppdFileReader, localEndpoint: localEndpoint,
                  ppdProvider: { _ in try await printer.ppd() })
    }

    public func localQueues() async throws -> [LocalQueue] {
        var queues: [LocalQueue] = []
        for entry in try await LocalCUPS.printers(transport: transport, endpoint: localEndpoint) {
            var queue = LocalQueue(name: entry.name, deviceURI: entry.deviceURI, makeAndModel: entry.makeAndModel)
            if let ppd = await queuePPD(entry.name) {
                queue.ppdNickName = CUPSParsing.ppdNickName(ppd)
                queue.runsBrotherFilter = CUPSParsing.runsBrotherFilter(ppd)
                queue.ppdDefaults = (try? PPDDocument.parse(ppd))?.defaults ?? [:]
            }
            queues.append(queue)
        }
        return queues
    }

    public static let readInstalledPPD: @Sendable (String) -> String? = { name in
        try? String(contentsOfFile: "/etc/cups/ppd/\(name).ppd", encoding: .utf8)
    }

    private func queuePPD(_ name: String) async -> String? {
        guard CUPSValidation.isValidName(name) else { return nil }
        if let text = await fetchPPDOverIPP(name) { return text }
        return ppdFileReader(name)
    }

    private func fetchPPDOverIPP(_ name: String) async -> String? {
        await LocalCUPS.ppdText(queue: name, transport: transport, endpoint: localEndpoint)
    }

    public func userDefaults(queue: String) async throws -> [String: String] {
        try requireName(queue)
        let listing = try await run(Self.lpoptions, ["-p", queue, "-l"])
        return CUPSParsing.parseListedDefaults(listing.standardOutput)
    }

    public func setUserDefault(queue: String, option: String, choice: String) async throws {
        try await validate(queue: queue, option: option, choice: choice)
        _ = try await run(Self.lpoptions, ["-p", queue, "-o", "\(option)=\(choice)"])
    }

    public func removeQueue(_ name: String) async throws {
        try requireName(name)
        try await refuseUSBQueue(name)
        _ = try await run(Self.lpadmin, ["-x", name])
    }

    private func refuseUSBQueue(_ name: String) async throws {
        if try await localQueues().contains(where: { $0.name == name && $0.isLocalUSBQueue }) {
            throw CUPSError.usbQueueProtected(name)
        }
    }

    private func requireName(_ name: String) throws {
        guard CUPSValidation.isValidName(name) else { throw CUPSError.invalidName(name) }
    }

    private func validate(queue: String, option: String, choice: String) async throws {
        try requireName(queue)
        guard CUPSValidation.isValidToken(option) else { throw CUPSError.invalidOption(option) }
        guard CUPSValidation.isValidToken(choice) else { throw CUPSError.invalidChoice(option: option, choice: choice) }
        let ppd = try await ppdProvider(queue)
        guard ppd.option(option) != nil else { throw CUPSError.invalidOption(option) }
        guard ppd.validates(option: option, choice: choice) else {
            throw CUPSError.invalidChoice(option: option, choice: choice)
        }
    }

    private func run(_ executable: String, _ arguments: [String]) async throws -> ProcessResult {
        let result = try await launcher.run(executable: executable, arguments: arguments, environment: Self.environment)
        if result.exitCode != 0 {
            throw CUPSError.commandFailed(
                tool: (executable as NSString).lastPathComponent, status: result.exitCode,
                message: result.standardError.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return result
    }
}