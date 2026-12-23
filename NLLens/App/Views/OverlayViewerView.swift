import SwiftUI
import UIKit
import NLLensCore

/// The translated screen, either drawn over the original layout or reflowed
/// as text.
///
/// Two modes because the right answer depends on what was on screen. A screen
/// of controls needs the overlay: knowing which label belongs to which button
/// is the whole point, and text alone throws that away. A screen of prose
/// needs reading mode: an image of text does not reflow, does not honour
/// Dynamic Type, cannot be selected, and stops at the bottom of the capture.
///
/// Stitched multi-capture documents open in reading mode, because their boxes
/// come from different captures and no longer share a coordinate space.
struct OverlayViewerView: View {

    enum Mode: Hashable, Identifiable {
        case image, reading, explain, chat

        public var id: Self { self }

        var symbol: String {
            switch self {
            case .image: return "photo"
            case .reading: return "text.alignleft"
            case .explain: return "lightbulb"
            case .chat: return "bubble.left.and.text.bubble.right"
            }
        }

        var label: String {
            switch self {
            case .image: return "Show the screen"
            case .reading: return "Read as text"
            case .explain: return "Explain this screen"
            case .chat: return "Ask about this screen"
            }
        }
    }

    let snapshot: LastResultStore.Snapshot
    var onDismiss: () -> Void

    @State private var mode: Mode
    /// Local copy so a correction shows immediately, without a round trip.
    @State private var blocks: [TranslatedBlock]
    @State private var editing: TranslatedBlock?
    @State private var showingOriginal = false
    @State private var showingChrome = true
    @State private var didCopy = false
    @State private var explanation: ScreenExplanation?
    @State private var isExplaining = false
    @State private var explainError: String?
    @State private var chromeHideTask: Task<Void, Never>?
    @StateObject private var chat: ChatSession
    @State private var risk: RiskAssessment?
    @State private var riskExpanded = false
    /// Its place in History. A screen opened from there has one already; a new
    /// one gets it on arrival.
    @State private var archiveID: UUID?
    /// Made once: explaining and the scam check send the same picture.
    @State private var prepared: Task<String?, Never>?

    @State private var scale: CGFloat = 1
    @State private var committedScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var committedOffset: CGSize = .zero

    private let settings = AppEnvironment.shared.settings

    /// - Parameter entry: this screen in History, when it is there already. It
    ///   goes on where it was left: no second copy, and the same conversation.
    init(
        snapshot: LastResultStore.Snapshot,
        entry: ArchiveEntry? = nil,
        onDismiss: @escaping () -> Void
    ) {
        self.snapshot = snapshot
        self.onDismiss = onDismiss
        _mode = State(initialValue: snapshot.isMultiScreen || snapshot.renderedImage == nil ? .reading : .image)
        _blocks = State(initialValue: snapshot.pairs)
        _archiveID = State(initialValue: entry?.id)
        _chat = StateObject(wrappedValue: ChatSession(snapshot: snapshot, conversation: entry?.conversation))
    }

    private var image: UIImage? {
        showingOriginal ? snapshot.originalImage : snapshot.renderedImage
    }

    /// What VoiceOver reads for the picture.
    private var spokenText: String {
        blocks.map { showingOriginal ? $0.sourceText : $0.translatedText }.joined(separator: "\n")
    }

    private var isZoomed: Bool { scale > 1.01 }
    private var canShowImage: Bool { snapshot.renderedImage != nil }

