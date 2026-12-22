import Foundation
import Testing
import MFCCore
@testable import PJLKit

func fixtureData() throws -> Data {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/pjl/info-all.bin")
    return try Data(contentsOf: url)
}

func substitute(_ data: Data, _ old: String, _ new: String) -> Data {
    Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: old, with: new).utf8)
}

@Suite struct ParserTests {
    @Test func realCapture() throws {
        let data = try fixtureData()
        #expect(data.count == 1667)
        let reply = PJLReply.parse(data)
        #expect(reply.id == "Brother MFC-7360N:8C5-E35:Ver.L")
        #expect(reply.code == 40000)
        #expect(reply.display == "Energiesparen")
        #expect(reply.online == true)
        #expect(reply.pageCount == 10108)
        #expect(reply.isComplete)
        #expect(reply.variable("ECONOMODE")?.value == "OFF")
        #expect(reply.variable("ECONOMODE")?.constraint == .values(["OFF", "ON"]))
        #expect(reply.variable("DENSITY")?.constraint == .range(-6, 6))
        #expect(reply.variable("POWERSAVETIME")?.value == "3")
        #expect(reply.variable("POWERSAVETIME")?.constraint == .range(0, 210))
        #expect(reply.variable("INTRAY2")?.readOnly == true)
        #expect(reply.variable("MEDIATYPE")?.constraint == .values(
            ["REGULAR", "THICK", "THICK2", "THIN", "RECYCLED", "BOND", "ENVELOPES", "ENVTHICK", "ENVTHIN", "POSTCARD", "LABEL"]))
        #expect(reply.variables.count == 20)
    }

    @Test func everyByteBoundary() throws {
        let data = try fixtureData()
        let full = PJLReply.parse(data)
        var sawStatusOnly = false
        for cut in 0...data.count {
            let reply = PJLReply.parse(data.prefix(cut))
            if reply.code == 40000 && reply.pageCount == nil { sawStatusOnly = true }
            if cut == data.count { #expect(reply == full) }
        }
        #expect(sawStatusOnly)
    }

    @Test func incrementalChunksEqualWhole() throws {
        let data = try fixtureData()
        var accumulated = Data()
        for byte in data { accumulated.append(byte) }
        #expect(PJLReply.parse(accumulated) == PJLReply.parse(data))
    }

    @Test func bareLineFeeds() throws {
        let data = substitute(try fixtureData(), "\r\n", "\n")
        let reply = PJLReply.parse(data)
        #expect(reply.code == 40000)
        #expect(reply.pageCount == 10108)
        #expect(reply.variable("DENSITY")?.constraint == .range(-6, 6))
    }

    @Test func unsolicitedUstatusInTheMiddle() throws {
        let data = try fixtureData()
        let marker = Data("\u{0C}@PJL INFO PAGECOUNT".utf8)
        let range = try #require(data.range(of: marker))
        var mixed = Data(data[..<range.lowerBound])
        mixed.append(Data("\u{0C}@PJL USTATUS DEVICE\r\nCODE=10023\r\nDISPLAY=\"Drucken\"\r\nONLINE=TRUE\r\n".utf8))
        mixed.append(Data(data[range.lowerBound...]))
        let reply = PJLReply.parse(mixed)
        #expect(reply.code == 40000)
        #expect(reply.display == "Energiesparen")
        #expect(reply.pageCount == 10108)
        #expect(reply.isComplete)
    }

    @Test func latinOneDisplay() {
        var data = Data("@PJL INFO STATUS\r\nCODE=40021\r\nDISPLAY=\"Abdeckung ge".utf8)
        data.append(0xF6)
        data.append(Data("ffnet\"\r\nONLINE=FALSE\r\n\u{0C}".utf8))
        let reply = PJLReply.parse(data)
        #expect(reply.display == "Abdeckung geöffnet")
        #expect(reply.online == false)
        #expect(reply.condition == .coverOpen)
    }

    @Test func truncatedReturnsWhatItHas() throws {
        let data = try fixtureData()
        let cut = try #require(data.range(of: Data("POWERSAVE=ON".utf8))).lowerBound
        let reply = PJLReply.parse(data.prefix(cut))
        #expect(reply.code == 40000)
        #expect(reply.pageCount == 10108)
        #expect(reply.variable("DENSITY")?.value == "0")
        #expect(!reply.isComplete)
    }

    @Test func garbageAndEmpty() {
        #expect(PJLReply.parse(Data()).hasData == false)
        #expect(PJLReply.parse(Data([0, 1, 2, 255, 12, 10, 13])).hasData == false)
    }
}

@Suite struct StatusTableTests {
    @Test func rows() {
        let cases: [(Int, DeviceCondition, TonerState)] = [
            (10001, .ready, .ok), (10023, .ready, .ok), (10027, .ready, .ok), (40000, .sleeping, .ok),
            (10006, .tonerLow, .low), (40038, .tonerLow, .low), (40309, .tonerEnd, .empty),
            (40310, .tonerEnd, .empty), (40021, .coverOpen, .unknown), (41001, .outOfPaper, .unknown),
            (42005, .paperJam, .unknown), (40022, .paperJam, .unknown), (30016, .other, .unknown),
            (35078, .other, .unknown), (50001, .other, .unknown), (12345, .other, .unknown),
        ]
        for (code, condition, toner) in cases {
            #expect(StatusCode.condition(code: code, display: nil) == condition)
            #expect(StatusCode.toner(for: condition) == toner)
        }
    }

