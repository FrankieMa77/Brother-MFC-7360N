import Foundation
import MFCCore
import Testing

@Suite struct NameTemplateTests {
    private let utc = TimeZone(identifier: "UTC")!
    private let clock = FixedNow(Date(timeIntervalSince1970: 1_795_788_309))

    @Test func rendersAllTokensDeterministically() {
        let template = NameTemplate("{profile} {date} {time} {counter}")
        let name = template.render(profile: "Document", date: clock.now(), counter: 7, timeZone: utc)
        #expect(name == "Document 2026-11-27 14-05-09 007")
        #expect(name == template.render(profile: "Document", date: clock.now(), counter: 7, timeZone: utc))
    }

    @Test func timeZoneChangesTheRenderedTime() {
        let template = NameTemplate("{date} {time}")
        let warsaw = TimeZone(identifier: "Europe/Warsaw")!
        #expect(template.render(profile: "x", date: clock.now(), counter: 1, timeZone: warsaw) == "2026-11-27 15-05-09")
    }

    @Test func illegalCharactersAreReplaced() {
        let template = NameTemplate("{profile}")
        #expect(template.render(profile: "a/b:c*d?e\"f<g>h|i\\j", date: clock.now(), counter: 1, timeZone: utc) == "a-b-c-d-e-f-g-h-i-j")
        #expect(template.render(profile: "  .hidden   name ", date: clock.now(), counter: 1, timeZone: utc) == "hidden name")
        #expect(template.render(profile: "///", date: clock.now(), counter: 1, timeZone: utc) == "---")
        #expect(NameTemplate("").render(profile: "x", date: clock.now(), counter: 1, timeZone: utc) == NameTemplate.fallbackName)
        #expect(NameTemplate.sanitize(String(repeating: "a", count: 400)).count == NameTemplate.maxLength)
    }

    @Test func counterTemplateSkipsTakenNames() {
        let template = NameTemplate("{profile} {date} {time} {counter}")
        let taken: Set<String> = ["Document 2026-11-27 14-05-09 001", "Document 2026-11-27 14-05-09 002"]
        let name = template.resolve(profile: "Document", clock: clock, timeZone: utc) { taken.contains($0) }
        #expect(name == "Document 2026-11-27 14-05-09 003")
    }

    @Test func templateWithoutCounterAppendsOneOnCollision() {
        let template = NameTemplate()
        let first = template.resolve(profile: "Photo", clock: clock, timeZone: utc) { _ in false }
        #expect(first == "Photo 2026-11-27 14-05-09")
        let taken: Set<String> = [first, first + " 2"]
        let third = template.resolve(profile: "Photo", clock: clock, timeZone: utc) { taken.contains($0) }
        #expect(third == first + " 3")
    }

    @Test func unknownTokensStayAsText() {
        #expect(NameTemplate("{foo} {profile}").render(profile: "P", date: clock.now(), counter: 1, timeZone: utc) == "{foo} P")
    }
}