    var body: some View {
        ZStack {
            (mode == .image ? Color.black : Color(.systemBackground))
                .ignoresSafeArea()

            switch mode {
            case .image:
                imageLayer
                if showingChrome { chrome.transition(.opacity) }
                if isWarning {
                    // The controls come and go; it keeps the place under them.
                    VStack(spacing: 0) {
                        chromeBar.hidden().accessibilityHidden(true)
                        warning
                        Spacer(minLength: 0)
                    }
                }
            case .reading:
                VStack(spacing: 0) {
                    chromeBar
                    warning
                    ReadingModeView(
                        blocks: blocks,
                        showSource: settings.showSourceText
                    ) { block in
                        editing = block
                    }
                }
            case .explain:
                VStack(spacing: 0) {
                    chromeBar
                    warning
                    ExplanationView(
                        explanation: explanation ?? ScreenExplanation(summary: ""),
                        isLoading: isExplaining,
                        errorMessage: explainError,
                        onRetry: { Task { await explainScreen(force: true) } }
                    )
                }
            case .chat:
                VStack(spacing: 0) {
                    chromeBar
                    warning
                    ChatView(session: chat)
                }
            }
        }
        .statusBarHidden(mode == .image)
        .task(id: mode) {
            // Requested lazily: it costs a vision call, so it should only
            // happen when the tab is actually opened.
            if mode == .explain { await explainScreen() }
        }
        .task {
            // Not lazy, unlike explain: a scam check you have to go looking
            // for is one you will not run on the screen that needed it.
            await assessRisk()
        }
        .animation(.easeInOut(duration: 0.15), value: showingOriginal)
        .animation(.easeInOut(duration: 0.2), value: mode)
        .sheet(item: $editing) { block in
            CorrectionSheet(
                sourceText: block.sourceText,
                translatedText: block.translatedText
            ) { corrected in
                await applyCorrection(block, to: corrected)
            }
        }
        .onAppear {
            // The result has already arrived by the time this is on screen, so
            // the confirmation is for a translation that is done, not starting.
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            scheduleChromeHide()

            // Filed on arrival rather than on the way out, so a screen
            // survives the app being killed while you are still reading it.
            if archiveID == nil {
                archiveID = ArchiveStore.save(snapshot: snapshot)?.id
            }
        }
        .onDisappear { chromeHideTask?.cancel() }
        .onChange(of: chat.isAnswering) { _, answering in
            // Kept as it comes in, for the same reason. In the share sheet
            // there is no later: iOS ends the extension when it is closed.
            guard !answering, let archiveID, !chat.isEmpty else { return }
            ArchiveStore.update(id: archiveID, conversation: chat.conversation)
        }
        .onChange(of: mode) { _, _ in
            // Reading and explain keep their bar; only the image gets out of
            // the way. Coming back to it, show the controls then fade them.
            revealChrome()
        }
    }

    // MARK: - Image mode