    @Test func displayTonerEnd() {
        #expect(StatusCode.condition(code: 99999, display: "Toner ersetzen") == .tonerEnd)
        #expect(StatusCode.condition(code: 99999, display: "Toner leer") == .tonerEnd)
        #expect(StatusCode.condition(code: 99999, display: "Replace Toner") == .tonerEnd)
    }

    @Test func unknownKeepsDisplayVerbatim() throws {
        let data = substitute(try fixtureData(), "CODE=40000", "CODE=35078").replacingBytes("Energiesparen", "Fixierer Fehler")
        let reply = PJLReply.parse(data)
        let status = reply.deviceStatus(checkedAt: nil)
        #expect(status.toner == .unknown)
        #expect(status.display == "Fixierer Fehler")
        #expect(status.code == 35078)
        #expect(reply.stderrLines(checkedAt: Date(timeIntervalSince1970: 0)).contains { $0.hasPrefix("STATE:") } == false)
    }

    @Test func syntheticLowAndJam() throws {
        let low = PJLReply.parse(substitute(try fixtureData(), "CODE=40000", "CODE=10006"))
        #expect(low.deviceStatus(checkedAt: nil).toner == .low)
        #expect(low.stderrLines(checkedAt: Date(timeIntervalSince1970: 5)).first == "STATE: +toner-low-warning")
        #expect(StatusCode.markerLevel(for: .low) == 10)
        let jam = PJLReply.parse(substitute(try fixtureData(), "CODE=40000", "CODE=42001"))
        #expect(jam.condition == .paperJam)
    }
}

extension Data {
    func replacingBytes(_ old: String, _ new: String) -> Data {
        substitute(self, old, new)
    }
}

@Suite struct RequestTests {
    @Test func exactBytes() {
        let expected = "\u{1B}%-12345X@PJL INFO STATUS\r\n@PJL INFO PAGECOUNT\r\n@PJL INFO VARIABLES\r\n\u{1B}%-12345X"
        #expect(String(decoding: PJL.request(), as: UTF8.self) == expected)
        let write = SettingWrite(name: "POWERSAVETIME", value: "5")!
        let withWrite = "\u{1B}%-12345X@PJL DEFAULT POWERSAVETIME=5\r\n@PJL INFO STATUS\r\n@PJL INFO PAGECOUNT\r\n@PJL INFO VARIABLES\r\n\u{1B}%-12345X"
        #expect(String(decoding: PJL.request(writes: [write]), as: UTF8.self) == withWrite)
    }

    @Test func whitelist() {
        #expect(SettingWrite(name: "POWERSAVETIME", value: "210") != nil)
        #expect(SettingWrite(name: "POWERSAVETIME", value: "0") != nil)
        #expect(SettingWrite(name: "POWERSAVETIME", value: "211") == nil)
        #expect(SettingWrite(name: "POWERSAVETIME", value: "500") == nil)
        #expect(SettingWrite(name: "POWERSAVETIME", value: "-1") == nil)
        #expect(SettingWrite(name: "DENSITY", value: "-6") != nil)
        #expect(SettingWrite(name: "DENSITY", value: "7") == nil)
        #expect(SettingWrite(name: "DENSITY", value: "+3") == nil)
        #expect(SettingWrite(name: "DENSITY", value: "3\r\n@PJL RESET") == nil)
        #expect(SettingWrite(name: "ECONOMODE", value: "on")?.value == "ON")
        #expect(SettingWrite(name: "POWERSAVE", value: "MAYBE") == nil)
        #expect(SettingWrite(name: "LCDCONTRAST", value: "1") == nil)
    }

    @Test func commandFile() {
        let text = "#CUPS-COMMAND\nReportLevels\nSetDefault DENSITY 2\nSetDefault LCDCONTRAST 1\nBogus\n"
        let commands = FilterCommand.parse(text)
        #expect(commands == [.report, .setDefault(SettingWrite(name: "DENSITY", value: "2")!), .rejected("LCDCONTRAST 1")])
    }
}

struct Pipe3 {
    var device = [Int32](repeating: -1, count: 2)
    var back = [Int32](repeating: -1, count: 2)
    var error = [Int32](repeating: -1, count: 2)

    init() {
        pipe(&device)
        pipe(&back)
        pipe(&error)
    }

    func drain(_ fd: Int32) -> Data {
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count <= 0 { break }
            result.append(buffer, count: count)
        }
        return result
    }

    mutating func closeBackWriter() {
        close(back[1])
        back[1] = -1
    }

    func closeAll() {
        for fd in device + back + error where fd >= 0 { close(fd) }
    }
}

@Suite struct FilterTests {
    let clock = { Date(timeIntervalSince1970: 1_800_000_000) }

