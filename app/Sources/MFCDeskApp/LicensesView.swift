import SwiftUI

struct LicensesView: View {
    let documents: [LicenseDocument]
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: CommonText.string("licenses.title")).font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(documents) { document in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: document.name).font(.headline)
                            Text(verbatim: document.text ?? CommonText.string("licenses.missing"))
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button { onClose() } label: { Text(verbatim: CommonText.string("licenses.close")) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(minWidth: 620, minHeight: 460)
    }
}
