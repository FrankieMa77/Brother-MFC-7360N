import Testing
@testable import LocalScanKit

@Suite struct LocalScanKitTests {
    @Test func helperNameIsStable() {
        #expect(LocalScanKit.helperName == "mfc7360n-scan")
    }
}
