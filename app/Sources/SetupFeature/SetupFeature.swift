import Foundation
import MFCCore
import SetupKit
import SwiftUI

public enum SetupText {
    nonisolated(unsafe) public static var bundle: Bundle = .main

    public static let table = "Setup"

    public static func string(_ key: String, _ arguments: [String] = []) -> String {
        let template = bundle.localizedString(forKey: key, value: key, table: table)
        guard !arguments.isEmpty else { return template }
        return String(format: template, arguments: arguments.map { $0 as CVarArg })
    }
}

public struct SetupDependencies: Sendable {
    public var inspector: SetupInspector
    public var executor: SetupExecutor

    public init(inspector: SetupInspector, executor: SetupExecutor) {
        self.inspector = inspector
        self.executor = executor
    }

    public static func live(scriptURL: URL, bundledVersion: String,
                            osMajor: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion,
                            runner: any PrivilegedRunner = AppleScriptRunner(),
                            source: any QueueSource = IPPQueueSource(),
                            receipts: any ReceiptStore = FileReceiptStore()) -> SetupDependencies {
        SetupDependencies(
            inspector: SetupInspector(source: source, receipts: receipts, bundledVersion: bundledVersion, osMajor: osMajor),
            executor: SetupExecutor(runner: runner, scriptPath: scriptURL.path, prompt: SetupText.string("prompt"))
        )
    }
}

public enum SetupFeature {
    public static let queueName = SetupKit.installedQueueName

    @MainActor
    public static func makeViewModel(_ dependencies: SetupDependencies,
                                     onFinish: @escaping @MainActor (SetupOutcome) -> Void = { _ in }) -> SetupViewModel {
        SetupViewModel(dependencies: dependencies, onFinish: onFinish)
    }

    @MainActor
    public static func sheet(_ dependencies: SetupDependencies,
                             onFinish: @escaping @MainActor (SetupOutcome) -> Void = { _ in }) -> some View {
        SetupSheetView(model: makeViewModel(dependencies, onFinish: onFinish))
    }
}
