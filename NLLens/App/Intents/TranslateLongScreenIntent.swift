import AppIntents
import SwiftUI
import UIKit
import NLLensCore

/// Translate something longer than one screen.
///
/// A screenshot captures a screen, not a document, so anything longer has to
/// be taken in pieces — and the single-capture flow makes you scroll, fire the
/// shortcut, read, scroll, fire again, losing your place each time. This takes
/// all the captures at once and returns one continuous English document.
///
/// Consecutive captures overlap, because people deliberately scroll less than
/// a full screen so as not to miss a line. `ScreenStitching` finds that
/// overlap and drops the repeat, and the translation cache means the repeated
/// lines cost nothing to translate a second time.
///
/// Shortcuts recipe: **Get Latest Screenshots** (count: however many you took)
/// → **Reverse** so they run oldest first → this action.
struct TranslateLongScreenIntent: AppIntent {

    static var title: LocalizedStringResource = "Translate Long Screen"
    static var description = IntentDescription(
        "Joins several screenshots taken while scrolling into one continuous English document.",
        categoryName: "Translate"
    )
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Screenshots", supportedContentTypes: [.image])
    var screenshots: [IntentFile]

    func perform() async throws -> some IntentResult {
        await TranslationRun.start(IntentImageLoader.images(from: screenshots))
        return .result()
    }
}
