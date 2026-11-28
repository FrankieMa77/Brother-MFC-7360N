import MFCCore
import SwiftUI

public struct PrinterRootView: View {
    @State private var model: PrinterModel
    @Environment(\.scenePhase) private var scenePhase

    public init(dependencies: PrinterDependencies, onSetUpPrinter: (@MainActor () -> Void)? = nil) {
        _model = State(initialValue: PrinterModel(dependencies: dependencies, onSetUpPrinter: onSetUpPrinter))
    }

    init(model: PrinterModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        Form {
            if model.needsSetup {
                SetUpSection(model: model)
            } else {
                if let notice = model.notice { NoticeSection(message: notice) }
                if let error = model.errorMessage { ErrorSection(text: error) }
                StatusSection(model: model)
                OptionsSection(model: model)
                if model.showsStatusRows { DeviceSection(model: model) }
                TestPageSection(model: model)
                JobsSection(model: model, collapsible: true)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Text(printer: "printer.title"))
        .printerLifecycle(model: model, scenePhase: scenePhase)
        .printerToolbar(model: model)
        .printerConfirmations(model: model)
        .sheet(item: $model.replacementDraft) { draft in ReplacementSheet(model: model, part: draft.part) }
    }
}

public struct JobsRootView: View {
    @State private var model: PrinterModel
    @Environment(\.scenePhase) private var scenePhase

    public init(dependencies: PrinterDependencies, onSetUpPrinter: (@MainActor () -> Void)? = nil) {
        _model = State(initialValue: PrinterModel(dependencies: dependencies, onSetUpPrinter: onSetUpPrinter))
    }

    init(model: PrinterModel) {
        _model = State(initialValue: model)
    }

    public var body: some View {
        Form {
            if model.needsSetup {
                SetUpSection(model: model)
            } else {
                if let error = model.errorMessage { ErrorSection(text: error) }
                JobsSection(model: model)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Text(printer: "jobs.title"))
        .printerLifecycle(model: model, scenePhase: scenePhase)
        .printerToolbar(model: model)
        .printerConfirmations(model: model)
    }
}

extension View {
    func printerLifecycle(model: PrinterModel, scenePhase: ScenePhase) -> some View {
        self
            .task {
                if scenePhase != .background { model.startPolling() }
                await model.refresh(force: true)
            }
            .onDisappear { model.stopPolling() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { model.stopPolling() } else { model.startPolling() }
            }
    }

    func printerToolbar(model: PrinterModel) -> some View {
        toolbar {
            ToolbarItem(placement: .automatic) {
                Button {
                    Task { await model.refresh(force: true) }
                } label: {
                    Label {
                        Text(printer: "action.refresh")
                    } icon: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .keyboardShortcut("r", modifiers: .command)
                .help(PrinterText.string("action.refresh.help"))
            }
        }
    }

    func printerConfirmations(model: PrinterModel) -> some View {
        let binding = Binding<Bool>(
            get: { model.isConfirmationPresented },
            set: { model.isConfirmationPresented = $0 }
        )
        return confirmationDialog(
            Text(verbatim: ConfirmationText.title(model.confirmation)),
            isPresented: binding,
            titleVisibility: .visible,
            presenting: model.confirmation
        ) { pending in
            Button(ConfirmationText.action(pending), role: pending.isDestructive ? .destructive : nil) {
                Task { await model.confirm() }
            }
            Button(PrinterText.string("action.dontDo"), role: .cancel) { model.dismissConfirmation() }
        } message: { pending in
            Text(verbatim: ConfirmationText.message(pending))
        }
    }
}

extension Confirmation {
    var isDestructive: Bool {
        switch self {
        case .cancelJob: true
        default: false
        }
    }
}

enum ConfirmationText {
    static func title(_ confirmation: Confirmation?) -> String {
        switch confirmation {
        case .testPage: PrinterText.string("confirm.testPage.title")
        case .cancelJob(_, let name): PrinterText.string("confirm.cancel.title", [name])
        case nil: ""
        }
    }

