import Foundation

public enum CommandFilter {
    public static let totalBudget: TimeInterval = 4
    public static let idleBudget: TimeInterval = 1

    public static func writeAll(_ fd: Int32, _ data: Data) {
        var offset = 0
        let bytes = [UInt8](data)
        while offset < bytes.count {
            let count = bytes[offset...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            if count > 0 { offset += count } else if count < 0 && errno == EINTR { continue } else { return }
        }
    }

    public static func collect(from fd: Int32, total: TimeInterval = totalBudget, idle: TimeInterval = idleBudget,
                               complete: (Data) -> Bool) -> Data {
        var data = Data()
        let start = Date()
        var lastData = start
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let now = Date()
            if now.timeIntervalSince(start) >= total || now.timeIntervalSince(lastData) >= idle { break }
            let remaining = min(total - now.timeIntervalSince(start), idle - now.timeIntervalSince(lastData))
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptor, 1, Int32(max(1, min(remaining, 0.25) * 1000)))
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            if ready == 0 { continue }
            if descriptor.revents & Int16(POLLNVAL) != 0 { break }
            let count = read(fd, &buffer, buffer.count)
            if count > 0 {
                data.append(buffer, count: count)
                lastData = Date()
                if complete(data) { break }
            } else if count == 0 {
                usleep(20_000)
            } else if errno != EINTR && errno != EAGAIN {
                break
            }
        }
        return data
    }

    @discardableResult
    public static func run(commands text: String, device: Int32, back: Int32, error: Int32,
                           now: () -> Date = { Date() },
                           total: TimeInterval = totalBudget, idle: TimeInterval = idleBudget) -> Int32 {
        let commands = FilterCommand.parse(text)
        var writes: [SettingWrite] = []
        var report = false
        for command in commands {
            switch command {
            case .report: report = true
            case .setDefault(let write): writes.append(write); report = true
            case .rejected(let detail): writeAll(error, Data("ERROR: SetDefault rejected: \(detail)\n".utf8))
            }
        }
        guard report else { return 0 }
        writeAll(device, PJL.request(writes: writes))
        let raw = collect(from: back, total: total, idle: idle) { PJLReply.parse($0).isComplete }
        let reply = PJLReply.parse(raw)
        guard reply.hasData else { return 0 }
        for line in reply.stderrLines(checkedAt: now()) { writeAll(error, Data((line + "\n").utf8)) }
        return 0
    }

    public static func main(arguments: [String]) -> Int32 {
        var input = FileHandle.standardInput
        if arguments.count >= 7, let file = FileHandle(forReadingAtPath: arguments[6]) { input = file }
        let text = String(decoding: input.readDataToEndOfFile(), as: UTF8.self)
        return run(commands: text, device: 1, back: 3, error: 2)
    }
}
