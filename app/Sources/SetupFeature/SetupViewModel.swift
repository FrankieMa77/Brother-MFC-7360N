import Foundation
import MFCCore
import Observation
import SetupKit

@MainActor
@Observable
public final class SetupViewModel {
    public enum Phase: Equatable {
        case loading
        case ready
        case confirming(SetupAction)
        case working
        case finished(SetupAction)
        case failed(String)
    }

    public private(set) var phase: Phase = .loading
    public private(set) var state: SetupState?
    public var selectedName: String?

    private let dependencies: SetupDependencies
    private let onFinish: @MainActor (SetupOutcome) -> Void
    private let nativeIntel: Bool
    private var reported = false

    public init(dependencies: SetupDependencies, nativeIntel: Bool = SetupViewModel.runsNativelyOnIntel,
                onFinish: @escaping @MainActor (SetupOutcome) -> Void = { _ in }) {
        self.dependencies = dependencies
        self.nativeIntel = nativeIntel
        self.onFinish = onFinish
    }

    public static var runsNativelyOnIntel: Bool {
        #if arch(x86_64)
        var translated: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let status = sysctlbyname("sysctl.proc_translated", &translated, &size, nil, 0)
        return status != 0 || translated == 0
        #else
        return false
        #endif
    }

    public var candidates: [SetupQueue] { state?.candidates ?? [] }

    public var selected: SetupQueue? {
        guard let state else { return nil }
        if let selectedName, let match = state.candidates.first(where: { $0.name == selectedName }) { return match }
        return state.needsSelection ? nil : state.candidates.first
    }

    public var needsSelection: Bool { (state?.needsSelection ?? false) && selected == nil }

    public var offers: [SetupAction] {
        guard let state, !needsSelection else { return [] }
        return state.offers(for: selected)
    }

    public var currentDriverName: String {
        guard let name = selected?.driverName, !name.isEmpty else { return SetupText.string("driver.unknown") }
        return name
    }

    public var summaryKey: String {
        guard let queue = selected else { return needsSelection ? "summary.pick" : "summary.none" }
        switch queue.driver {
        case .none: return "summary.none"
        case .vendorIntel: return nativeIntel ? "summary.vendorIntelMac" : "summary.vendor"
        case .other: return "summary.other"
        case .native: return offers.contains(.update) ? "summary.nativeOlder" : "summary.nativeCurrent"
        }
    }

    public var summary: String {
        switch summaryKey {
        case "summary.other": SetupText.string(summaryKey, [currentDriverName])
        case "summary.nativeOlder", "summary.nativeCurrent": SetupText.string(summaryKey, [state?.receipt?.version ?? ""])
        default: SetupText.string(summaryKey)
        }
    }

    public var confirmationText: String? {
        guard case .confirming(let action) = phase else { return nil }
        switch action {
        case .switchQueue:
            return SetupText.string("confirm.switch", [selected?.name ?? "", currentDriverName])
        case .uninstall:
            let key = state?.uninstallWarnsAboutRestoredDriver() == true ? "confirm.uninstall.restore27" : "confirm.uninstall"
            return SetupText.string(key)
        case .createQueue, .update:
            return nil
        }
    }

    public func load() async {
        phase = .loading
        do {
            state = try await dependencies.inspector.inspect()
            if let state, selectedName == nil, state.candidates.count == 1 { selectedName = state.candidates[0].name }
            phase = .ready
        } catch {
            phase = .failed(SetupText.string("error.inspect"))
        }
    }

    public func request(_ action: SetupAction) async {
        guard offers.contains(action) else { return }
        switch action {
        case .switchQueue, .uninstall: phase = .confirming(action)
        case .createQueue, .update: await perform(action)
        }
    }

    public func confirm() async {
        guard case .confirming(let action) = phase else { return }
        await perform(action)
    }

    public func cancelConfirmation() {
        guard case .confirming = phase else { return }
        phase = .ready
    }

    public func dismiss() {
        guard !reported else { return }
        reported = true
        onFinish(.cancelled)
    }

    public func close() {
        guard !reported else { return }
        reported = true
        onFinish(.completed)
    }

    private func perform(_ action: SetupAction) async {
        guard let state else { return }
        phase = .working
        do {
            let plan = try state.plan(action, queue: selected)
            switch try await dependencies.executor.run(plan) {
            case .completed:
                await refreshAfter(action)
            case .cancelled:
                phase = .ready
            case .failed(let reason):
                phase = .failed(Self.message(for: reason))
            }
        } catch {
            phase = .failed(SetupText.string("error.invalidInput"))
        }
    }

    private func refreshAfter(_ action: SetupAction) async {
        state = try? await dependencies.inspector.inspect()
        if let state, !state.candidates.contains(where: { $0.name == selectedName }) { selectedName = state.candidates.first?.name }
        phase = .finished(action)
    }

    static func message(for reason: SetupFailureReason) -> String {
        if case .unknown(let text) = reason, !text.isEmpty { return SetupText.string("error.unknown.detail", [text]) }
        return SetupText.string(reason.key)
    }
}
