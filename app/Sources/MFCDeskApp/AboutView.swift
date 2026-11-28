import AppKit
import SwiftUI

struct AboutView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text(verbatim: "MFC Desk").font(.largeTitle.bold())
            Text(verbatim: CommonText.versionLine()).foregroundStyle(.secondary)
            Text(verbatim: CommonText.string("about.tagline")).multilineTextAlignment(.center)
            Divider().frame(maxWidth: 320).padding(.vertical, 6)
            Text(verbatim: CommonText.string("about.author", [AboutInfo.author]))
            Link(destination: AboutInfo.repositoryURL) {
                Text(verbatim: AboutInfo.repositoryURL.absoluteString)
            }
            Text(verbatim: CommonText.string("about.license"))
            Text(verbatim: CommonText.string("about.disclaimer"))
                .font(.caption)
                .foregroundStyle(.secondary)
            Button { model.licensesPresented = true } label: {
                Text(verbatim: CommonText.string("about.licenses"))
            }
            .padding(.top, 6)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: $model.licensesPresented) {
            LicensesView(documents: model.licenses()) { model.licensesPresented = false }
        }
    }
}
