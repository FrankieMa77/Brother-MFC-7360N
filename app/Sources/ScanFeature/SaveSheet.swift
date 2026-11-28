import AppKit
import MFCCore
import SwiftUI

enum FolderPicker {
    @MainActor
    static func choose(startingAt url: URL) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = url
        panel.message = ScanText.string(.openpanelMessage)
        panel.prompt = ScanText.string(.actionChooseFolder).replacingOccurrences(of: "…", with: "")
        return panel.runModal() == .OK ? panel.url : nil
    }
}

struct SaveSheet: View {
    let session: ScanSession
    @Binding var isPresented: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            t(.saveTitle).font(.title2.bold())
            Form {
                TextField(text: Binding(get: { session.saveName }, set: { session.saveName = $0 })) {
                    t(.saveFileName)
                }
                LabeledContent {
                    HStack {
                        Text(verbatim: session.saveDestination.path(percentEncoded: false))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button { chooseFolder() } label: { t(.actionChooseFolder) }
                    }
                } label: {
                    t(.saveDestination)
                }
                LabeledContent {
                    Text(verbatim: ScanText.string(ScanText.key(for: session.profile.output)))
                } label: {
                    t(.fieldFormat)
                }
                LabeledContent {
                    tf(.pagesCount, String(session.pages.count))
                } label: {
                    t(.pagesTitle)
                }
            }
            .formStyle(.grouped)
            tf(.savePreview, previewName)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)
            HStack {
                Spacer()
                Button { isPresented = false } label: { t(.actionCancel) }
                    .keyboardShortcut(.cancelAction)
                Button {
                    Task {
                        if await session.save() { isPresented = false }
                    }
                } label: { t(.actionSaveConfirm) }
                .keyboardShortcut(.defaultAction)
                .disabled(session.phase == .saving)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private var previewName: String {
        let name = NameTemplate.sanitize(session.saveName)
        let ext = session.profile.output == .jpeg ? "jpg" : session.profile.output.rawValue
        return "\(name).\(ext)"
    }

    private func chooseFolder() {
        if let url = FolderPicker.choose(startingAt: session.saveDestination) {
            session.saveDestination = url
            session.updateSaveName()
        }
    }
}

struct ProfileEditorView: View {
    let session: ScanSession
    @State var draft: ScanProfile
    let onClose: () -> Void

    init(session: ScanSession, draft: ScanProfile, onClose: @escaping () -> Void) {
        self.session = session
        _draft = State(initialValue: draft)
        self.onClose = onClose
    }

    private var isNew: Bool { !session.profiles.contains { $0.id == draft.id } }

    private var sources: [ScanSource] { session.availableSources }

    private var resolutions: [Int] { session.availableResolutions(for: draft.source) }

    private var colors: [ScanColor] { session.availableColors(for: draft.source) }

