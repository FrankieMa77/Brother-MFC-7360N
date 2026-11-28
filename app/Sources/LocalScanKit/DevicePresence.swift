import Foundation

public protocol USBDeviceRegistry: Sendable {
    func containsDevice(vendorID: Int, productID: Int) -> Bool
}

public struct DevicePresence: Sendable {
    public static let vendorID = 0x04F9
    public static let productID = 0x0270

    private let registry: any USBDeviceRegistry

    public init(registry: any USBDeviceRegistry = IOKitUSBRegistry()) {
        self.registry = registry
    }

    public func isConnected() -> Bool {
        registry.containsDevice(vendorID: Self.vendorID, productID: Self.productID)
    }

    public func updates(pollInterval: Duration = .seconds(2)) -> AsyncStream<Bool> {
        AsyncStream { continuation in
            let task = Task {
                var last: Bool?
                while !Task.isCancelled {
                    let now = isConnected()
                    if now != last {
                        last = now
                        continuation.yield(now)
                    }
                    try? await Task.sleep(for: pollInterval)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
