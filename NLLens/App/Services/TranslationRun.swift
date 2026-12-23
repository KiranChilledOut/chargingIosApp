import NLLensCore
import UIKit

/// From pictures to a translated screen, whatever brought them in: Back Tap,
/// the share sheet, Photos or the camera.
///
/// One path, because each of these once had its own, and what worked from one
/// quietly did not from another.
@MainActor
enum TranslationRun {

    /// Shows what it is doing from the first moment. The app has just been
    /// brought forward by a double tap on its back; a blank screen reads as a
    /// tap that did not register, and gets tapped again.
    static func start(_ images: [UIImage]) async {
        await start(images.map(IncomingPicture.image))
    }

    static func start(_ pictures: [IncomingPicture], presenter: OverlayPresenter = .shared) async {
        let environment = AppEnvironment.shared
        guard environment.hasBeenIntroduced else {
            if BuildSettings.isExtension {
                presenter.fail(environment.obstacle ?? RelayError.openAppFirst.userMessage)
            } else {
                // The welcome screen is up. It comes back for these.
                presenter.waiting = pictures
            }
            return
        }

        let run = presenter.begin(total: pictures.count)
        guard !pictures.isEmpty else {
            presenter.fail("That picture could not be read.", run: run)
            return
        }
        guard environment.usesCloudAI else {
            presenter.translateOnDevice(pictures, run: run)
            return
        }
        if let obstacle = environment.obstacle {
            presenter.fail(obstacle, run: run)
            return
        }

        do {
            let snapshot = try await translate(pictures) { done in
                Task { @MainActor in presenter.report(completed: done, run: run) }
            }
            presenter.present(snapshot, run: run)
        } catch {
            presenter.fail(message(for: error), run: run)
        }
    }

    /// Off the main actor: reading text and drawing take a second between
    /// them, and the screen has to stay alive.
    private nonisolated static func translate(
        _ pictures: [IncomingPicture], onProgress: @escaping @Sendable (Int) -> Void
    ) async throws -> LastResultStore.Snapshot {
        if pictures.count == 1 {
            let result = try await ScreenTranslator.translate(picture: pictures[0])
            return LastResultStore.Snapshot(
                renderedImage: result.rendered,
                originalImage: Picture.resting(result.original),
                pairs: result.outcome.blocks,
                createdAt: Date(),
                redactedCount: result.outcome.redactedCount
            )
        }
        let result = try await ScreenTranslator.translateMany(pictures: pictures) { done, _ in onProgress(done) }
        return LastResultStore.Snapshot(
            renderedImage: result.firstRendered,
            originalImage: result.firstOriginal,
            pairs: result.document.blocks,
            createdAt: Date(),
            screenCount: result.document.screenCount,
            redactedCount: result.outcome.redactedCount
        )
    }

    static func message(for error: Error) -> String {
        (error as? ScreenTranslator.Failure)?.errorDescription ?? FailureText.describe(error)
    }
}
