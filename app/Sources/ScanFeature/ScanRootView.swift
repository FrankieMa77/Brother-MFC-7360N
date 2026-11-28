import AppKit
import MFCCore
import SwiftUI

public struct ScanRootView: View {
    @State private var session: ScanSession
    @State private var showSave = false
    @State private var showCopy = false
    @State private var editorDraft: ScanProfile?

    public init(dependencies: ScanDependencies) {
        _session = State(initialValue: ScanSession(dependencies: dependencies))
    }

    init(session: ScanSession) {
        _session = State(initialValue: session)
    }

    public var body: some View {
        ScanContentView(session: session, showSave: $showSave, showCopy: $showCopy, editorDraft: $editorDraft)
            .task { await session.load() }
    }
}

struct ScanContentView: View {
    let session: ScanSession
    @Binding var showSave: Bool
    @Binding var showCopy: Bool
    @Binding var editorDraft: ScanProfile?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                MainArea(session: session)
                Divider()
                InspectorView(session: session, editorDraft: $editorDraft)
                    .frame(width: 300)
            }
            Divider()
            PageStrip(session: session)
                .frame(height: 132)
        }
        .frame(minWidth: 860, minHeight: 600)
        .toolbar { toolbarContent }
        .sheet(isPresented: $showSave) { SaveSheet(session: session, isPresented: $showSave) }
        .sheet(isPresented: $showCopy) { CopySheet(session: session, isPresented: $showCopy) }
        .sheet(item: $editorDraft) { draft in
            ProfileEditorView(session: session, draft: draft) { editorDraft = nil }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if session.profile.source == .platen {
                Button {
                    session.startPreview()
                } label: {
                    Label { t(.actionPreview) } icon: { Image(systemName: "eye") }
                }
                .disabled(!session.canPreview)
            }
            if session.isBusy {
                Button {
                    session.cancel()
                } label: {
                    Label { t(.actionCancel) } icon: { Image(systemName: "xmark.circle") }
                }
                .keyboardShortcut(".", modifiers: .command)
            } else {
                Button {
                    session.startScan()
                } label: {
                    Label { t(.actionScan) } icon: { Image(systemName: "scanner") }
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(!session.canScan)
            }
            Button {
                session.prepareCopy()
                showCopy = true
            } label: {
                Label { t(.actionCopy) } icon: { Image(systemName: "doc.on.doc") }
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(!session.canCopy)
            .help(session.dependencies.printer == nil ? ScanText.string(.copyUnavailable) : "")
            Button {
                session.prepareSave()
                showSave = true
            } label: {
                Label { t(.actionSave) } icon: { Image(systemName: "square.and.arrow.down") }
            }
            .keyboardShortcut("s", modifiers: .command)
            .disabled(!session.canSave)
        }
    }
}

struct MainArea: View {
    let session: ScanSession

    private var hasPreview: Bool { session.previewImage != nil }
    private var hasPage: Bool { session.pagePreviewImage != nil }

