import Foundation

public struct ScanDependencies: Sendable {
    public var scanner: any ScannerClient
    public var processor: any PageProcessor
    public var writer: any DocumentWriter
    public var profiles: ProfileStore
    public var settings: AppSettingsStore
    public var printer: (any PrinterClient)?
    public var userName: String

    public init(scanner: any ScannerClient, processor: any PageProcessor, writer: any DocumentWriter,
                profiles: ProfileStore, settings: AppSettingsStore, printer: (any PrinterClient)? = nil,
                userName: String = NSUserName()) {
        self.printer = printer
        self.userName = userName
        self.scanner = scanner
        self.processor = processor
        self.writer = writer
        self.profiles = profiles
        self.settings = settings
    }
}

public struct PrinterDependencies: Sendable {
    public var printer: any PrinterClient
    public var defaults: any QueueDefaultsStore
    public var settings: AppSettingsStore
    public var userName: String
    public var control: (any QueueControl)?
    public var supplies: (any SuppliesStore)?

    public init(printer: any PrinterClient, defaults: any QueueDefaultsStore, settings: AppSettingsStore,
                userName: String = NSUserName(), control: (any QueueControl)? = nil, supplies: (any SuppliesStore)? = nil) {
        self.control = control
        self.supplies = supplies
        self.printer = printer
        self.defaults = defaults
        self.settings = settings
        self.userName = userName
    }
}
