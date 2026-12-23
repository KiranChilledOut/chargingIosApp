import SwiftUI
import Translation
import NLLensCore

/// Translates with Apple's own translator, for when nothing may leave the
/// phone.
///
/// A view, because Apple hands its translator to a view on screen and to
/// nothing else. That has an upside: the first time, iOS itself offers to
/// download Dutch.
struct OnDeviceRunView: View {

    let images: [UIImage]
    @ObservedObject var presenter: OverlayPresenter
    var onClose: () -> Void

    @State private var configuration: TranslationSession.Configuration?
    @State private var completed = 0

    var body: some View {
        TranslationProgressView(
            progress: .init(completed: completed, total: images.count),
            note: "On this iPhone. Nothing is sent.",
            onClose: onClose
        )
        .translationTask(configuration) { session in
            await run(session)
        }
        .onAppear {
            configuration = TranslationSession.Configuration(
                source: Locale.Language(identifier: "nl"), target: Locale.Language(identifier: "en")
            )
        }
    }

    private func run(_ session: TranslationSession) async {
        do {
            let snapshot = try await ScreenTranslator.translateOnDevice(images: images) { blocks in
                try await Self.translate(blocks, with: session)
            } onProgress: { done in
                completed = done
            }
            presenter.finishOnDevice(.success(snapshot), message: Self.message)
        } catch {
            presenter.finishOnDevice(.failure(error), message: Self.message)
        }
    }

    private static func translate(
        _ blocks: [TextBlock], with session: TranslationSession
    ) async throws -> [TranslatedBlock] {
        guard !blocks.isEmpty else { return [] }
        let byID = Dictionary(blocks.map { (String($0.id), $0) }, uniquingKeysWith: { first, _ in first })
        let requests = blocks.map {
            TranslationSession.Request(sourceText: $0.text, clientIdentifier: String($0.id))
        }
        return try await session.translations(from: requests).compactMap { response in
            guard let block = response.clientIdentifier.flatMap({ byID[$0] }) else { return nil }
            return TranslatedBlock(
                id: block.id, sourceText: block.text, translatedText: response.targetText, box: block.box
            )
        }
    }

    private static func message(for error: Error) -> String {
        if let error = error as? ScreenTranslator.Failure, let text = error.errorDescription { return text }
        // By far the most common reason, and the only one with a remedy.
        return "Your iPhone needs Dutch and English to translate without the internet. "
            + "Download both in Settings › Apps › Translate › Downloaded Languages, then try again."
    }
}
