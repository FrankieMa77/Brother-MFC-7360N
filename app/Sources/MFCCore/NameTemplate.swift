import Foundation

public protocol NowProvider: Sendable {
    func now() -> Date
}

public struct SystemNow: NowProvider {
    public init() {}
    public func now() -> Date { Date() }
}

public struct FixedNow: NowProvider {
    public var date: Date
    public init(_ date: Date) { self.date = date }
    public func now() -> Date { date }
}

public struct NameTemplate: Codable, Sendable, Equatable {
    public static let defaultPattern = "{profile} {date} {time}"
    public static let fallbackName = "Scan"
    public static let maxLength = 180

    public var pattern: String

    public init(_ pattern: String = NameTemplate.defaultPattern) {
        self.pattern = pattern
    }

    public func render(profile: String, date: Date, counter: Int, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let dateText = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        let timeText = String(format: "%02d-%02d-%02d", c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
        let counterText = String(format: "%03d", counter)
        let text = pattern
            .replacingOccurrences(of: "{profile}", with: profile)
            .replacingOccurrences(of: "{date}", with: dateText)
            .replacingOccurrences(of: "{time}", with: timeText)
            .replacingOccurrences(of: "{counter}", with: counterText)
        return NameTemplate.sanitize(text)
    }

    public func resolve(profile: String, clock: any NowProvider, timeZone: TimeZone = .current,
                        exists: (String) -> Bool) -> String {
        let date = clock.now()
        let hasCounter = pattern.contains("{counter}")
        for attempt in 1...10_000 {
            let candidate: String
            if hasCounter {
                candidate = render(profile: profile, date: date, counter: attempt, timeZone: timeZone)
            } else {
                let base = render(profile: profile, date: date, counter: 1, timeZone: timeZone)
                candidate = attempt == 1 ? base : NameTemplate.sanitize("\(base) \(attempt)")
            }
            if !exists(candidate) { return candidate }
        }
        return render(profile: profile, date: date, counter: 10_001, timeZone: timeZone)
    }

    public static func sanitize(_ text: String) -> String {
        let illegal = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        var mapped = String(String.UnicodeScalarView(text.unicodeScalars.map { illegal.contains($0) ? "-" : $0 }))
        while mapped.contains("  ") { mapped = mapped.replacingOccurrences(of: "  ", with: " ") }
        mapped = mapped.trimmingCharacters(in: .whitespaces)
        while mapped.hasPrefix(".") { mapped.removeFirst() }
        mapped = mapped.trimmingCharacters(in: .whitespaces)
        if mapped.count > maxLength { mapped = String(mapped.prefix(maxLength)).trimmingCharacters(in: .whitespaces) }
        return mapped.isEmpty ? fallbackName : mapped
    }
}
