import SwiftUI

@main
struct MFCDeskApp: App {
    @State private var model = AppModel(dependencies: Composition.makeDependencies())

    var body: some Scene {
        WindowGroup(id: "main") {
            RootView(model: model)
                .frame(minWidth: 760, minHeight: 480)
        }
        .defaultSize(width: 980, height: 640)
    }
}
