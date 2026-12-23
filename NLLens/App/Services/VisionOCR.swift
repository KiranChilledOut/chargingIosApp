import Foundation
import Vision
import CoreGraphics
import NLLensCore

/// Wraps Vision's text recognizer for Dutch screenshots.
///
/// Vision does not support Dutch. It does support the Latin script, and the
/// two are not the same limitation: the glyph recognizer reads Dutch letters
/// correctly, it is the *language correction* pass that mangles Dutch words
/// into English-looking ones. Turning that pass off yields accurate characters
/// with no lexical smoothing, and the language model downstream repairs
/// whatever noise remains using the context of the whole screen.
public enum VisionOCR {

    public enum Failure: Error, LocalizedError {
        case noImage
        case recognitionFailed(String)

        public var errorDescription: String? {
            switch self {
            case .noImage:
                return "Could not read that screenshot."
            case .recognitionFailed(let message):
                return "Text recognition failed: \(message)"
            }
        }
    }

    /// Minimum confidence to keep a recognized line.
    ///
    /// Zero on purpose. Filtering here contradicts the rest of the design:
    /// language correction is off because it mangles Dutch, which means the
    /// recognizer is reading Dutch with no lexicon behind it and reports
    /// systematically low confidence for text it got *right*. A 0.3 floor
    /// silently dropped correct Dutch before the model ever saw it.
    ///
    /// The model repairs noise; it cannot recover a line that never arrived.
    /// A junk line costs a few tokens and is obvious on screen. A missing
    /// sentence is silent, and the reader cannot tell it from one that was
    /// never there. So the bias runs hard toward keeping everything.
    public static let minimumConfidence: Float = 0

    /// What is on a picture: every line, where it is, and what its letters look
    /// like. The last is measured here because it decides which lines belong
    /// together, and that has to be known before anything is translated.
    public static func recognize(cgImage: CGImage) throws -> [TextBlock] {
        var blocks: [TextBlock] = []
        var boxes: [Int: LineLook.Box] = [:]

        for observation in try lines(in: cgImage) {
            guard let candidate = observation.topCandidates(1).first else { continue }
            if minimumConfidence > 0, candidate.confidence < minimumConfidence {
                continue
            }

            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }

            boxes[blocks.count] = box(of: observation, in: cgImage)
            blocks.append(TextBlock(
                id: blocks.count,
                text: text,
                box: normalizedTopLeftBox(from: observation.boundingBox),
                confidence: Double(candidate.confidence)
            ))
        }

        // Which way a line runs shows better in all of them together.
        let places = boxes.keys.sorted()
        var compared = places.map { boxes[$0]! }
        LineLook.Box.compare(&compared)
        var measured: [Int] = [], looks: [LineLook] = []
        for (place, box) in zip(places, compared) {
            let rows = box.rows(width: cgImage.width, height: cgImage.height)
            guard let strip = Pixels(rows: rows, of: cgImage) else { continue }
            measured.append(place)
            looks.append(LineLook.measure(strip, firstRow: rows.lowerBound, box: box, text: blocks[place].text))
        }
        LineLook.focus(&looks)
        for (place, look) in zip(measured, looks) {
            blocks[place].look = look
            blocks[place].box = look.box(width: Double(cgImage.width), height: Double(cgImage.height))
        }
        return blocks
    }

    /// Nil for text that runs up or down the page. English cannot take its
    /// place, so on the picture it stays as it is; reading mode has it.
    private static func box(of observation: VNRecognizedTextObservation, in picture: CGImage) -> LineLook.Box? {
        let width = Double(picture.width), height = Double(picture.height)
        // Four corners rather than a box: on a photo, a line is rarely level.
        func corner(_ point: CGPoint) -> (x: Double, y: Double) {
            (Double(point.x) * width, (1 - Double(point.y)) * height)
        }
        let topLeft = corner(observation.topLeft), topRight = corner(observation.topRight)
        let bottomLeft = corner(observation.bottomLeft), bottomRight = corner(observation.bottomRight)

        let left = (topLeft.x + bottomLeft.x) / 2, right = (topRight.x + bottomRight.x) / 2
        guard right - left >= 4 else { return nil }
        let slope = (topRight.y - topLeft.y + bottomRight.y - bottomLeft.y) / 2 / (right - left)
        guard abs(slope) < 0.35 else { return nil }
        return LineLook.Box(
            left: left, top: (topLeft.y + topRight.y) / 2,
            right: right, bottom: (bottomLeft.y + bottomRight.y) / 2, slope: slope
        )
    }

    /// Where personal details are in a picture, so they can be covered.
    public static func personalDetails(
        in cgImage: CGImage, policy: Redactor.Policy
    ) throws -> [(kind: RedactionSpan.Kind, box: BoundingBox)] {
        try lines(in: cgImage).flatMap { line -> [(kind: RedactionSpan.Kind, box: BoundingBox)] in
            guard let candidate = line.topCandidates(1).first else { return [] }
            return Redactor.lookalikes(in: candidate.string, policy: policy).map { found in
                // Vision can say where part of a line is. When it cannot, the
                // whole line is covered: too much rather than too little.
                let part = (try? candidate.boundingBox(for: found.range))?.boundingBox
                return (found.kind, normalizedTopLeftBox(from: part ?? line.boundingBox))
            }
        }
    }

    private static func lines(in cgImage: CGImage) throws -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate

        // The two settings that make an unsupported source language work.
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]

        // Vision defaults to 1/32 of the image height, which discards the
        // fine print — terms, disclaimers, the line about what renews — that
        // is exactly what someone who cannot read Dutch most needs.
        request.minimumTextHeight = 0.005

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            throw Failure.recognitionFailed(error.localizedDescription)
        }

        return request.results ?? []
    }

    /// Converts Vision's bottom-left-origin normalized rect to the top-left
    /// convention the rest of the app uses. The arithmetic lives in
    /// `BoundingBox.fromVisionNormalized`, where it is unit-tested.
    static func normalizedTopLeftBox(from rect: CGRect) -> BoundingBox {
        BoundingBox.fromVisionNormalized(
            x: Double(rect.origin.x),
            y: Double(rect.origin.y),
            width: Double(rect.width),
            height: Double(rect.height)
        )
    }
}
