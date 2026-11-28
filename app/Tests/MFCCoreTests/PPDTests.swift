import Foundation
import MFCCore
import Testing

@Suite struct PPDTests {
    @Test func fixtureParsesIntoSixOptionsWithDefaults() throws {
        let ppd = try PPDDocument.parse(Fixtures.ppdText())
        #expect(ppd.options.map(\.keyword) == ["PageSize", "Resolution", "InputSlot", "MediaType", "brlaserEconomode", "brlaserDensityAdjust"])
        #expect(ppd.options.map(\.defaultChoice) == ["A4", "600dpi", "Auto", "PLAIN", "False", "100"])
        #expect(ppd.defaults["brlaserDensityAdjust"] == "100")
        #expect(ppd.allOptions.count == 7)
        #expect(ppd.option("PageRegion") != nil)
    }

    @Test func choicesAndLabelsAreParsed() throws {
        let ppd = try PPDDocument.parse(Fixtures.ppdText())
        #expect(ppd.option("PageSize")?.choices.count == 11)
        #expect(ppd.option("PageSize")?.label == "Media Size")
        #expect(ppd.option("PageSize")?.choice("A4")?.label == "A4")
        #expect(ppd.option("Resolution")?.choice("1200x600dpi")?.label == "HQ1200 (1200x600dpi)")
        #expect(ppd.option("brlaserEconomode")?.type == "Boolean")
        #expect(ppd.option("brlaserEconomode")?.choices.map(\.keyword) == ["False", "True"])
        #expect(ppd.option("brlaserDensityAdjust")?.choices.count == 13)
        #expect(ppd.option("brlaserDensityAdjust")?.choice("94")?.label == "-6 (lighter)")
        #expect(ppd.option("MediaType")?.choices.count == 9)
        #expect(ppd.validates(option: "Resolution", choice: "600dpi"))
        #expect(!ppd.validates(option: "Resolution", choice: "9999dpi"))
        #expect(!ppd.validates(option: "Nope", choice: "A4"))
    }

    @Test func translationsAreCollected() throws {
        let text = """
        *PPD-Adobe: "4.3"
        *OpenUI *Duplex/Two-sided: PickOne
        *DefaultDuplex: None
        *Duplex None/Off: ""
        *Duplex DuplexNoTumble/Long edge: ""
        *CloseUI: *Duplex
        *ru.Translation Duplex/Двусторонняя печать: ""
        *ru.Duplex None/Выкл: ""
        """
        let ppd = try PPDDocument.parse(text)
        let option = try #require(ppd.option("Duplex"))
        #expect(option.translations["ru"] == "Двусторонняя печать")
        #expect(option.choice("None")?.translations["ru"] == "Выкл")
        #expect(option.choice("DuplexNoTumble")?.translations.isEmpty == true)
        #expect(option.defaultChoice == "None")
    }

    @Test func rejectsNonPPDText() {
        #expect(throws: PPDError.notAPPD) { try PPDDocument.parse("hello") }
    }
}
