import SwiftUI

struct RootView: View {
    @StateObject private var viewModel = IDEViewModel(session: Self.session, progress: Self.progress)
    @Environment(\.scenePhase) private var scenePhase

    private static let isUITesting = ProcessInfo.processInfo.arguments.contains("UI_TESTING")

    /// UI tests always start with an empty editor and an untouched course.
    private static var session: SessionStore? { isUITesting ? nil : SessionStore() }

    private static var progress: LessonProgressStore {
        let suite = "tabletbasic.uitests"
        guard isUITesting, let defaults = UserDefaults(suiteName: suite) else { return LessonProgressStore() }
        defaults.removePersistentDomain(forName: suite)
        return LessonProgressStore(defaults: defaults)
    }

    var body: some View {
        RetroIDEView(viewModel: viewModel)
            .onOpenURL { url in
                viewModel.openExternalURL(url)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { viewModel.saveSession() }
            }
    }
}
