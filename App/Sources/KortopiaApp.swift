import SwiftUI

@main
struct KortopiaApp: App {
    @State private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView(app: app)
                .environment(app.images)
        }
    }
}
