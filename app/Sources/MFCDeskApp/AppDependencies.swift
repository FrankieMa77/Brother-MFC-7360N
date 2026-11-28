import Foundation
import LocalScanKit
import MFCCore
import SetupFeature

struct AppDependencies: Sendable {
    var scanner: any ScannerClient
    var printer: any PrinterClient
    var defaults: any QueueDefaultsStore
    var processor: any PageProcessor
    var writer: any DocumentWriter
    var profiles: ProfileStore
    var settings: AppSettingsStore
    var presence: DevicePresence
    var setup: SetupDependencies
    var bundle: AppBundle
    var location: InstallLocation
    var userName: String = NSUserName()
    var control: (any QueueControl)?
    var supplies: (any SuppliesStore)?

    var scan: ScanDependencies {
        ScanDependencies(scanner: scanner, processor: processor, writer: writer, profiles: profiles, settings: settings,
                         printer: printer, userName: userName)
    }

    var printing: PrinterDependencies {
        PrinterDependencies(printer: printer, defaults: defaults, settings: settings, userName: userName,
                            control: control, supplies: supplies)
    }
}
