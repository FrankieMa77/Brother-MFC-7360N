import Foundation
import Testing
@testable import LocalScanKit

private final class FakeRegistry: USBDeviceRegistry, @unchecked Sendable {
    let present = LockedValue(false)
    let queries = LockedValue<[(Int, Int)]>([])

    func containsDevice(vendorID: Int, productID: Int) -> Bool {
        queries.withLock { $0.append((vendorID, productID)) }
        return present.withLock { $0 }
    }
}

@Suite struct DevicePresenceTests {
    @Test func queriesBrotherMFCIdentifiers() {
        let registry = FakeRegistry()
        let presence = DevicePresence(registry: registry)
        #expect(!presence.isConnected())
        registry.present.withLock { $0 = true }
        #expect(presence.isConnected())
        let first = registry.queries.withLock { $0.first }
        #expect(first?.0 == 0x04F9 && first?.1 == 0x0270)
    }

    @Test func updatesEmitOnlyChanges() async {
        let registry = FakeRegistry()
        let presence = DevicePresence(registry: registry)
        var iterator = presence.updates(pollInterval: .milliseconds(10)).makeAsyncIterator()
        #expect(await iterator.next() == false)
        registry.present.withLock { $0 = true }
        #expect(await iterator.next() == true)
        registry.present.withLock { $0 = false }
        #expect(await iterator.next() == false)
    }

    @Test func defaultRegistryDoesNotCrash() {
        _ = DevicePresence().isConnected()
    }
}
