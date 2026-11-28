import DocumentKit
import Foundation
import IPPKit
import LocalScanKit
import MFCCore
import PrinterFeature
import SetupFeature

enum Composition {
    static let saneConfigDirectoryName = "mfcdesk-sane-config"

    static func makeDependencies(
        settings: AppSettingsStore = AppSettingsStore(),
        userName: String = NSUserName(),
        profileDirectory: URL = ProfileStore.defaultDirectory,
        bundle: AppBundle = AppBundle(),
        location: InstallLocation = InstallLocation(),
        suppliesFile: URL = LocalSuppliesStore.defaultFileURL,
        saneConfigDirectory: URL = FileManager.default.temporaryDirectory.appendingPathComponent(saneConfigDirectoryName),
        registry: any USBDeviceRegistry = IOKitUSBRegistry()
    ) -> AppDependencies {
        try? FileManager.default.createDirectory(at: saneConfigDirectory, withIntermediateDirectories: true)
        let printer = IPPPrinterClient(user: userName)
        let scanner = HelperScannerClient(
            configuration: .init(helperURL: bundle.helperURL, saneConfigDirectory: saneConfigDirectory))
        return AppDependencies(
            scanner: scanner,
            printer: printer,
            defaults: CUPSDefaultsStore(printer: printer),
            processor: CorePageProcessor(),
            writer: CoreDocumentWriter(),
            profiles: ProfileStore(directory: profileDirectory),
            settings: settings,
            presence: DevicePresence(registry: registry),
            setup: SetupDependencies.live(scriptURL: bundle.setupScriptURL, bundledVersion: bundle.bundledVersion()),
            bundle: bundle,
            location: location,
            userName: userName,
            control: LocalQueueControl(user: userName),
            supplies: LocalSuppliesStore(fileURL: suppliesFile)
        )
    }
}