    static func message(_ confirmation: Confirmation?) -> String {
        switch confirmation {
        case .testPage: PrinterText.string("confirm.testPage.message")
        case .cancelJob: PrinterText.string("confirm.cancel.message")
        case nil: ""
        }
    }

    static func action(_ confirmation: Confirmation?) -> String {
        switch confirmation {
        case .testPage: PrinterText.string("action.testPage.confirm")
        case .cancelJob: PrinterText.string("action.cancelJob.confirm")
        case nil: ""
        }
    }
}

struct SetUpSection: View {
    let model: PrinterModel

    var body: some View {
        Section {
            ContentUnavailableView {
                Label {
                    Text(printer: "setup.title")
                } icon: {
                    Image(systemName: "printer")
                }
            } description: {
                Text(printer: "setup.detail")
            } actions: {
                if model.canSetUpPrinter {
                    Button {
                        model.requestSetUp()
                    } label: {
                        Text(printer: "setup.action")
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
    }
}

struct NoticeSection: View {
    let message: Message

    var body: some View {
        Section {
            Label {
                Text(verbatim: message.resolved())
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
        }
    }
}

struct ErrorSection: View {
    let text: String

    var body: some View {
        Section {
            Label {
                Text(verbatim: text)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        }
    }
}

struct StatusSection: View {
    let model: PrinterModel

    var body: some View {
        Section {
            if let attributes = model.attributes {
                LabeledContent {
                    HStack(spacing: 6) {
                        Circle().fill(color(for: attributes.state)).frame(width: 9, height: 9)
                        Text(verbatim: PrinterText.string("state.\(attributes.state.rawValue)"))
                    }
                } label: {
                    Text(printer: "status.state")
                }
                LabeledContent {
                    VStack(alignment: .trailing, spacing: 2) {
                        ForEach(Array(model.statusMessages.enumerated()), id: \.offset) { _, message in
                            Text(verbatim: message.resolved())
                        }
                    }
                } label: {
                    Text(printer: "status.reasons")
                }
                LabeledContent {
                    Text(verbatim: attributes.makeAndModel)
                } label: {
                    Text(printer: "status.driver")
                }
                LabeledContent {
                    Text(verbatim: String(attributes.queuedJobCount))
                } label: {
                    Text(printer: "status.queued")
                }
                if model.showsStatusRows { DeviceStatusRows(model: model) }
                if !model.supplyRows.isEmpty { SupplyRows(model: model) }
                if model.canPause { PauseRow(model: model) }
            } else if !model.hasLoaded {
                ProgressView()
            } else {
                Text(printer: "status.unknown")
            }
        } header: {
            Text(printer: "section.status")
        }
    }

    private func color(for state: PrinterState) -> Color {
        switch state {
        case .idle: .green
        case .processing: .blue
        case .stopped: .red
        case .unknown: .gray
        }
    }
}

struct JobsSection: View {
    let model: PrinterModel
    var collapsible = false
    @State private var expanded = false

    var body: some View {
        Section {
            if !collapsible || expanded {
                if model.jobs.isEmpty {
                    Text(printer: "jobs.empty").foregroundStyle(.secondary)
                }
                ForEach(model.activeJobs + model.recentJobs) { job in
                    JobRow(job: job, canCancel: model.canCancel(job)) { model.requestCancel(job) }
                }
            }
        } header: {
            if collapsible {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                        Text(printer: "section.jobs")
                        if !model.activeJobs.isEmpty {
                            Text(verbatim: String(model.activeJobs.count))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Text(printer: "section.jobs")
            }
        }
    }
}

struct JobRow: View {
    let job: PrintJob
    let canCancel: Bool
    let onCancel: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: JobDisplay.title(job)).lineLimit(1)
                HStack(spacing: 6) {
                    Text(verbatim: PrinterText.string("job.state.\(job.state.rawValue)"))
                    if !job.user.isEmpty { Text(verbatim: job.user) }
                    if let sheets = job.sheets {
                        Text(verbatim: PrinterText.string("jobs.sheets", [String(sheets)]))
                    }
                    if let date = job.completedAt ?? job.createdAt {
                        Text(date, format: .dateTime.month().day().hour().minute())
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if canCancel {
                Button(action: onCancel) {
                    Label {
                        Text(printer: "action.cancelJob")
                    } icon: {
                        Image(systemName: "xmark.circle")
                    }
                    .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help(PrinterText.string("action.cancelJob"))
            }
        }
    }
}

struct OptionsSection: View {
    @Bindable var model: PrinterModel

    var body: some View {
        Section {
            if let ppd = model.ppd {
                ForEach(ppd.options) { option in
                    OptionRow(model: model, option: option)
                }
            } else {
                Text(printer: "options.unavailable").foregroundStyle(.secondary)
            }
        } header: {
            Text(printer: "section.options")
        }
    }
}

struct OptionRow: View {
    let model: PrinterModel
    let option: PPDOption

    var body: some View {
        Picker(selection: Binding(
            get: { model.value(for: option) ?? "" },
            set: { choice in Task { await model.select(option: option, choice: choice) } }
        )) {
            ForEach(option.choices, id: \.keyword) { choice in
                Text(verbatim: OptionNames.choiceTitle(choice, of: option)).tag(choice.keyword)
            }
        } label: {
            Text(verbatim: OptionNames.optionTitle(option))
        }
    }
}

struct TestPageSection: View {
    let model: PrinterModel

    var body: some View {
        Section {
            Button {
                model.requestTestPage()
            } label: {
                Label {
                    Text(printer: "action.testPage")
                } icon: {
                    Image(systemName: "doc.text")
                }
            }
            .disabled(model.isBusy)
            if let error = model.errorMessage {
                Text(verbatim: error).foregroundStyle(.red).font(.callout)
            }
        } header: {
            Text(printer: "section.test")
        } footer: {
            Text(printer: "testPage.note")
        }
    }
}

enum JobDisplay {
    static func title(_ job: PrintJob) -> String {
        job.name.isEmpty ? PrinterText.string("jobs.private") : job.name
    }
}

struct PauseRow: View {
    let model: PrinterModel

    var body: some View {
        Button {
            Task { await model.setQueuePaused(!model.isQueuePaused) }
        } label: {
            Text(printer: model.isQueuePaused ? "action.resume" : "action.pause")
        }
        .disabled(model.isBusy)
    }
}

struct DeviceStatusRows: View {
    let model: PrinterModel

    var body: some View {
        let status = model.deviceStatus
        LabeledContent {
            Text(verbatim: PrinterText.string(StatusFormat.tonerKey(status?.toner ?? .unknown)))
        } label: {
            Text(printer: "status.toner")
        }
        if let pages = status?.pageCount {
            LabeledContent {
                Text(verbatim: StatusFormat.pages(pages))
            } label: {
                Text(printer: "status.pages")
            }
        }
        if let status, let message = StatusFormat.deviceMessage(status) {
            LabeledContent {
                Text(verbatim: message.resolved())
            } label: {
                Text(printer: "status.device")
            }
        }
        LabeledContent {
            HStack {
                if let checked = status?.checkedAt {
                    Text(verbatim: PrinterText.string("status.checked", [StatusFormat.checked(checked, now: Date())]))
                } else {
                    Text(printer: "status.notChecked")
                }
                Button {
                    Task { await model.refreshDeviceStatus() }
                } label: {
                    Text(printer: "action.checkStatus")
                }
                .disabled(model.isBusy)
            }
        } label: {
            Text(printer: "status.check")
        }
    }
}

struct DeviceSection: View {
    let model: PrinterModel
    @State private var sleepText = ""

    var body: some View {
        let status = model.deviceStatus
        Section {
            LabeledContent {
                HStack {
                    TextField("", text: $sleepText)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 60)
                        .onSubmit(applySleep)
                    Button(action: applySleep) {
                        Text(printer: "device.set")
                    }
                    .disabled(model.isBusy || Int(sleepText).map { !DeviceSetting.sleepMinutes.range.contains($0) } ?? true)
                }
            } label: {
                Text(printer: "device.sleep")
            }
            Toggle(isOn: Binding(
                get: { DeviceSetting.tonerSave.current(in: status) == 1 },
                set: { value in Task { await model.setDeviceDefault(.tonerSave, value: value ? 1 : 0) } }
            )) {
                Text(printer: "device.tonerSave")
            }
            Picker(selection: Binding(
                get: { DeviceSetting.density.current(in: status) ?? 0 },
                set: { value in Task { await model.setDeviceDefault(.density, value: value) } }
            )) {
                ForEach(Array(DeviceSetting.density.range), id: \.self) { value in
                    Text(verbatim: value > 0 ? "+\(value)" : "\(value)").tag(value)
                }
            } label: {
                Text(printer: "device.density")
            }
        } header: {
            Text(printer: "section.device")
        } footer: {
            Text(printer: "device.note")
        }
        .disabled(model.isBusy)
        .onAppear { sleepText = DeviceSetting.sleepMinutes.current(in: status).map(String.init) ?? "" }
    }

    private func applySleep() {
        guard let value = Int(sleepText) else { return }
        Task { await model.setDeviceDefault(.sleepMinutes, value: value) }
    }
}

struct SupplyRows: View {
    let model: PrinterModel

    var body: some View {
        ForEach(model.supplyRows, id: \.part) { row in
            LabeledContent {
                VStack(alignment: .trailing, spacing: 3) {
                    Text(verbatim: row.statusMessage.resolved())
                    if let estimate = row.estimate {
                        ProgressView(value: estimate.fraction)
                            .tint(estimate.isLow ? .orange : .accentColor)
                            .frame(width: 120)
                        if estimate.isLow {
                            Text(printer: "supply.low").font(.caption).foregroundStyle(.orange)
                        }
                    }
                }
            } label: {
                Text(verbatim: PrinterText.string(row.titleKey, [row.record?.modelID ?? "-"]))
            }
        }
        if model.canRecordSupplies {
            HStack {
                Button {
                    Task { await model.beginReplacement(part: .toner) }
                } label: {
                    Text(printer: "action.replacedToner")
                }
                Button {
                    Task { await model.beginReplacement(part: .drum) }
                } label: {
                    Text(printer: "action.replacedDrum")
                }
            }
            .disabled(model.isBusy)
        }
    }
}

struct ReplacementSheet: View {
    @Bindable var model: PrinterModel
    let part: SupplyPart

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(printer: part == .toner ? "replace.title.toner" : "replace.title.drum").font(.headline)
            if let draft = Binding($model.replacementDraft) {
                Picker(selection: draft.modelID) {
                    ForEach(SupplyCatalog.models(for: part)) { entry in
                        Text(verbatim: PrinterText.string("replace.modelOption", [entry.id, StatusFormat.pages(entry.ratedPages)]))
                            .tag(entry.id)
                    }
                } label: {
                    Text(printer: "replace.model")
                }
                TextField(PrinterText.string("replace.page"), text: draft.pageText)
                Text(printer: "replace.note").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button(role: .cancel) {
                    model.cancelReplacement()
                } label: {
                    Text(printer: "action.dontDo")
                }
                .keyboardShortcut(.cancelAction)
                Button {
                    Task { await model.saveReplacement() }
                } label: {
                    Text(printer: "replace.save")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.replacementDraft?.isValid != true || model.isBusy)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