    private var canSave: Bool {
        draft.isBuiltIn || !draft.name.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            t(isNew ? .editorNew : .editorEdit).font(.title2.bold())
            if draft.isBuiltIn {
                t(.editorBuiltin).font(.caption).foregroundStyle(.secondary)
            }
            Form {
                if draft.isBuiltIn {
                    LabeledContent { Text(verbatim: ScanText.profileName(draft)) } label: { t(.fieldName) }
                } else {
                    TextField(text: $draft.name) { t(.fieldName) }
                }
                Picker(selection: $draft.source) {
                    ForEach(sources, id: \.self) { t(ScanText.key(for: $0)).tag($0) }
                } label: { t(.fieldSource) }
                Picker(selection: $draft.color) {
                    ForEach(colors, id: \.self) { t(ScanText.key(for: $0)).tag($0) }
                } label: { t(.fieldColor) }
                Picker(selection: $draft.resolution) {
                    ForEach(resolutions, id: \.self) { tf(.resolutionValue, String($0)).tag($0) }
                } label: { t(.fieldResolution) }
                Picker(selection: $draft.paper) {
                    ForEach(PaperSize.allCases, id: \.self) { t(ScanText.key(for: $0)).tag($0) }
                } label: { t(.fieldPaper) }
                Picker(selection: $draft.output) {
                    ForEach(OutputFormat.allCases, id: \.self) { t(ScanText.key(for: $0)).tag($0) }
                } label: { t(.fieldFormat) }
                Toggle(isOn: $draft.document.searchable) { t(.fieldSearchable) }
                    .disabled(draft.output != .pdf)
                VStack(alignment: .leading) {
                    t(.fieldBrightness)
                    Slider(value: $draft.adjustments.brightness, in: -0.5...0.5)
                }
                VStack(alignment: .leading) {
                    t(.fieldContrast)
                    Slider(value: $draft.adjustments.contrast, in: 0.5...2)
                }
                Toggle(isOn: Binding(get: { draft.adjustments.threshold != nil },
                                     set: { draft.adjustments.threshold = $0 ? 0.5 : nil })) {
                    t(.fieldBlackWhite)
                }
                Toggle(isOn: $draft.adjustments.autoCrop) { t(.fieldAutoCrop) }
                Toggle(isOn: $draft.adjustments.deskew) { t(.fieldDeskew) }
                Toggle(isOn: $draft.skipBlankPages) { t(.fieldSkipBlank) }
                if let threshold = draft.adjustments.threshold {
                    VStack(alignment: .leading) {
                        t(.fieldThreshold)
                        Slider(value: Binding(get: { threshold }, set: { draft.adjustments.threshold = $0 }), in: 0.1...0.9)
                    }
                }
                VStack(alignment: .leading) {
                    TextField(text: $draft.nameTemplate) { t(.fieldNameTemplate) }
                    t(.fieldNameTemplateHint).font(.caption).foregroundStyle(.secondary)
                }
                LabeledContent {
                    HStack {
                        if let path = draft.destinationPath {
                            Text(verbatim: path).lineLimit(1).truncationMode(.middle)
                        } else {
                            t(.folderDefault)
                        }
                        Button { chooseFolder() } label: { t(.actionChooseFolder) }
                    }
                } label: { t(.fieldDestination) }
            }
            .formStyle(.grouped)
            HStack {
                if !isNew {
                    Button(role: .destructive) {
                        Task {
                            await session.deleteProfile(draft.id)
                            onClose()
                        }
                    } label: { t(draft.isBuiltIn ? .actionResetProfile : .actionDeleteProfile) }
                }
                Spacer()
                Button { onClose() } label: { t(.actionCancel) }
                    .keyboardShortcut(.cancelAction)
                Button {
                    Task {
                        await session.saveProfile(draft)
                        onClose()
                    }
                } label: { t(.actionSaveConfirm) }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
        }
        .padding(20)
        .frame(width: 520, height: 640)
    }

    private func chooseFolder() {
        let start = draft.destinationURL
        if let url = FolderPicker.choose(startingAt: start) {
            draft.destinationPath = url.path(percentEncoded: false)
        }
    }
}

struct CopySheet: View {
    let session: ScanSession
    @Binding var isPresented: Bool

    private var summary: String {
        let pages = session.copySettings.source == .platen ? ScanText.string(.copyOnePage) : ScanText.string(.copyAllSheets)
        return ScanText.string(.copySummary, pages, String(session.copySettings.copies))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            t(.copyTitle).font(.title2.bold())
            Form {
                Stepper(value: Binding(get: { session.copySettings.copies }, set: { session.copySettings.copies = $0 }),
                        in: CopySettings.copiesRange) {
                    LabeledContent { Text(verbatim: String(session.copySettings.copies)).monospacedDigit() } label: { t(.copyCopies) }
                }
                Picker(selection: Binding(get: { session.copySettings.source }, set: { session.copySettings.source = $0 })) {
                    ForEach(session.availableSources, id: \.self) { t(ScanText.key(for: $0)).tag($0) }
                } label: { t(.fieldSource) }
                VStack(alignment: .leading) {
                    LabeledContent {
                        tf(.copyPercent, String(Int((session.copySettings.lighten * 100).rounded())))
                            .monospacedDigit()
                    } label: { t(.copyLighten) }
                    Slider(value: Binding(get: { session.copySettings.lighten }, set: { session.copySettings.lighten = $0 }), in: 0...1)
                }
            }
            .formStyle(.grouped)
            Text(verbatim: summary).font(.callout)
            t(.copyHint).font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button { isPresented = false } label: { t(.actionCancel) }
                    .keyboardShortcut(.cancelAction)
                Button {
                    isPresented = false
                    session.startCopy()
                } label: { t(.actionCopyConfirm) }
                .keyboardShortcut(.defaultAction)
                .disabled(!session.canCopy)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}
