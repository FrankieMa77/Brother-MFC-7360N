import MFCCore
import SwiftUI

struct InspectorView: View {
    let session: ScanSession
    @Binding var editorDraft: ScanProfile?

    private var adjustments: Binding<Adjustments> {
        Binding(get: { session.profile.adjustments }, set: { session.setAdjustments($0) })
    }

    var body: some View {
        Form {
            Section {
                Picker(selection: Binding(get: { session.profile.id }, set: { session.select(profileID: $0) })) {
                    ForEach(session.profiles) { profile in
                        Text(verbatim: session.displayName(profile)).tag(profile.id)
                    }
                } label: {
                    t(.sectionProfile)
                }
                Button { editorDraft = session.profile } label: { t(.actionEditProfile) }
                Button { editorDraft = session.newProfileDraft() } label: { t(.actionNewProfile) }
            }
            Section {
                Picker(selection: Binding(get: { session.profile.source }, set: { session.setSource($0) })) {
                    ForEach(session.availableSources, id: \.self) { source in
                        t(ScanText.key(for: source)).tag(source)
                    }
                } label: { t(.fieldSource) }
                Picker(selection: Binding(get: { session.profile.color }, set: { session.profile.color = $0 })) {
                    ForEach(session.availableColors, id: \.self) { color in
                        t(ScanText.key(for: color)).tag(color)
                    }
                } label: { t(.fieldColor) }
                Picker(selection: Binding(get: { session.profile.resolution }, set: { session.profile.resolution = $0 })) {
                    ForEach(session.availableResolutions, id: \.self) { value in
                        tf(.resolutionValue, String(value)).tag(value)
                    }
                } label: { t(.fieldResolution) }
                Picker(selection: Binding(get: { session.profile.paper }, set: { session.setPaper($0) })) {
                    ForEach(PaperSize.allCases, id: \.self) { paper in
                        t(ScanText.key(for: paper)).tag(paper)
                    }
                } label: { t(.fieldPaper) }
                regionRow
            } header: {
                t(.sectionScan)
            }
            Section {
                slider(.fieldBrightness, value: Binding(get: { adjustments.wrappedValue.brightness }, set: { adjustments.wrappedValue.brightness = $0 }), range: -0.5...0.5)
                slider(.fieldContrast, value: Binding(get: { adjustments.wrappedValue.contrast }, set: { adjustments.wrappedValue.contrast = $0 }), range: 0.5...2)
                Toggle(isOn: Binding(get: { adjustments.wrappedValue.threshold != nil },
                                     set: { adjustments.wrappedValue.threshold = $0 ? 0.5 : nil })) {
                    t(.fieldBlackWhite)
                }
                if let threshold = adjustments.wrappedValue.threshold {
                    slider(.fieldThreshold, value: Binding(get: { threshold }, set: { adjustments.wrappedValue.threshold = $0 }), range: 0.1...0.9)
                }
                Toggle(isOn: Binding(get: { adjustments.wrappedValue.autoCrop }, set: { adjustments.wrappedValue.autoCrop = $0 })) {
                    t(.fieldAutoCrop)
                }
                Toggle(isOn: Binding(get: { adjustments.wrappedValue.deskew }, set: { adjustments.wrappedValue.deskew = $0 })) {
                    t(.fieldDeskew)
                }
                if session.profile.source == .feeder {
                    Toggle(isOn: Binding(get: { session.profile.skipBlankPages }, set: { session.setSkipBlank($0) })) {
                        t(.fieldSkipBlank)
                    }
                }
            } header: {
                t(.sectionAdjustments)
            }
            if let model = session.capabilities?.makeAndModel {
                Section {
                    tf(.scannerModel, model).foregroundStyle(.secondary).font(.caption)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var regionRow: some View {
        LabeledContent {
            if let region = session.effectiveRegion {
                tf(.regionValue, String(ScanGeometry.millimeters(region.width)), String(ScanGeometry.millimeters(region.height))).monospacedDigit()
            } else {
                t(.paperFullBed)
            }
        } label: {
            t(.fieldRegion)
        }
    }

    private func slider(_ key: ScanKey, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            t(key).font(.callout)
            Slider(value: value, in: range)
        }
    }
}

struct PageStrip: View {
    let session: ScanSession

    var body: some View {
        HStack(spacing: 0) {
            if session.pages.isEmpty {
                t(.pagesEmpty)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(Array(session.pages.enumerated()), id: \.element.id) { index, page in
                            PageThumbnail(session: session, page: page, number: index + 1)
                        }
                        Color.clear
                            .frame(width: 40, height: 90)
                            .dropDestination(for: String.self) { items, _ in
                                guard let id = items.first.flatMap(UUID.init(uuidString:)) else { return false }
                                session.movePage(id, before: nil)
                                return true
                            }
                    }
                    .padding(12)
                }
                Divider()
                VStack(spacing: 8) {
                    tf(.pagesCount, String(session.pages.count)).font(.caption).foregroundStyle(.secondary)
                    Button {
                        if let id = session.selectedPageID { session.rotatePage(id) }
                    } label: {
                        Label { t(.actionRotate) } icon: { Image(systemName: "rotate.right") }
                    }
                    Button(role: .destructive) {
                        if let id = session.selectedPageID { session.deletePage(id) }
                    } label: {
                        Label { t(.actionDelete) } icon: { Image(systemName: "trash") }
                    }
                }
                .controlSize(.small)
                .padding(12)
                .disabled(session.selectedPageID == nil || session.isBusy)
            }
        }
        .background(.bar)
    }
}

struct PageThumbnail: View {
    let session: ScanSession
    let page: ScanSession.Page
    let number: Int

    private var isSelected: Bool { page.id == session.selectedPageID }

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                if let thumbnail = page.thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .scaledToFit()
                        .rotationEffect(.degrees(Double(page.rotation)))
                }
            }
            .frame(width: 72, height: 88)
            .background(Color.white)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.4), lineWidth: isSelected ? 3 : 1))
            tf(.pagesPageLabel, String(number)).font(.caption)
        }
        .contentShape(Rectangle())
        .onTapGesture { session.selectPage(page.id) }
        .draggable(page.id.uuidString)
        .dropDestination(for: String.self) { items, _ in
            guard let id = items.first.flatMap(UUID.init(uuidString:)) else { return false }
            session.movePage(id, before: page.id)
            return true
        }
        .contextMenu {
            Button { session.rotatePage(page.id) } label: { t(.actionRotate) }
            Button { session.shiftPage(page.id, by: -1) } label: { t(.actionMoveEarlier) }
            Button { session.shiftPage(page.id, by: 1) } label: { t(.actionMoveLater) }
            Button(role: .destructive) { session.deletePage(page.id) } label: { t(.actionDelete) }
        }
    }
}