    @Test func reportLevelsEndToEnd() throws {
        let pipes = Pipe3()
        defer { pipes.closeAll() }
        CommandFilter.writeAll(pipes.back[1], try fixtureData())
        let started = Date()
        CommandFilter.run(commands: "#CUPS-COMMAND\nReportLevels\n", device: pipes.device[1], back: pipes.back[0],
                          error: pipes.error[1], now: clock)
        #expect(Date().timeIntervalSince(started) < 1)
        #expect(pipes.drain(pipes.device[0]) == PJL.request())
        let lines = String(decoding: pipes.drain(pipes.error[0]), as: UTF8.self).split(separator: "\n").map(String.init)
        #expect(lines.count == 2)
        #expect(lines[0] == "STATE: -toner-low-warning,toner-empty-error")
        let attr = try #require(lines.last)
        #expect(attr.hasPrefix("ATTR: marker-levels=-3 marker-message=\""))
        let message = String(attr.dropFirst("ATTR: marker-levels=-3 marker-message=\"".count).dropLast())
        let status = try #require(DeviceStatus(markerMessage: message))
        #expect(status.code == 40000)
        #expect(status.display == "Energiesparen")
        #expect(status.online == true)
        #expect(status.pageCount == 10108)
        #expect(status.toner == .ok)
        #expect(status.variables["ECONOMODE"] == "OFF")
        #expect(status.variables["DENSITY"] == "0")
        #expect(status.variables["POWERSAVETIME"] == "3")
        #expect(status.variables["POWERSAVE"] == "ON")
        #expect(status.checkedAt == clock())
    }

    @Test func zeroLengthReadsAreIdle() throws {
        var pipes = Pipe3()
        defer { pipes.closeAll() }
        CommandFilter.writeAll(pipes.back[1], try fixtureData().prefix(300))
        pipes.closeBackWriter()
        let started = Date()
        CommandFilter.run(commands: "ReportStatus\n", device: pipes.device[1], back: pipes.back[0],
                          error: pipes.error[1], now: clock)
        let elapsed = Date().timeIntervalSince(started)
        #expect(elapsed >= 0.9 && elapsed < 2)
        let text = String(decoding: pipes.drain(pipes.error[0]), as: UTF8.self)
        #expect(text.contains("code=40000"))
        #expect(!text.contains("pages="))
    }

    @Test func silentBackChannel() {
        let pipes = Pipe3()
        defer { pipes.closeAll() }
        let started = Date()
        let code = CommandFilter.run(commands: "ReportLevels\n", device: pipes.device[1], back: pipes.back[0],
                                     error: pipes.error[1], now: clock)
        #expect(code == 0)
        #expect(Date().timeIntervalSince(started) < 5)
        #expect(pipes.drain(pipes.error[0]).isEmpty)
        #expect(!pipes.drain(pipes.device[0]).isEmpty)
    }

    @Test func closedBackChannelReportsNothing() {
        let pipes = Pipe3()
        defer { pipes.closeAll() }
        let code = CommandFilter.run(commands: "ReportLevels\n", device: pipes.device[1], back: Int32.max,
                                     error: pipes.error[1], now: clock)
        #expect(code == 0)
        #expect(pipes.drain(pipes.error[0]).isEmpty)
    }

    @Test func rejectedSettingsWriteNothing() {
        for command in ["SetDefault POWERSAVETIME 500", "SetDefault LCDCONTRAST 1"] {
            let pipes = Pipe3()
            defer { pipes.closeAll() }
            CommandFilter.run(commands: "#CUPS-COMMAND\n\(command)\n", device: pipes.device[1], back: pipes.back[0],
                              error: pipes.error[1], now: clock)
            #expect(pipes.drain(pipes.device[0]).isEmpty)
            #expect(String(decoding: pipes.drain(pipes.error[0]), as: UTF8.self).hasPrefix("ERROR: SetDefault rejected"))
        }
    }

    @Test func setDefaultWritesThenRereads() throws {
        let pipes = Pipe3()
        defer { pipes.closeAll() }
        CommandFilter.writeAll(pipes.back[1], try fixtureData())
        CommandFilter.run(commands: "#CUPS-COMMAND\nSetDefault POWERSAVETIME 10\n", device: pipes.device[1],
                          back: pipes.back[0], error: pipes.error[1], now: clock)
        let write = SettingWrite(name: "POWERSAVETIME", value: "10")!
        #expect(pipes.drain(pipes.device[0]) == PJL.request(writes: [write]))
        #expect(String(decoding: pipes.drain(pipes.error[0]), as: UTF8.self).contains("ATTR: marker-levels=-3"))
    }

    @Test func unknownCommandDoesNothing() {
        let pipes = Pipe3()
        defer { pipes.closeAll() }
        CommandFilter.run(commands: "#CUPS-COMMAND\nPrintSelfTestPage\n", device: pipes.device[1], back: pipes.back[0],
                          error: pipes.error[1], now: clock)
        #expect(pipes.drain(pipes.device[0]).isEmpty)
    }
}
