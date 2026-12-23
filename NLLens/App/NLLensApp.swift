import SwiftUI

@main
struct NLLensApp: App {

    init() {
        #if DEBUG
        Demo.prepareIfAsked()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}

struct RootView: View {
    @State private var selection = Tab.screen
    @State private var asking = AppEnvironment.shared.needsChoice
    @ObservedObject private var presenter = OverlayPresenter.shared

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
        // Sits on the TabView so it covers whichever tab is showing.
        .fullScreenCover(isPresented: isPresentingOverlay) {
            OverlayStage(presenter: presenter) { presenter.dismiss() }
        }
        // Screenshots opened in the app from the system share sheet.
        .onOpenURL { url in
            IncomingImageCoordinator.shared.handle(url: url)
        }
        .background {
            // On a view of its own: two covers on one view cancel each other.
            Color.clear.fullScreenCover(isPresented: $asking) {
                WelcomeView {
                    asking = false
                    guard let pictures = presenter.waiting else { return }
                    presenter.waiting = nil
                    Task { await TranslationRun.start(pictures) }
                }
            }
        }
        .task {
            AppEnvironment.shared.introducePhone()
            // Nebius retires models every month or two, without rerouting
            // them. With a key of your own, the account's list is read once a
            // day and a vanished model swapped for its successor. Without one
            // the server does this for everybody.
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