    var body: some View {
        VStack(spacing: 0) {
            banners
            if session.profile.source == .platen && (hasPreview || hasPage) {
                Picker(selection: Binding(get: { session.mode }, set: { session.mode = $0 })) {
                    t(.viewPreview).tag(ScanSession.ViewMode.preview)
                    t(.viewPage).tag(ScanSession.ViewMode.page)
                } label: {
                    EmptyView()
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 320)
                .padding(.top, 10)
            }
            ZStack {
                content
                if session.isBusy {
                    ProgressOverlay(session: session)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    @ViewBuilder
    private var content: some View {
        if session.mode == .page, let image = session.pagePreviewImage {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .shadow(radius: 3)
                .padding(20)
        } else if session.profile.source == .platen, session.mode == .preview, let image = session.previewImage {
            VStack(spacing: 6) {
                SelectionCanvas(image: image, selection: session.selection) { rect in
                    if let rect { session.setSelection(rect) } else { session.clearSelection() }
                }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                t(.previewHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 8)
            }
        } else {
            ContentUnavailableView {
                Label { t(.emptyTitle) } icon: { Image(systemName: "scanner") }
            } description: {
                t(session.profile.source == .platen ? .emptyPlaten : .emptyFeeder)
            }
        }
    }

    @ViewBuilder
    private var banners: some View {
        if let issue = session.issue {
            IssueBanner(issue: issue, session: session)
        }
        if !session.savedURLs.isEmpty {
            SavedBanner(session: session)
        }
        if let job = session.copyJobID {
            CopyBanner(session: session, job: job)
        }
        if !session.skippedPages.isEmpty {
            SkippedBanner(session: session)
        }
    }
}

struct ProgressOverlay: View {
    let session: ScanSession

    var body: some View {
        VStack(spacing: 10) {
            ProgressView()
            Text(verbatim: message)
                .font(.callout)
                .monospacedDigit()
            if session.phase != .saving {
                Button { session.cancel() } label: { t(.actionCancel) }
            }
        }
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private var message: String {
        switch session.phase {
        case .saving: ScanText.string(.statusSaving)
        case .copying: ScanText.string(.statusCopying)
        case .previewing:
            session.progress.map { ScanText.string(.statusPreviewing) + " " + ByteCountFormatter.string(fromByteCount: Int64($0.bytes), countStyle: .file) }
                ?? ScanText.string(.statusPreviewing)
        default:
            if let progress = session.progress {
                ScanText.string(.progressPage, String(progress.page),
                                ByteCountFormatter.string(fromByteCount: Int64(progress.bytes), countStyle: .file))
            } else {
                ScanText.string(.statusScanning)
            }
        }
    }
}

struct IssueBanner: View {
    let issue: ScanSession.Issue
    let session: ScanSession

    private var message: String {
        switch issue {
        case .scan(let failure): ScanText.message(for: failure)
        case .save(let text): ScanText.string(.saveFailed, text)
        case .generic(let text): ScanText.string(.errorGeneric, text)
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                t(.errorTitle).font(.headline)
                Text(verbatim: message)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if case .scan(let failure) = issue, failure == .unreachable {
                Button { Task { await session.reload() } } label: { t(.actionRetry) }
            }
            Button { session.issue = nil } label: { t(.actionDismiss) }
        }
        .padding(12)
        .background(Color.orange.opacity(0.15))
        .overlay(alignment: .bottom) { Divider() }
    }
}

struct SavedBanner: View {
    let session: ScanSession

    private var message: String {
        session.savedURLs.count == 1
            ? ScanText.string(.saveDone, session.savedURLs[0].lastPathComponent)
            : ScanText.string(.saveDoneMultiple, String(session.savedURLs.count))
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            Text(verbatim: message).lineLimit(1).truncationMode(.middle)
            Spacer()
            Button { session.reveal() } label: { t(.actionReveal) }
            Button { session.openSaved() } label: { t(.actionOpen) }
            Button { session.savedURLs = [] } label: { t(.actionDismiss) }
        }
        .padding(12)
        .background(Color.green.opacity(0.12))
        .overlay(alignment: .bottom) { Divider() }
    }
}

struct CopyBanner: View {
    let session: ScanSession
    let job: Int

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "printer.fill").foregroundStyle(.green)
            tf(.copySent, String(job))
            Spacer()
            Button { session.copyJobID = nil } label: { t(.actionDismiss) }
        }
        .padding(12)
        .background(Color.green.opacity(0.12))
        .overlay(alignment: .bottom) { Divider() }
    }
}

struct SkippedBanner: View {
    let session: ScanSession

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.badge.minus").foregroundStyle(.secondary)
            tf(.skippedTitle, String(session.skippedPages.count))
            Spacer()
            Button { session.restoreSkipped() } label: { t(.actionRestoreSkipped) }
        }
        .padding(12)
        .background(Color.secondary.opacity(0.1))
        .overlay(alignment: .bottom) { Divider() }
    }
}
