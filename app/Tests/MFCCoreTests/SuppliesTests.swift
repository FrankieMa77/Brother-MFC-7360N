import Foundation
import MFCCore
import Testing

@Suite struct SuppliesTests {
    private let installed = Date(timeIntervalSince1970: 1_795_000_000)

    @Test func catalogMatchesPlan() {
        #expect(SupplyCatalog.model(id: "TN-2210")?.ratedPages == 1200)
        #expect(SupplyCatalog.model(id: "TN-2220")?.ratedPages == 2600)
        #expect(SupplyCatalog.model(id: "DR-2200")?.ratedPages == 12000)
        #expect(SupplyCatalog.models(for: .toner).map(\.id) == ["TN-2210", "TN-2220"])
        #expect(SupplyCatalog.models(for: .drum).map(\.id) == ["DR-2200"])
        #expect(SupplyCatalog.model(id: "nope") == nil)
    }

    @Test func estimateMath() throws {
        let state = SuppliesState(records: [SupplyRecord(part: .toner, modelID: "TN-2220", installedAtPage: 9000, installedAt: installed)])
        let estimate = try #require(state.estimate(part: .toner, currentPages: 10108))
        #expect(estimate.remainingPages == 1492 && estimate.ratedPages == 2600 && estimate.modelID == "TN-2220")
        #expect(abs(estimate.fraction - 1492.0 / 2600.0) < 1e-9)
        #expect(!estimate.isLow)
        #expect(state.estimate(part: .drum, currentPages: 10108) == nil)
    }

    @Test func lowAndClampedAndUnknown() throws {
        let state = SuppliesState(records: [
            SupplyRecord(part: .toner, modelID: "TN-2210", installedAtPage: 100, installedAt: installed),
            SupplyRecord(part: .toner, modelID: "TN-2220", installedAtPage: 9000, installedAt: installed),
            SupplyRecord(part: .drum, modelID: "DR-2200", installedAtPage: 0, installedAt: installed),
        ])
        #expect(try #require(state.estimate(part: .toner, currentPages: 11_340)).remainingPages == 260)
        #expect(try #require(state.estimate(part: .toner, currentPages: 11_340)).isLow == false)
        #expect(try #require(state.estimate(part: .toner, currentPages: 11_341)).isLow)
        #expect(try #require(state.estimate(part: .toner, currentPages: 50_000)).remainingPages == 0)
        #expect(try #require(state.estimate(part: .toner, currentPages: 8_000)).remainingPages == 2600)
        #expect(try #require(state.estimate(part: .drum, currentPages: 10_108)).remainingPages == 1892)
        let unknown = SuppliesState(records: [SupplyRecord(part: .toner, modelID: "TN-9999", installedAtPage: 0, installedAt: installed)])
        #expect(unknown.estimate(part: .toner, currentPages: 1) == nil)
        let mismatched = SuppliesState(records: [SupplyRecord(part: .drum, modelID: "TN-2220", installedAtPage: 0, installedAt: installed)])
        #expect(mismatched.estimate(part: .drum, currentPages: 1) == nil)
        #expect(SuppliesState().estimate(part: .toner, currentPages: 1) == nil)
    }

    @Test func jsonRoundTrip() throws {
        let state = SuppliesState(records: [SupplyRecord(part: .toner, modelID: "TN-2220", installedAtPage: 9000, installedAt: installed)])
        let data = try JSONEncoder().encode(state)
        #expect(try JSONDecoder().decode(SuppliesState.self, from: data) == state)
    }
}
