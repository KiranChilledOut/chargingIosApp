import AppIntents
import SwiftUI
import UIKit
import NLLensCore

/// Kept so that shortcuts built against this action keep working.
///
/// It behaves identically to `TranslateScreenshotIntent`, which is now the
/// default and does the same thing. Renaming or removing an action breaks any
/// shortcut already bound to it, and a shortcut that silently stops working is
/// worse than one extra entry in the Shortcuts picker.
struct TranslateFullScreenIntent: AppIntent {

    static var title: LocalizedStringResource = "Translate Screen (Full Size)"
    static var description = IntentDescription(
        "Reads Dutch text from a screenshot and shows the translated screen at full size.",
        categoryName: "Translate"
    )
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Screenshot", supportedContentTypes: [.image])
    var screenshot: IntentFile

    func perform() async throws -> some IntentResult {
        await TranslationRun.start(IntentImageLoader.images(from: [screenshot]))
        return .result()
    }
}