    /// The capture drawn at exactly the size of the display.
    ///
    /// The geometry here is load-bearing, and the obvious spelling is wrong.
    /// `scaledToFit` sizes the image to the *proposed* size, and inside a
    /// presented cover that proposal is already inset by the safe area — so
    /// the screenshot lands in roughly 759 of the 852 points an iPhone 14 Pro
    /// actually has, with black bands top and bottom. Applying
    /// `.ignoresSafeArea()` afterwards extends where the view may draw but
    /// never re-proposes a larger size, so it does not help.
    ///
    /// Reading the real bounds from a `GeometryReader` that ignores the safe
    /// area, and framing the image to them explicitly, is what makes it fill
    /// the display. `scaledToFill` rather than fit so there can be no
    /// letterboxing even if a capture's aspect ratio differs slightly — from
    /// another device, say — at the cost of a few cropped pixels nobody sees.
    @ViewBuilder
    private var imageLayer: some View {
        GeometryReader { geometry in
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .scaleEffect(scale)
                    .offset(offset)
                    .clipped()
                    .contentShape(Rectangle())
                    .gesture(dragGesture)
                    .simultaneousGesture(magnifyGesture)
                    .onTapGesture(count: 2) { toggleZoom() }
                    .onTapGesture { revealChrome(toggling: true) }
                    .onLongPressGesture(minimumDuration: 0.25, maximumDistance: 30) {
                        // Completion is unused; peeking is driven by `pressing`.
                    } onPressingChanged: { pressing in
                        // History keeps the English picture, not the Dutch.
                        showingOriginal = pressing && snapshot.originalImage != nil
                    }
                    .accessibilityLabel(spokenText)
            } else {
                ContentUnavailableView(
                    "No image",
                    systemImage: "photo",
                    description: Text("Switch to text to read this translation.")
                )
                .frame(width: geometry.size.width, height: geometry.size.height)
            }
        }
        .ignoresSafeArea()
    }

    // MARK: - Chrome

    private var isWarning: Bool { risk?.isWorthSurfacing == true }

    @ViewBuilder
    private var warning: some View {
        if let risk, isWarning {
            RiskBanner(assessment: risk, expanded: $riskExpanded)
        }
    }

    private var chrome: some View {
        VStack {
            chromeBar
            Spacer()
            if let hintText {
                Text(hintText)
                    .font(Theme.Typeface.caption)
                    .padding(.horizontal, Theme.Space.m)
                    .padding(.vertical, Theme.Space.s)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, Theme.Space.xl)
            }
        }
        // Dark glass with white on it, whatever the screen underneath looks
        // like. In the accent colour the controls vanished on a green header.
        .foregroundStyle(.white)
        .tint(.white)
        .environment(\.colorScheme, .dark)
    }

    /// The one line of status the viewer shows, and only while the chrome is
    /// visible — so it fades with everything else instead of interrupting.
    ///
    /// The masking count used to ride along in the Shortcuts banner. That
    /// banner is gone, and this is now the only place the redaction behaviour
    /// is visible, which is worth a couple of seconds of screen space on the
    /// screens where it actually happened.
    private var hintText: String? {
        if showingOriginal { return "Original" }
        if snapshot.redactedCount > 0 {
            let noun = snapshot.redactedCount == 1 ? "detail" : "details"
            return "\(snapshot.redactedCount) personal \(noun) masked before sending"
        }
        return snapshot.originalImage == nil ? nil : "Hold anywhere to see the Dutch"
    }

    private var chromeBar: some View {
        HStack(spacing: 12) {
            circleButton("xmark", label: "Close", action: onDismiss)

            Spacer()

            if didCopy {
                Text("Copied")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .transition(.opacity)
            }

            if mode == .reading {
                circleButton("doc.on.doc", label: "Copy all", action: copyAll)
            } else if mode == .image, snapshot.originalImage != nil {
                circleButton(
                    showingOriginal ? "eye.fill" : "eye",
                    label: showingOriginal ? "Show translation" : "Show original"
                ) {
                    showingOriginal.toggle()
                }
            }

            modePicker
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    /// Three explicit modes rather than a cycling toggle: with more than two
    /// destinations a toggle stops being guessable.
    private var modePicker: some View {
        HStack(spacing: 2) {
            ForEach(availableModes, id: \.self) { candidate in
                Button {
                    mode = candidate
                } label: {
                    Image(systemName: candidate.symbol)
                        .font(.subheadline)
                        .frame(width: 32, height: 30)
                        .background {
                            if mode == candidate {
                                Capsule().fill(.tint.opacity(0.25))
                            }
                        }
                }
                .accessibilityLabel(candidate.label)
                .accessibilityAddTraits(mode == candidate ? .isSelected : [])
            }
        }
        .padding(3)
        .background(.ultraThinMaterial, in: Capsule())
    }

    private var availableModes: [Mode] {
        var modes: [Mode] = []
        if canShowImage { modes.append(.image) }
        modes.append(.reading)
        // Explaining needs the untranslated screen to send to a vision model.
        if snapshot.originalImage != nil { modes.append(.explain) }
        // Chat needs only the text, so it is always available.
        modes.append(.chat)
        return modes
    }

    private func circleButton(
        _ symbol: String,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.headline)
                .frame(width: 20, height: 20)
                .floatingControl()
        }
        .accessibilityLabel(label)
    }

    // MARK: - Chrome visibility

    /// Shows the controls, then fades them again.
    ///
    /// The point of the image mode is that it looks like the screen you were
    /// just on. Buttons parked permanently on top of it break that, so they
    /// appear, prove they exist, and get out of the way — a tap brings them
    /// back.
    private func revealChrome(toggling: Bool = false) {
        chromeHideTask?.cancel()

        if toggling, showingChrome, !keepsChrome {
            withAnimation { showingChrome = false }
            return
        }
        withAnimation { showingChrome = true }
        scheduleChromeHide()
    }

    /// Someone who does not see the controls go would not know to tap for them.
    private var keepsChrome: Bool {
        UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
    }

    private func scheduleChromeHide() {
        chromeHideTask?.cancel()
        guard mode == .image, !keepsChrome else { return }

        chromeHideTask = Task { @MainActor in
            // Long enough to be noticed. The mode picker lives in this bar, so
            // fading it too quickly is how someone never discovers that the
            // screen can be read as text, explained, or asked about at all.
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation { showingChrome = false }
        }
    }

    // MARK: - Actions

    private func copyAll() {
        UIPasteboard.general.string = TypographyHints.plainText(
            for: blocks, includingSource: settings.showSourceText
        )
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation { didCopy = true }

        Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            withAnimation { didCopy = false }
        }
    }

    /// Asks a vision model what the screen is for. Cached for the life of the
    /// viewer so switching tabs does not re-spend the call.
    private func explainScreen(force: Bool = false) async {
        guard force || (explanation == nil && !isExplaining) else { return }
        let environment = AppEnvironment.shared
        if let obstacle = environment.obstacle {
            explainError = obstacle
            return
        }

        isExplaining = true
        explainError = nil
        defer { isExplaining = false }

        guard let picture = await pictureForAI() else {
            explainError = "This picture could not be prepared, so it was not sent."
            return
        }
        do {
            let pipeline = await environment.pipeline()
            let result = try await pipeline.explain(
                imageBase64: picture,
                mimeType: "image/jpeg",
                visionModel: environment.visionChain
            ).value
            explanation = result
            // Later chat turns inherit this reading instead of re-sending the
            // image, which is what keeps a conversation cheap.
            chat.adopt(explanation: result)
        } catch {
            explainError = FailureText.describe(error)
        }
    }

    /// The capture with personal details covered, ready to send. Nil when it
    /// could not be checked: then it is not sent at all.
    private func pictureForAI() async -> String? {
        if prepared == nil, let original = snapshot.originalImage {
            let policy = settings.redactionPolicy
            prepared = Task.detached(priority: .userInitiated) { try? Picture.forAI(original, policy: policy) }
        }
        return await prepared?.value
    }

    /// Checks the screen for phishing signals, once per viewing.
    private func assessRisk() async {
        let environment = AppEnvironment.shared
        guard settings.riskCheckEnabled, risk == nil, environment.obstacle == nil else { return }
        guard let picture = await pictureForAI() else { return }

        do {
            let pipeline = await environment.pipeline()
            let assessment = try await pipeline.assessRisk(
                imageBase64: picture,
                visionModel: environment.visionChain
            ).value
            withAnimation(Theme.Motion.settle) { risk = assessment }

            if assessment.isWorthSurfacing {
                UINotificationFeedbackGenerator().notificationOccurred(
                    assessment.level == .danger ? .error : .warning
                )
            }
        } catch {
            // A failed check must never read as "this screen is fine", so it
            // stays silent rather than showing anything.
            risk = nil
        }
    }

    private func applyCorrection(_ block: TranslatedBlock, to corrected: String) async {
        await Corrections.pin(source: block.sourceText, to: corrected)
        guard let index = blocks.firstIndex(where: { $0.id == block.id }) else { return }
        blocks[index].translatedText = corrected
        blocks[index].fromCache = true
    }

    // MARK: - Gestures

    private var magnifyGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                scale = min(max(committedScale * value.magnification, 1), 6)
            }
            .onEnded { _ in
                committedScale = scale
                if scale <= 1.01 { resetPan() }
            }
    }

    private var dragGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                if isZoomed {
                    offset = CGSize(
                        width: committedOffset.width + value.translation.width,
                        height: committedOffset.height + value.translation.height
                    )
                } else {
                    offset = CGSize(width: 0, height: max(0, value.translation.height))
                }
            }
            .onEnded { value in
                if isZoomed {
                    committedOffset = offset
                } else if value.translation.height > 120 {
                    onDismiss()
                } else {
                    withAnimation(.spring(response: 0.3)) { resetPan() }
                }
            }
    }

    private func toggleZoom() {
        withAnimation(.easeInOut(duration: 0.2)) {
            if isZoomed {
                scale = 1
                committedScale = 1
                resetPan()
            } else {
                scale = 2.5
                committedScale = 2.5
            }
        }
    }

    private func resetPan() {
        offset = .zero
        committedOffset = .zero
    }
}
