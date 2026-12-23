import Foundation
import UIKit
import NLLensCore

/// The one path from screenshot to rendered overlay.
///
/// Shared by everything that brings a picture in, through `TranslationRun`, so
/// that no two of them can drift — a difference between "what Back Tap does"
/// and "what the app does" would be invisible until it mattered.
public enum ScreenTranslator {

    public struct Result {
        public let original: UIImage
        public let rendered: UIImage
        public let outcome: TranslationOutcome
    }

    public struct MultiResult {
        public let firstOriginal: UIImage?
        public let firstRendered: UIImage?
        public let document: StitchedDocument
        public let outcome: TranslationOutcome
    }

    public enum Failure: Error, LocalizedError {
        case undecodableImage
        case undecodableImages(number: Int)
        case noTextFound
        case noRoom(after: Int)

        public var errorDescription: String? {
            switch self {
            case .undecodableImage:
                return "That picture could not be read."
            case .undecodableImages(let number):
                return "Picture \(number) could not be read. Leave it out and try again."
            case .noTextFound:
                return "No text was recognised on that screen."
            case .noRoom(let done):
                return "That is more than fits here. Share \(done == 1 ? "one picture" : "up to \(done) pictures") at a time, "
                    + "or share them all to the NL Lens app instead."
            }
        }
    }

    /// Opens a picture and reads it.
    ///
    /// The pool matters in the share sheet, where memory is short: what text
    /// recognition is done with is given back before the next picture.
    private static func read(
        _ picture: IncomingPicture, number: Int, of total: Int
    ) throws -> (image: UIImage, blocks: [TextBlock]) {
        guard number == 1 || Headroom.fitsAnotherPicture else { throw Failure.noRoom(after: number - 1) }
        return try autoreleasepool {
            // Said rather than skipped: nobody can see that a page is missing.
            guard let image = picture.open(), let pixels = image.cgImage else {
                throw total == 1 ? Failure.undecodableImage : Failure.undecodableImages(number: number)
            }
            return (image, try VisionOCR.recognize(cgImage: pixels))
        }
    }

    /// Recognizes, translates, renders and records a screenshot.
    static func translate(
        picture: IncomingPicture,
        environment: AppEnvironment = .shared
    ) async throws -> Result {
        let (image, blocks) = try read(picture, number: 1, of: 1)
        guard !blocks.isEmpty else { throw Failure.noTextFound }

        let pipeline = await environment.pipeline()
        let outcome = try await pipeline.translate(blocks: blocks)
        let rendered = OverlayRenderer.render(image: image, blocks: outcome.blocks)

        LastResultStore.store(
            original: image, rendered: rendered, outcome: outcome
        )
        return Result(original: image, rendered: rendered, outcome: outcome)
    }

    /// Recognizes and translates several captures taken while scrolling, and
    /// joins them into one continuous document.
    ///
    /// Each capture is translated on its own rather than as one giant request:
    /// the overlap between consecutive captures then arrives as cache hits, so
    /// the lines a reader deliberately re-captured to avoid missing cost
    /// nothing the second time.
    static func translateMany(
        pictures: [IncomingPicture],
        environment: AppEnvironment = .shared,
        onProgress: @Sendable (Int, Int) -> Void = { _, _ in }
    ) async throws -> MultiResult {
        guard !pictures.isEmpty else { throw Failure.noTextFound }

        let pipeline = await environment.pipeline()
        var screens: [[TranslatedBlock]] = []
        var firstRendered: UIImage?
        var firstOriginal: UIImage?
        var totalRedacted = 0
        var cacheHits = 0

        for (index, picture) in pictures.enumerated() {
            onProgress(index, pictures.count)

            let (image, blocks) = try read(picture, number: index + 1, of: pictures.count)
            guard !blocks.isEmpty else { continue }

            let outcome = try await pipeline.translate(blocks: blocks)
            screens.append(outcome.blocks)
            totalRedacted += outcome.redactedCount
            cacheHits += outcome.cacheHits

            if firstRendered == nil {
                firstRendered = Picture.resting(OverlayRenderer.render(image: image, blocks: outcome.blocks))
                firstOriginal = Picture.resting(image)
            }
        }
        onProgress(pictures.count, pictures.count)

        guard !screens.isEmpty else { throw Failure.noTextFound }
        let document = ScreenStitching.merge(screens)

        let outcome = TranslationOutcome(
            blocks: document.blocks,
            cacheHits: cacheHits,
            redactedCount: totalRedacted
        )
        if let firstRendered, let firstOriginal {
            LastResultStore.store(
                original: firstOriginal, rendered: firstRendered,
                outcome: outcome, screenCount: document.screenCount
            )
        }

        return MultiResult(
            firstOriginal: firstOriginal,
            firstRendered: firstRendered,
            document: document,
            outcome: outcome
        )
    }

    /// The same, with Apple's translator doing the translating.
    ///
    /// It is worse than the model — no repair of misread letters, no context,
    /// no sense of tone — but it is free and nothing leaves the phone. Handed
    /// in rather than called from here because Apple only gives one out to a
    /// view on screen.
    static func translateOnDevice(
        pictures: [IncomingPicture],
        translate: ([TextBlock]) async throws -> [TranslatedBlock],
        onProgress: (Int) -> Void = { _ in }
    ) async throws -> LastResultStore.Snapshot {
        var screens: [[TranslatedBlock]] = []
        var first: (original: UIImage, rendered: UIImage)?

        for (index, picture) in pictures.enumerated() {
            onProgress(index)
            let (image, lines) = try read(picture, number: index + 1, of: pictures.count)
            let grouped = BlockGrouping.group(lines)
            guard !grouped.isEmpty else { continue }

            // Prices and times pass through, as they do in the pipeline.
            let words = grouped.filter { TextNormalization.isTranslatable($0.text) }
            let english = Dictionary(
                try await translate(words).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
            )
            let blocks = grouped.map { block in
                english[block.id] ?? TranslatedBlock(
                    id: block.id, sourceText: block.text, translatedText: block.text,
                    box: block.box, lines: block.lines
                )
            }
            screens.append(blocks)
            if first == nil {
                first = (Picture.resting(image), OverlayRenderer.render(image: image, blocks: blocks))
            }
        }
        guard let first else { throw Failure.noTextFound }

        let document = ScreenStitching.merge(screens)
        LastResultStore.store(
            original: first.original, rendered: first.rendered,
            outcome: TranslationOutcome(blocks: document.blocks), screenCount: document.screenCount
        )
        return LastResultStore.Snapshot(
            renderedImage: first.rendered, originalImage: first.original, pairs: document.blocks,
            createdAt: Date(), screenCount: document.screenCount
        )
    }
}
