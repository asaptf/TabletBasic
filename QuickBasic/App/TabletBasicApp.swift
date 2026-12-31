import SwiftUI

@main
struct TabletBasicApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
        }
        .commands {
            // The app has its own DOS menus, and its editor its own undo history.
            CommandGroup(replacing: .undoRedo) {}
        }
    }
}
