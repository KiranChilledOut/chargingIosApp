import Vision
import XCTest

/// The app from the outside, in a simulator, with written-down answers in
/// place of the AI (`-demo`). Each step leaves a picture; the App Store ones
/// are made from these.
final class FlowTests: XCTestCase {

    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    // MARK: - First launch

    @MainActor
    func testItAsksBeforeAnythingIsSent() {
        let app = launch("-ask")
        wait(for: app.staticTexts["Dutch screens and letters, in English"], 30)
        picture("01-welcome")

        app.buttons["Continue"].tap()
        wait(for: app.staticTexts["May NL Lens use cloud AI?"])
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Nebius'")).firstMatch.exists,
                      "who receives it is named before the question is answered")
        picture("02-choice")

        app.buttons["Allow cloud AI"].tap()
        wait(for: app.buttons["Try an example"])
        picture("03-start")
    }

    @MainActor
    func testNoIsARealAnswer() {
        let app = launch("-ask")
        wait(for: app.buttons["Continue"], 30)
        app.buttons["Continue"].tap()
        wait(for: app.buttons["No, only on this iPhone"])
        app.buttons["No, only on this iPhone"].tap()
        wait(for: app.buttons["Try an example"])

        app.buttons["Try an example"].tap()
        // A simulator has no translator of Apple's, so this ends in the advice
        // someone without the languages gets. What matters is that it does not
        // send anything, or hang.
        wait(for: app.buttons["Close"], 60)
        picture("04-on-this-iphone")
    }

    /// The icon and the name under it, between those of other apps.
    @MainActor
    func testTheIconOnTheHomeScreen() {
        _ = launch()
        XCUIDevice.shared.press(.home)
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let icon = home.icons["NL Lens"]
        wait(for: icon)
        for _ in 0..<3 where !icon.isHittable { home.swipeLeft() }
        picture("18-home-screen")
    }

    // MARK: - A picture, and everything about it

    @MainActor
    func testFromPictureToAnswer() throws {
        let app = launch()
        wait(for: app.buttons["Try an example"], 30)
        app.buttons["Try an example"].tap()

        wait(for: app.buttons["Read as text"], 60)
        picture("05-overlay-with-controls")
        // The controls fade so that it looks like the screen it replaces.
        XCTAssertTrue(app.buttons["Read as text"].waitForNonExistence(timeout: 15))
        picture("06-overlay")
        let overlay = XCUIScreen.main.screenshot()

        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.86)).tap()
        wait(for: app.buttons["Read as text"])
        app.buttons["Read as text"].tap()
        wait(for: app.staticTexts["Your monthly payment is going up"])
        picture("07-reading")

        app.buttons["Explain this screen"].tap()
        wait(for: app.staticTexts["Watch out"], 40)
        picture("08-explain")

        app.buttons["Ask about this screen"].tap()
        let field = field("Ask a question", in: app)
        field.tap()
        field.typeText("Do I have to accept this?")
        // The keyboard has a Send of its own, which does the same.
        app.buttons["Send"].firstMatch.tap()
        wait(for: app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'untick the box'")).firstMatch, 40)
        picture("09-chat")

        app.buttons["Close"].tap()
        app.tabBars.buttons["History"].tap()
        wait(for: app.staticTexts["History"])
        picture("10-history")

        // Opened again it is as it was left, with what was asked about it.
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Example Energy'")).firstMatch.tap()
        wait(for: app.buttons["Ask about this screen"])
        app.buttons["Ask about this screen"].tap()
        wait(for: app.staticTexts["Do I have to accept this?"])
        picture("19-reopened")
        // The Dutch picture is not kept, so nothing may offer to show it.
        app.buttons["Show the screen"].tap()
        wait(for: app.buttons["Close"])
        XCTAssertFalse(app.staticTexts["Hold anywhere to see the Dutch"].exists)
        try checkEnglish(on: overlay)
    }

    /// A warning of a scam once lay on top of the controls, and the screen it
    /// warned about could not be closed.
    @MainActor
    func testAWarningLeavesTheWayOutFree() {
        let app = launch("-scam")
        wait(for: app.buttons["Try an example"], 30)
        app.buttons["Try an example"].tap()
        wait(for: app.buttons["Read as text"], 60)
        app.buttons["Read as text"].tap()

        let warning = app.buttons.matching(NSPredicate(format: "label CONTAINS 'This looks like a scam'")).firstMatch
        wait(for: warning, 30)
        warning.tap()
        wait(for: app.staticTexts["It asks for your password and your PIN."])
        picture("20-warning")
        XCTAssertTrue(app.buttons["Close"].isHittable)

        app.buttons["Show the screen"].tap()
        // Only the text has this one, and it is there until the fade is over.
        XCTAssertTrue(app.buttons["Copy all"].waitForNonExistence(timeout: 10))
        picture("21-warning-on-the-screen")
        XCTAssertTrue(app.buttons["Close"].isHittable)
        app.buttons["Close"].tap()
        XCTAssertTrue(warning.waitForNonExistence(timeout: 15))
    }

    @MainActor
    func testSettingsAndWriting() {
        let app = launch()
        wait(for: app.tabBars.buttons["Settings"], 30)
        app.tabBars.buttons["Settings"].tap()
        wait(for: app.switches["Cloud AI"])
        wait(for: app.staticTexts["Today's free AI"])
        picture("11-settings")

        app.tabBars.buttons["Write"].tap()
        let field = field("What do you want to say?", in: app)
        field.tap()
        field.typeText("I don't agree with the new amount. Could you lower it to 155 euros?")
        app.buttons["Translate to Dutch"].tap()
        wait(for: app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'termijnbedrag'")).firstMatch, 30)
        picture("12-write")
    }

    // MARK: - On top of another app

    /// The real share sheet, starting the real extension in its own process.
    @MainActor
    func testTranslateToEnglishFromTheShareSheet() throws {
        let app = launch()
        share(in: app, picture: "13-share-sheet")

        wait(for: app.buttons["Read as text"], 60)
        picture("14-on-top")
        let overlay = XCUIScreen.main.screenshot()
        app.buttons["Explain this screen"].tap()
        wait(for: app.staticTexts["Watch out"], 40)
        picture("15-explained-on-top")

        // The share sheet underneath has a Close as well.
        app.buttons.matching(NSPredicate(format: "label == 'Close'")).allElementsBoundByIndex.first { $0.isHittable }?.tap()
        XCTAssertTrue(app.buttons["Read as text"].waitForNonExistence(timeout: 15))
        wait(for: app.images["The example, in Dutch"])
        picture("16-back-where-it-was")
        try checkEnglish(on: overlay)
    }

    /// Two at once, as files: what sharing screenshots from Photos does. They
    /// become one text, and what is on both of them appears in it once.
    @MainActor
    func testSeveralScreenshotsBecomeOneText() {
        let app = launch("-files")
        share(in: app)

        let heading = app.staticTexts.matching(NSPredicate(format: "label == 'Your monthly payment is going up'"))
        wait(for: heading.firstMatch, 60)
        XCTAssertEqual(heading.count, 1)
        picture("17-several-as-one")
    }

    @MainActor
    private func share(in app: XCUIApplication, picture name: String? = nil) {
        wait(for: app.tabBars.buttons["Settings"], 30)
        app.tabBars.buttons["Settings"].tap()
        let developer = app.buttons["Developer"]
        for _ in 0..<8 where !developer.isHittable { app.swipeUp() }
        developer.tap()
        wait(for: app.buttons["Share the example picture"])
        app.buttons["Share the example picture"].tap()

        let action = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == 'Translate to English'")
        ).firstMatch
        _ = action.waitForExistence(timeout: 20)
        for _ in 0..<3 where !(action.exists && action.isHittable) { app.swipeUp() }
        if let name { picture(name) }
        wait(for: action, 10)
        action.tap()
    }

    // MARK: - What is on the screen

    /// Both lines of the heading and both beside the tick box, read the way a
    /// person would: by looking. To the system the overlay is one picture.
    ///
    /// Last in a test, because it takes seconds, and the controls on the screen
    /// do not wait that long.
    private func checkEnglish(on screen: XCUIScreenshot, line: UInt = #line) throws {
        let request = VNRecognizeTextRequest()
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: XCTUnwrap(screen.image.cgImage)).perform([request])
        let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")

        for english in ["Your monthly payment", "going up", "extend my contract", "one year"] {
            XCTAssertTrue(text.contains(english), "\(english) is missing: \(text)", line: line)
        }
        for dutch in ["termijnbedrag", "omhoog", "verleng", "jaar"] {
            XCTAssertFalse(text.contains(dutch), "\(dutch) still shows: \(text)", line: line)
        }
    }

    // MARK: -

    @MainActor
    private func launch(_ arguments: String...) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo"] + arguments
        app.launch()
        return app
    }

    @MainActor
    private func wait(for element: XCUIElement, _ seconds: TimeInterval = 15, line: UInt = #line) {
        if element.waitForExistence(timeout: seconds) { return }
        picture("failed-line-\(line)")
        XCTFail("waited \(Int(seconds)) s for \(element)", line: line)
    }

    /// A field that grows with its text is a text field to some versions of iOS
    /// and a text view to others. Which one is only known once it is there.
    @MainActor
    private func field(_ name: String, in app: XCUIApplication, line: UInt = #line) -> XCUIElement {
        for _ in 0..<15 {
            if app.textFields[name].waitForExistence(timeout: 1) { return app.textFields[name] }
            if app.textViews[name].exists { return app.textViews[name] }
        }
        picture("failed-line-\(line)")
        XCTFail("no field called \(name)", line: line)
        return app.textFields[name]
    }

    @MainActor
    private func picture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
