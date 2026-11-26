import SwiftUI

@main
struct BochoyGrinderApp: App {

    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootTabView(model: model)
                .modelContainer(model.container)
        }
    }
}
