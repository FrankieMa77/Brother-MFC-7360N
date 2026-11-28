import Foundation
import IOKit

public struct IOKitUSBRegistry: USBDeviceRegistry {
    public init() {}

    public func containsDevice(vendorID: Int, productID: Int) -> Bool {
        guard let matching = IOServiceMatching("IOUSBHostDevice") as NSMutableDictionary? else { return false }
        matching["idVendor"] = vendorID
        matching["idProduct"] = productID
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return false }
        IOObjectRelease(service)
        return true
    }
}
