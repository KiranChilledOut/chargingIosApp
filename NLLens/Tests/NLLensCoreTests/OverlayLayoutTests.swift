import XCTest
@testable import NLLensCore

final class OverlayLayoutTests: XCTestCase {

    /// Every letter half as wide as it is high: wrong for any font, and enough
    /// to tell whether the arithmetic is right.
    private let ruler: OverlayLayout.Ruler = { text, size, weight in Double(text.count) * size * (weight == .regular ? 0.5 : 0.55) }

    private func line(
        _ left: Double, _ right: Double, _ baseline: Double, size: Double = 48, stroke: Double = 0.088, slope: Double = 0,
        room: (Double, Double) = (0, 0), open: (Bool, Bool) = (false, false), icon: Bool = false, ink: RGB = .black, ground: Ground = Ground(.white)
    ) -> LineLook {
        LineLook(
            left: left, right: right, top: baseline - 0.72 * size, bottom: baseline, baseline: baseline, slope: slope,
            fontSize: size, stroke: stroke, ink: ink, ground: ground,
            roomLeft: room.0, roomRight: room.1, openLeft: open.0, openRight: open.1, iconBefore: icon
        )
    }

    private func plan(_ blocks: (String, [LineLook])...) -> [OverlayLayout.Run] {
        OverlayLayout.plan(
            blocks.enumerated().map { .init(id: $0.offset, source: "Nederlands", english: $0.element.0, lines: $0.element.1) },
            width: 1206, ruler: ruler
        )
    }

    func testALabelTakesTheDutchOnesPlaceAndLooks() throws {
        let green = RGB(red: 15, green: 90, blue: 67)
        let run = try XCTUnwrap(plan(("Account", [line(108, 304, 1330, stroke: 0.14, room: (51, 214), ink: green)])).first)
        XCTAssertEqual(run.lines.map(\.text), ["Account"])
        XCTAssertEqual(run.lines[0].left, 108)
        XCTAssertEqual(run.lines[0].baseline, 1330)
        XCTAssertEqual(run.fontSize, 48)
        XCTAssertEqual(run.weight, .bold)
        XCTAssertEqual(run.colour, green)
    }

    func testTheTextOfAButtonStaysInTheMiddle() {
        let run = plan(("Agree", [line(500, 704, 1909, stroke: 0.14, room: (440, 440))]))[0]
        XCTAssertEqual(run.lines[0].left + ruler("Agree", 48, .bold) / 2, 602, accuracy: 0.5)
    }

    func testTheOuterLabelsOfATabBarFollowTheOthers() {
        let runs = plan(
            ("Messages", [line(79, 242, 2542, size: 38, room: (78, 155), open: (true, false))]),
            ("Usage", [line(398, 540, 2542, size: 38, room: (155, 155))]),
            ("Bills", [line(696, 841, 2542, size: 38, room: (155, 156))])
        )
        XCTAssertEqual(runs[0].lines[0].left + ruler("Messages", 38, .regular) / 2, 160.5, accuracy: 0.5)
    }

    func testAnAmountStaysAtTheEndOfItsRow() {
        let run = plan(("a month", [line(900, 1096, 1035, room: (480, 49))]))[0]
        XCTAssertEqual(run.lines[0].left + ruler("a month", 48, .regular), 1096, accuracy: 0.5)
    }

    func testAParagraphWrapsWhereTheDutchDidAndKeepsItsLines() {
        let run = plan(("You used more electricity than expected, so we are raising your monthly payment", [
            line(60, 1059, 741, room: (59, 146), open: (true, true)),
            line(60, 1121, 810, room: (59, 84), open: (true, true)),
            line(60, 371, 878, room: (59, 834), open: (true, true)),
        ]))[0]
        XCTAssertEqual(run.fontSize, 48)
        XCTAssertEqual(run.lines.map(\.left), [60, 60])
        XCTAssertEqual(run.lines.map(\.baseline), [741, 809.5])
        for line in run.lines { XCTAssertLessThanOrEqual(60 + ruler(line.text, 48, .regular), 1146) }
    }

