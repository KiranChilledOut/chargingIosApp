import SwiftUI

/// First launch: what this is, and then the one question that matters.
///
/// The question comes before anything is sent and names who receives what,
/// because Apple requires it (guideline 5.1.2(i)) and because these are
/// people's bank letters. Saying no is a real choice, not a dead end.
struct WelcomeView: View {

    /// Settings asks the question again without the introduction.
    var startsAtChoice = false
    var onDone: () -> Void

    @State private var choosing = false

    var body: some View {
        NavigationStack {
            if startsAtChoice {
                choice.toolbar(.hidden, for: .navigationBar)
            } else {
                introduction
                    .navigationDestination(isPresented: $choosing) { choice }
                    .toolbar(.hidden, for: .navigationBar)
            }
        }
        .interactiveDismissDisabled()
    }

    // MARK: - What it is

    private var introduction: some View {
        page(startsLow: true) {
            Image("Logo")
                .resizable()
                .frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
                .accessibilityHidden(true)

            Text("Dutch screens and letters, in English")
                .font(.largeTitle.weight(.bold))
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                Point(
                    symbol: "text.viewfinder", title: "See it in English",
                    text: "The translation is drawn where the Dutch was, so you still know which button is which."
                )
                Point(
                    symbol: "lightbulb", title: "Know what it wants",
                    text: "What to do, by when, what it costs, and the box that was ticked for you."
                )
                Point(
                    symbol: "bubble.left.and.text.bubble.right", title: "Ask about it",
                    text: "Questions about the screen in front of you, checked against the web when it matters."
                )
            }
            .padding(.top, Theme.Space.s)
        } actions: {
            Button { choosing = true } label: { Text("Continue").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent)
        }
    }

    // MARK: - The question

    private var choice: some View {
        page(startsLow: startsAtChoice) {
            Text("May NL Lens use cloud AI?")
                .font(.title.weight(.bold))
                .fixedSize(horizontal: false, vertical: true)

            Text("It translates best, and explaining, questions and the scam check need it. What is on the screen is sent to another company.")
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: Theme.Space.l) {
                Point(
                    symbol: "arrow.up.circle", title: "What is sent",
                    text: "The text of a screen you translate and what you ask about it. For Explain and the scam check, the picture too."
                )
                Point(
                    symbol: "building.2", title: "Who receives it",
                    text: "Nebius, a third-party AI company that runs the models. It does not train on it. A web lookup sends a few search words to Tavily."
                )
                Point(
                    symbol: "eye.slash", title: "What is hidden first",
                    text: "Bank account, BSN and card numbers, email addresses and phone numbers, as far as the app can recognise them. Names and amounts are not hidden."
                )
            }
            .cardSurface()

            if let policy = BuildSettings.privacyPolicy {
                Link("Read the privacy policy", destination: policy)
                    .font(.callout)
            }
        } actions: {
            Button { finish(true) } label: { Text("Allow cloud AI").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent)
            Button { finish(false) } label: { Text("No, only on this iPhone").frame(maxWidth: .infinity) }
                .buttonStyle(.bordered)
            Text("Only on this iPhone means simpler translations, and nothing is sent. You can change it in Settings.")
                .font(Theme.Typeface.detail)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private func finish(_ cloudAI: Bool) {
        AppEnvironment.shared.choose(cloudAI: cloudAI)
        onDone()
    }

    // MARK: - Layout

    /// The answer stays on screen while the text scrolls, whatever the text
    /// size: a choice nobody can find is not a choice.
    private func page(
        startsLow: Bool = false,
        @ViewBuilder content: () -> some View, @ViewBuilder actions: () -> some View
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.Space.xl)
                .padding(.top, startsLow ? Theme.Space.xxl : Theme.Space.s)
                .padding(.bottom, Theme.Space.l)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: Theme.Space.m) { actions() }
                .controlSize(.large)
                .buttonBorderShape(.roundedRectangle(radius: Theme.Radius.medium))
                .padding(.horizontal, Theme.Space.xl)
                .padding(.vertical, Theme.Space.l)
                .frame(maxWidth: .infinity)
                .background(.bar)
        }
    }

    private struct Point: View {
        let symbol: String
        let title: String
        let text: String

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.l) {
                Image(systemName: symbol)
                    .foregroundStyle(Theme.Palette.accent)
                    .frame(width: 26)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Theme.Space.hair) {
                    Text(title).font(.headline)
                    Text(text)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

