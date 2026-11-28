import MFCCore
import SetupKit
import SwiftUI

public struct SetupSheetView: View {
    @State private var model: SetupViewModel

    public init(model: SetupViewModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(verbatim: SetupText.string("title")).font(.title2.bold())
            content
            Spacer(minLength: 0)
            footer
        }
        .padding(24)
        .frame(minWidth: 460, minHeight: 280)
        .task { await model.load() }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .loading:
            ProgressView(SetupText.string("loading"))
        case .working:
            ProgressView(SetupText.string("working"))
        case .failed(let message):
            Text(verbatim: message).foregroundStyle(.red)
        case .finished(let action):
            Text(verbatim: SetupText.string(Self.doneKey(action)))
        case .confirming:
            Text(verbatim: model.confirmationText ?? "")
        case .ready:
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: model.summary)
                if model.candidates.count > 1 {
                    Picker(SetupText.string("picker.title"), selection: $model.selectedName) {
                        Text(verbatim: "").tag(String?.none)
                        ForEach(model.candidates) { queue in
                            Text(verbatim: queue.name).tag(Optional(queue.name))
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var footer: some View {
        HStack {
            switch model.phase {
            case .ready:
                Button(SetupText.string("action.close")) { model.dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                ForEach(model.offers, id: \.self) { action in
                    Button(SetupText.string(Self.actionKey(action))) { Task { await model.request(action) } }
                }
            case .confirming:
                Button(SetupText.string("action.cancel")) { model.cancelConfirmation() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(SetupText.string("action.continue")) { Task { await model.confirm() } }
            case .failed:
                Button(SetupText.string("action.close")) { model.dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(SetupText.string("action.retry")) { Task { await model.load() } }
            case .finished:
                Spacer()
                Button(SetupText.string("action.done")) { model.close() }.keyboardShortcut(.defaultAction)
            case .loading, .working:
                Spacer()
            }
        }
    }

    nonisolated static func actionKey(_ action: SetupAction) -> String {
        switch action {
        case .createQueue: "action.create"
        case .switchQueue: "action.switch"
        case .update: "action.update"
        case .uninstall: "action.uninstall"
        }
    }

    nonisolated static func doneKey(_ action: SetupAction) -> String {
        action == .uninstall ? "done.uninstall" : "done.install"
    }
}