    /// In a card with 48 pixels of padding, there are 48 on the right as well.
    /// Next to another text there is no card, and the room is there to use.
    func testTextKeepsTheSamePaddingOnBothSidesOfACard() {
        // With "it" still on the first line, 40 would be left.
        let english = "Please note that for our own safety it will be switched off"
        let inCard = plan((english, [line(100, 900, 500, room: (48, 152)), line(100, 600, 560, room: (48, 452))]))[0]
        XCTAssertEqual(inCard.lines.count, 2)
        for line in inCard.lines { XCTAssertLessThanOrEqual(line.left + ruler(line.text, inCard.fontSize, .regular), 1052 - 48) }

        let beside = plan(("On", [line(100, 200, 500, room: (40, 100))]), ("Switched off", [line(300, 460, 500, room: (100, 170))]))[1]
        XCTAssertEqual(beside.fontSize, 48)
        XCTAssertEqual(beside.lines.count, 1)
    }

    /// The rule that matters most: a reader cannot tell a shortened sentence
    /// from a complete one.
    func testNothingIsEverCutOff() {
        let words = "Please note that for your own safety you will be logged out automatically after five minutes".split(separator: " ").map(String.init)
        for count in 1...words.count {
            for right in [140.0, 300, 900] {
                for lines in 1...3 {
                    let english = words.prefix(count).joined(separator: " ")
                    let dutch = (0..<lines).map { line(100, right, 500 + Double($0) * 60, room: (90, 30)) }
                    let run = plan((english, dutch))[0]
                    XCTAssertEqual(run.lines.map(\.text).joined(separator: " "), english)
                    XCTAssertGreaterThanOrEqual(run.fontSize, 24)
                }
            }
        }
    }

    func testAnAmountIsNotSplitFromItsCurrency() {
        let dutch = [line(100, 700, 500, room: (90, 30)), line(100, 700, 560, room: (90, 30)), line(100, 700, 620, room: (90, 30))]
        for length in 1...30 {
            let run = plan((String(repeating: "x", count: length) + " from € 148,00 to € 176,00 a month", dutch))[0]
            for line in run.lines { XCTAssertFalse(line.text.hasSuffix("€"), "\(run.lines.map(\.text))") }
            XCTAssertTrue(run.lines.map(\.text).joined(separator: " ").contains("€\u{A0}176,00"))
        }
    }

    func testLongerEnglishFirstTakesTheFreeRoomThenGetsSmaller() {
        // Eleven letters and room for thirty.
        let roomy = plan(("Change daily limit", [line(100, 364, 500, room: (90, 500))]))[0]
        XCTAssertEqual(roomy.fontSize, 48)
        XCTAssertEqual(roomy.lines.count, 1)

        let tight = plan(("Change daily limit", [line(100, 364, 500, room: (90, 60))]))[0]
        XCTAssertLessThan(tight.fontSize, 48)
        XCTAssertLessThanOrEqual(tight.lines.map { ruler($0.text, tight.fontSize, .regular) }.max()!, 264 + 60)
    }

    func testAnotherTranslationIsNotRunInto() {
        let runs = plan(
            ("A considerably longer label", [line(100, 400, 500, room: (90, 300))]),
            ("And a longer value", [line(700, 1100, 500, room: (300, 50))])
        )
        XCTAssertLessThan(runs[0].lines.map { $0.left + ruler($0.text, runs[0].fontSize, runs[0].weight) }.max()!, runs[1].lines.map(\.left).min()!)
    }

    func testWhatWasOneSizeStaysOneSize() {
        // Measured a pixel apart, and one of them has to shrink a little.
        let runs = plan(
            ("Women", [line(100, 220, 500, size: 47, room: (40, 40))]),
            ("Men", [line(400, 510, 500, size: 48, room: (40, 40))]),
            ("Children", [line(700, 865, 500, size: 49, stroke: 0.095, room: (40, 40))])
        )
        XCTAssertEqual(Set(runs.map(\.fontSize)).count, 1)
        XCTAssertEqual(Set(runs.map(\.weight)).count, 1)
    }

