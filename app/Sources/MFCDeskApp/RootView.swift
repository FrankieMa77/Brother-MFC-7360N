import MFCCore
import PrinterFeature
import ScanFeature
import SetupFeature
import SwiftUI

struct RootView: View {
    @Bindable var model: AppModel

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                List(Destination.allCases, selection: $model.selection) { destination in
                    Label {
                        Text(verbatim: CommonText.string(destination.titleKey))
                    } icon: {
                        Image(systemName: destination.symbol)
                    }
                }
                DeviceStatusFooter(connected: model.deviceConnected)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 200, max: 260)
        } detail: {
            detail
                .safeAreaInset(edge: .top, spacing: 0) {
                    if model.showsMoveNotice {
                        MoveNoticeView { model.dismissMoveNotice() }
                    }
                }
        }
        .sheet(isPresented: $model.setupPresented) {
            SetupFeature.sheet(model.dependencies.setup) { model.finishSetup($0) }
        }
        .task { await model.watchDevice() }
    }

    @ViewBuilder private var detail: some View {
        switch model.current {
        case .scan:
            ScanRootView(dependencies: model.dependencies.scan)
        case .printer:
            PrinterRootView(dependencies: model.dependencies.printing, onSetUpPrinter: { model.presentSetup() })
                .id(model.refreshToken)
        case .jobs:
            JobsRootView(dependencies: model.dependencies.printing, onSetUpPrinter: { model.presentSetup() })
                .id(model.refreshToken)
        case .setup:
            SetupLandingView { model.presentSetup() }
        case .about:
            AboutView(model: model)
        }
    }
}

struct DeviceStatusFooter: View {
    let connected: Bool?

    private var key: String {
        switch connected {
        case .some(true): "device.connected"
        case .some(false): "device.notConnected"
        case .none: "device.checking"
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(connected == true ? Color.green : Color.secondary)
                .frame(width: 8, height: 8)
            Text(verbatim: CommonText.string(key))
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

struct SetupLandingView: View {
    let onOpen: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "wrench.and.screwdriver")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text(verbatim: CommonText.string("setup.title")).font(.title2.bold())
            Text(verbatim: CommonText.string("setup.detail"))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 420)
            Button { onOpen() } label: { Text(verbatim: CommonText.string("setup.open")) }
                .buttonStyle(.borderedProminent)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct MoveNoticeView: View {
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "arrow.down.app.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: CommonText.string("move.title")).font(.headline)
                Text(verbatim: CommonText.string("move.detail")).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button { onDismiss() } label: { Text(verbatim: CommonText.string("move.dismiss")) }
        }
        .padding(12)
        .background(Color.orange.opacity(0.15))
        .overlay(alignment: .bottom) { Divider() }
    }
}
