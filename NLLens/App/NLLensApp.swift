import SwiftUI

@main
struct NLLensApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

struct RootView: View {
    @State private var selection = Tab.screen
    @StateObject private var presenter = OverlayPresenter.shared

    enum Tab: Hashable {
        case screen, history, write, glossary, settings
    }

    var body: some View {
        TabView(selection: $selection) {
            ReviewView()
                .tabItem { Label("Screen", systemImage: "text.viewfinder") }
                .tag(Tab.screen)

            HistoryView()
                .tabItem { Label("History", systemImage: "clock.arrow.circlepath") }
                .tag(Tab.history)

            ComposeView()
                .tabItem { Label("Write", systemImage: "pencil.and.outline") }
                .tag(Tab.write)

            GlossaryView()
                .tabItem { Label("Glossary", systemImage: "character.book.closed") }
                .tag(Tab.glossary)

            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(Tab.settings)
        }
        // Presented when the full-size intent hands over a freshly translated
        // screen. Sits on the TabView so it covers whichever tab is showing.
        .fullScreenCover(isPresented: isPresentingOverlay) {
            if let snapshot = presenter.pending {
                OverlayViewerView(snapshot: snapshot) {
                    presenter.dismiss()
                }
            } else if let progress = presenter.progress {
                // Same cover, so progress swaps straight into the result
                // rather than one sheet dismissing and another appearing.
                TranslationProgressView(progress: progress)
            } else if let failure = presenter.failure {
                TranslationFailureView(message: failure) {
                    presenter.dismiss()
                }
            }
        }
        // Screenshots shared into the app from the system share sheet. This is
        // the path that needs no setup at all.
        .onOpenURL { url in
            IncomingImageCoordinator.shared.handle(url: url)
        }
        // Nebius retires models every month or two, without rerouting them.
        // Once a day the account's list is read and a vanished model swapped
        // for its successor, before a translation meets the error.
        .task {
            await ModelCatalog.shared.checkDaily()
        }
    }

    private var isPresentingOverlay: Binding<Bool> {
        Binding(
            get: { presenter.isActive },
            set: { presenting in
                if !presenting { presenter.dismiss() }
            }
        )
    }
}