    func testOneLongLabelDoesNotShrinkTheScreen() {
        let runs = plan(
            ("On", [line(100, 300, 500, room: (40, 40))]),
            ("Off", [line(100, 300, 600, room: (40, 40))]),
            ("Use outside Europe is currently switched on for this card", [line(100, 300, 700, room: (40, 40))])
        )
        XCTAssertEqual(runs[0].fontSize, 48)
        XCTAssertEqual(runs[1].fontSize, 48)
        XCTAssertLessThan(runs[2].fontSize, 40)
    }

    /// The tick box itself is still on the screen.
    func testACharacterReadFromAnIconIsNotDrawn() {
        let look = line(170, 1088, 1674, room: (37, 117), icon: true)
        func english(_ text: String, from dutch: String) -> String {
            OverlayLayout.plan([.init(id: 0, source: dutch, english: text, lines: [look])], width: 1206, ruler: ruler)[0].lines.map(\.text).joined(separator: " ")
        }
        XCTAssertEqual(english("V Yes, extend", from: "V Ja, verleng"), "Yes, extend")
        XCTAssertEqual(english("Yes, extend", from: "V Ja, verleng"), "Yes, extend", "the model may have dropped it already")
        XCTAssertEqual(english("Online ordering", from: "Online bestellen"), "Online ordering", "an icon beside it, but not in what was read")
    }

    func testATiltedLineIsFollowed() {
        let slope = -0.012
        let runs = plan(("What do you have to do?", [line(400, 700, 600, slope: slope, room: (390, 390))]))
        let first = runs[0].lines[0]
        XCTAssertEqual(runs[0].slope, slope)
        XCTAssertEqual(first.baseline, 600 + slope * (first.left - 400), accuracy: 0.5)
    }

    // MARK: - Patches

    /// Real letters on every kind of background: afterwards there is nothing
    /// but background, and what stood beside the text is still there.
    func testNothingOfTheDutchIsLeftAndNothingElseIsGone() {
        let teal = RGB(red: 20, green: 120, blue: 110)
        let papers: [(String, Double, (Double, Double) -> RGB)] = [
            ("flat", 0, { _, _ in RGB(red: 243, green: 245, blue: 244) }),
            ("gradient", 0, { x, y in RGB(red: 250 - x * 0.05, green: 140 + x * 0.08, blue: 90 + y * 0.2) }),
            ("tilted", 0.014, { x, y in RGB(red: 240 - x * 0.02, green: 236 - y * 0.03, blue: 225) }),
        ]
        for (name, slope, paper) in papers {
            for letters in Letters.all.values {
                var picture = TestPicture(ground: paper)
                picture.fill(2..<30, 80..<108, teal)
                picture.write(letters, left: 48, baseline: 110, ink: RGB(red: 20, green: 24, blue: 30), slope: slope)
                let look = picture.look(TestPicture.box(letters, left: 48, baseline: 110, off: (0.05, 0.1, -0.05, 0.05), slope: slope), letters.text)
                for patch in plan((letters.text, [look])).flatMap(\.patches) { picture.paint(patch) }

                var worst = 0.0
                for y in 40..<160 { for x in 34..<900 { worst = max(worst, picture[x, y].distance(to: paper(Double(x), Double(y)))) } }
                XCTAssertLessThan(worst, 9, "\(letters.name) on \(name)")
                XCTAssertEqual(picture[16, 94], teal)
                XCTAssertEqual(picture[29, 94], teal)
            }
        }
    }

    func testAnUnderlineGoesWithTheDutchAndComesBackWithTheEnglish() {
        let letters = Letters.all["link"]!, blue = RGB(red: 10, green: 88, blue: 202)
        var picture = TestPicture()
        picture.write(letters, left: 48, baseline: 110, ink: blue)
        picture.fill(48..<48 + letters.width, 113..<116, blue)
        let run = plan(("View all conditions", [picture.look(TestPicture.box(letters, left: 48, baseline: 110), letters.text)]))[0]
        run.patches.forEach { picture.paint($0) }
        XCTAssertEqual(picture[48, 114], .white)
        XCTAssertEqual(picture[47 + letters.width, 114], .white)
        XCTAssertNotNil(run.underline)
        XCTAssertEqual(run.colour, blue)
    }
}
