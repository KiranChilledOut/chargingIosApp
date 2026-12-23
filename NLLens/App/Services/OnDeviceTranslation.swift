import SwiftUI
import Translation
import NLLensCore

/// Translates with Apple's own translator, for when nothing may leave the
/// phone.
///
/// A view, because that is how Apple hands out its translator, and because
/// iOS itself then offers to download Dutch the first time. Since iOS 26 there
/// is a way without one for languages that are already there. It goes first:
/// in the share sheet, where iOS cannot put up an offer, it may be the only
/// one that works.
struct OnDeviceRunView: View {

    let pictures: [IncomingPicture]
    @ObservedObject var presenter: OverlayPresenter
    var onClose: () -> Void

    @State private var configuration: TranslationSession.Configuration?
    @State private var completed = 0

    var body: some View {
        TranslationProgressView(
            progress: .init(completed: completed, total: pictures.count),
            note: "On this iPhone. Nothing is sent.",
            onClose: onClose
        )
        .translationTask(configuration) { session in
            await run(session)
        }
        .task {
            let dutch = Locale.Language(identifier: "nl")
            let english = Locale.Language(identifier: "en")
            if #available(iOS 26.0, *),
               await LanguageAvailability().status(from: dutch, to: english) == .installed {
                await run(TranslationSession(installedSource: dutch, target: english))
            } else {
                configuration = TranslationSession.Configuration(source: dutch, target: english)
            }
        }
    }

    private func run(_ session: TranslationSession) async {
        do {
            let snapshot = try await ScreenTranslator.translateOnDevice(pictures: pictures) { blocks in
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
                id: block.id, sourceText: block.text, translatedText: response.targetText,
                box: block.box, lines: block.lines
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
