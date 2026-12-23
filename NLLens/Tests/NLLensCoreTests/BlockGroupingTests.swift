import XCTest
@testable import NLLensCore

final class BlockGroupingTests: XCTestCase {

    private func line(_ id: Int, _ text: String, left: Double, baseline: Double, length: Double = 700, size: Double = 48, isMarked: Bool = false) -> TextBlock {
        let look = LineLook(
            left: left, right: left + length, top: baseline - 0.74 * size, bottom: baseline + 0.21 * size,
            baseline: baseline, fontSize: size, isMarked: isMarked
        )
        return TextBlock(id: id, text: text, box: look.box(width: 1206, height: 2622), look: look)
    }

    /// As close as two lines of a sentence can be, and each with a mark of its
    /// own, whether or not the recogniser read that.
    func testEachItemOfAListIsItsOwn() {
        let items = [line(0, "Vóór 23.59 uur besteld", left: 120, baseline: 500), line(1, "Gratis retourneren", left: 120, baseline: 580)]
        XCTAssertEqual(BlockGrouping.group(items).count, 1, "without marks it could be a sentence")

        let marks = [line(2, "✓", left: 52, baseline: 498, length: 34), line(3, "✓", left: 52, baseline: 578, length: 34)]
        XCTAssertEqual(BlockGrouping.group(items + marks).count, 4)
        XCTAssertEqual(BlockGrouping.group([items[0], line(1, "Gratis retourneren", left: 120, baseline: 580, isMarked: true)]).count, 2)

        for (one, two) in [("1. Log in", "2. Controleer uw gegevens"), ("• Paspoort", "• Loonstrook"), ("a) ja", "b) nee"), ("- Huur", "- Zorg")] {
            XCTAssertEqual(BlockGrouping.group([line(0, one, left: 120, baseline: 500), line(1, two, left: 120, baseline: 562)]).count, 2, one)
        }
        for next in ["1 februari 2027.", "2027. Dat is", "€ 12,50 per maand", "u heeft"] {
            XCTAssertEqual(BlockGrouping.group([line(0, "Vanaf", left: 120, baseline: 500), line(1, next, left: 120, baseline: 562)]).count, 1, next)
        }

        // The second line of an item has none.
        let long = [items[0], marks[0], line(1, "en morgen in huis", left: 120, baseline: 580)]
        XCTAssertEqual(BlockGrouping.group(long).map(\.text), ["✓", "Vóór 23.59 uur besteld en morgen in huis"])
    }

    func testALittleMoreSpaceBeginsAnotherParagraph() {
        let page = [500.0, 562, 624, 706, 768].enumerated().map { line($0.offset, "regel \($0.offset)", left: 60, baseline: $0.element) }
        XCTAssertEqual(BlockGrouping.group(page).map(\.text), ["regel 0 regel 1 regel 2", "regel 3 regel 4"])
    }

    /// As the recogniser saw a sentence beside a tick box: the tick box by
    /// itself, and once more as part of the first line. That made the line too
    /// tall to belong to the next one, and "one year" stayed in Dutch.
    func testALineBesideATickBoxIsJoinedWithTheNext() {
        let first = Letters.all["label"]!, second = Letters.all["accent"]!
        var picture = TestPicture(height: 260)
        picture.fill(40..<112, 50..<122, RGB(red: 15, green: 107, blue: 79))
        picture.write(first, left: 150, baseline: 100)
        picture.write(second, left: 150, baseline: 166)
        let boxes: [(String, LineLook.Box)] = [
            ("V", .init(left: 40, top: 50, right: 112, bottom: 122)),
            ("V " + first.text, .init(left: 38, top: 46, right: 460, bottom: 126)),
            (second.text, TestPicture.box(second, left: 150, baseline: 166)),
        ]
        let blocks = boxes.enumerated().map { id, line in
            let look = picture.look(line.1, line.0)
            return TextBlock(id: id, text: line.0, box: look.box(width: 900, height: 260), look: look)
        }
        XCTAssertEqual(BlockGrouping.group(blocks).map(\.text), ["V", "V Huidig bedrag één uur"])
    }

    private func line(_ id: Int, _ text: String, y: Double, x: Double = 0.1, width: Double = 0.6) -> TextBlock {
        TextBlock(
            id: id, text: text,
            box: BoundingBox(x: x, y: y, width: width, height: 0.03),
            confidence: 1
        )
    }

    func testConsecutiveLinesMergeIntoParagraph() {
        let blocks = [
            line(0, "Wij hebben uw betaling", y: 0.10),
            line(1, "niet kunnen verwerken.", y: 0.14),
        ]
        let grouped = BlockGrouping.group(blocks)
        XCTAssertEqual(grouped.count, 1)
        XCTAssertEqual(grouped[0].text, "Wij hebben uw betaling niet kunnen verwerken.")
    }

    func testDistantLinesStaySeparate() {
        let blocks = [
            line(0, "Kop", y: 0.10),
            line(1, "Ver weg", y: 0.70),
        ]
        XCTAssertEqual(BlockGrouping.group(blocks).count, 2)
    }

    func testSideBySideColumnsDoNotMerge() {
        let blocks = [
            line(0, "Links", y: 0.20, x: 0.05, width: 0.25),
            line(1, "Rechts", y: 0.24, x: 0.65, width: 0.25),
        ]
        XCTAssertEqual(BlockGrouping.group(blocks).count, 2, "different columns")
    }

    func testDifferentTextSizesDoNotMerge() {
        let heading = TextBlock(
            id: 0, text: "Titel",
            box: BoundingBox(x: 0.1, y: 0.1, width: 0.5, height: 0.08)
        )
        let body = TextBlock(
            id: 1, text: "kleine tekst",
            box: BoundingBox(x: 0.1, y: 0.19, width: 0.5, height: 0.02)
        )
        XCTAssertEqual(BlockGrouping.group([heading, body]).count, 2)
    }

    /// A title and its small grey subtitle stand as close as two lines of one
    /// sentence. Joined, they were translated as one and drawn as one.
    func testLinesInAnotherStyleDoNotMerge() {
        func look(_ size: Double, _ stroke: Double, _ ink: RGB) -> LineLook {
            LineLook(left: 0, right: 1, top: 0, bottom: 1, baseline: 1, fontSize: size, stroke: stroke, ink: ink)
        }
        let grey = RGB(red: 154, green: 161, blue: 173)
        func joined(_ first: LineLook, _ second: LineLook) -> Int {
            var lines = [line(0, "Betaalpas blokkeren", y: 0.1), line(1, "Pas eindigt op 4471", y: 0.135)]
            lines[0].look = first
            lines[1].look = second
            return BlockGrouping.group(lines).count
        }
        XCTAssertEqual(joined(look(48, 0.09, .black), look(47, 0.085, .black)), 1)
        XCTAssertEqual(joined(look(48, 0.09, .black), look(39, 0.09, .black)), 2, "smaller")
        XCTAssertEqual(joined(look(48, 0.124, .black), look(48, 0.088, .black)), 2, "not bold")
        XCTAssertEqual(joined(look(48, 0.09, .black), look(48, 0.09, grey)), 2, "another colour")
    }

    func testABlockRemembersItsLines() {
        let group = BlockGrouping.group([line(0, "Uw termijnbedrag", y: 0.1), line(1, "gaat omhoog", y: 0.135)])
        XCTAssertEqual(group.count, 1)
        XCTAssertEqual(group[0].lines.map(\.text), ["Uw termijnbedrag", "gaat omhoog"])
        XCTAssertEqual(group[0].lines.map(\.box.y), [0.1, 0.135])
    }

    func testMergedBoxCoversBothLines() {
        let blocks = [
            line(0, "Een", y: 0.10),
            line(1, "Twee", y: 0.14),
        ]
        let grouped = BlockGrouping.group(blocks)
        XCTAssertEqual(grouped.count, 1)
        let box = grouped[0].box
        XCTAssertLessThanOrEqual(box.y, 0.10)
        XCTAssertGreaterThanOrEqual(box.maxY, 0.17 - 0.0001)
    }

    func testSingleBlockPassesThroughUnchanged() {
        let blocks = [line(0, "Alleen", y: 0.3)]
        XCTAssertEqual(BlockGrouping.group(blocks).count, 1)
    }

    func testGroupingIsStableForEmptyInput() {
        XCTAssertTrue(BlockGrouping.group([]).isEmpty)
    }
}

final class BoundingBoxTests: XCTestCase {

    func testVisionRectIsFlippedToTopLeftOrigin() {
        // A box at the BOTTOM in Vision coordinates (low y) must land at the
        // BOTTOM in top-left coordinates (high y).
        let bottom = BoundingBox.fromVisionNormalized(x: 0.1, y: 0.05, width: 0.3, height: 0.1)
        XCTAssertEqual(bottom.y, 0.85, accuracy: 0.0001)

        // A box at the TOP in Vision coordinates (high y) lands near y = 0.
        let top = BoundingBox.fromVisionNormalized(x: 0.1, y: 0.85, width: 0.3, height: 0.1)
        XCTAssertEqual(top.y, 0.05, accuracy: 0.0001)
    }

    func testFlipPreservesWidthHeightAndX() {
        let box = BoundingBox.fromVisionNormalized(x: 0.2, y: 0.3, width: 0.4, height: 0.05)
        XCTAssertEqual(box.x, 0.2, accuracy: 0.0001)
        XCTAssertEqual(box.width, 0.4, accuracy: 0.0001)
        XCTAssertEqual(box.height, 0.05, accuracy: 0.0001)
    }

    func testFlipIsItsOwnInverse() {
        let original = BoundingBox.fromVisionNormalized(x: 0.1, y: 0.25, width: 0.5, height: 0.2)
        let roundTrip = BoundingBox.fromVisionNormalized(
            x: original.x, y: original.y, width: original.width, height: original.height
        )
        XCTAssertEqual(roundTrip.y, 0.25, accuracy: 0.0001)
    }

    func testFullHeightBoxStartsAtZero() {
        let box = BoundingBox.fromVisionNormalized(x: 0, y: 0, width: 1, height: 1)
        XCTAssertEqual(box.y, 0, accuracy: 0.0001)
    }

    func testUnionCoversBothBoxes() {
        let a = BoundingBox(x: 0.1, y: 0.1, width: 0.2, height: 0.1)
        let b = BoundingBox(x: 0.15, y: 0.3, width: 0.3, height: 0.1)
        let union = a.union(b)
        XCTAssertEqual(union.x, 0.1, accuracy: 0.0001)
        XCTAssertEqual(union.y, 0.1, accuracy: 0.0001)
        XCTAssertEqual(union.maxX, 0.45, accuracy: 0.0001)
        XCTAssertEqual(union.maxY, 0.4, accuracy: 0.0001)
    }
}

/// A group becomes one translation unit. Let it grow without limit and a page
/// of prose arrives at the model as a single enormous string, which it will
/// paraphrase rather than render — losing whole sentences with nothing to
/// detect the loss against.
final class BlockGroupingCapTests: XCTestCase {

    /// Consecutive lines close enough that grouping wants to merge them all.
    private func paragraph(lines: Int, text: String = "een regel tekst") -> [TextBlock] {
        (0..<lines).map { index in
            TextBlock(
                id: index, text: text,
                box: BoundingBox(
                    x: 0.1, y: Double(index) * 0.04, width: 0.8, height: 0.03
                )
            )
        }
    }

    func testLongParagraphIsSplitByLineCount() {
        let grouped = BlockGrouping.group(paragraph(lines: 30))
        XCTAssertGreaterThan(grouped.count, 1, "30 lines must not become one unit")
        for group in grouped {
            XCTAssertLessThanOrEqual(
                group.text.count, BlockGrouping.Options.default.maxCharactersPerGroup + 40,
                "group overshot the character cap"
            )
        }
    }

    func testCharacterCapSplitsEvenFewLines() {
        let long = String(repeating: "lang ", count: 60)   // ~300 chars each
        let grouped = BlockGrouping.group(paragraph(lines: 4, text: long))
        XCTAssertGreaterThan(grouped.count, 1, "long lines must split on characters")
    }

    func testNothingIsLostWhenAGroupIsSplit() {
        let blocks = paragraph(lines: 30)
        let grouped = BlockGrouping.group(blocks)

        let originalWords = blocks.flatMap { $0.text.split(separator: " ") }.count
        let groupedWords = grouped.flatMap { $0.text.split(separator: " ") }.count
        XCTAssertEqual(groupedWords, originalWords, "splitting must not drop text")
    }

    func testShortParagraphStillMergesNormally() {
        let grouped = BlockGrouping.group(paragraph(lines: 3))
        XCTAssertEqual(grouped.count, 1, "capping must not stop ordinary merging")
    }

    func testCapIsConfigurable() {
        let options = BlockGrouping.Options(maxLinesPerGroup: 2)
        let grouped = BlockGrouping.group(paragraph(lines: 6), options: options)
        XCTAssertGreaterThanOrEqual(grouped.count, 3)
        for group in grouped {
            XCTAssertLessThanOrEqual(group.text.split(separator: " ").count, 2 * 3)
        }
    }
}

/// Reproduces the Budget Thuis message screen, where a bolt icon sat in the
/// margin between the two lines of a wrapped date and split them into separate
/// boxes — leaving "2026" on screen untranslated beside its own translation.
final class BlockGroupingAsideTests: XCTestCase {

    private func line(_ id: Int, _ text: String, y: Double, x: Double = 0.14, width: Double = 0.78) -> TextBlock {
        TextBlock(
            id: id, text: text,
            box: BoundingBox(x: x, y: y, width: width, height: 0.022)
        )
    }

    /// Narrow, in the left margin, vertically between the two text lines.
    private func marginIcon(_ id: Int, y: Double) -> TextBlock {
        TextBlock(
            id: id, text: "/",
            box: BoundingBox(x: 0.04, y: y, width: 0.05, height: 0.022)
        )
    }

    func testMarginIconDoesNotSplitAWrappedLine() {
        let blocks = [
            line(0, "Energie van Budget Thuis • 25 augustus", y: 0.18),
            marginIcon(1, y: 0.19),
            line(2, "2026", y: 0.21),
        ]
        let grouped = BlockGrouping.group(blocks)

        let joined = grouped.first { $0.text.contains("Budget Thuis") }
        XCTAssertNotNil(joined)
        XCTAssertTrue(
            joined?.text.contains("2026") == true,
            "the wrapped date must stay one block: got \(grouped.map(\.text))"
        )
    }

    func testTheAsideIsStillKeptAsItsOwnBlock() {
        // Stepping over it must not throw it away.
        let blocks = [
            line(0, "Eerste regel tekst", y: 0.18),
            marginIcon(1, y: 0.19),
            line(2, "tweede regel tekst", y: 0.21),
        ]
        let grouped = BlockGrouping.group(blocks)
        XCTAssertTrue(
            grouped.contains { $0.text == "/" },
            "the icon should survive as its own block"
        )
    }

    func testAWideFollowingParagraphStillStartsANewGroup() {
        // Only narrow, off-column blocks are asides. A real next paragraph is
        // not one, however close it sits.
        let blocks = [
            line(0, "Kop van het bericht", y: 0.18),
            line(1, "Een heel ander blok ver hieronder", y: 0.62),
        ]
        XCTAssertEqual(BlockGrouping.group(blocks).count, 2)
    }

    func testAsideDetectionRequiresBothNarrowAndOffColumn() {
        let column = [line(0, "Een regel in de kolom", y: 0.18)]
        let options = BlockGrouping.Options.default

        // Narrow but sitting inside the column: part of the text, not an aside.
        let inColumn = TextBlock(
            id: 1, text: "x",
            box: BoundingBox(x: 0.3, y: 0.19, width: 0.05, height: 0.022)
        )
        XCTAssertFalse(BlockGrouping.isAside(inColumn, from: column, options: options))

        // Narrow and out in the margin: an aside.
        XCTAssertTrue(BlockGrouping.isAside(marginIcon(2, y: 0.19), from: column, options: options))

        // Wide: never an aside, wherever it sits.
        let wide = line(3, "Een even brede regel", y: 0.19)
        XCTAssertFalse(BlockGrouping.isAside(wide, from: column, options: options))
    }

    func testRunOfAsidesIsBounded() {
        // A sidebar of icons should not let one paragraph swallow the screen.
        var blocks = [line(0, "Eerste regel", y: 0.10)]
        for index in 1...6 {
            blocks.append(marginIcon(index, y: 0.10 + Double(index) * 0.03))
        }
        blocks.append(line(7, "Laatste regel", y: 0.34))

        let grouped = BlockGrouping.group(blocks)
        XCTAssertFalse(
            grouped.first?.text.contains("Laatste regel") == true,
            "six interruptions is a new section, not an aside"
        )
    }

    func testNothingIsLostWhenAsidesAreSteppedOver() {
        let blocks = [
            line(0, "regel een", y: 0.18),
            marginIcon(1, y: 0.19),
            line(2, "regel twee", y: 0.21),
            marginIcon(3, y: 0.23),
            line(4, "regel drie", y: 0.25),
        ]
        let grouped = BlockGrouping.group(blocks)
        let words = grouped.flatMap { $0.text.split(separator: " ") }.count
        let original = blocks.flatMap { $0.text.split(separator: " ") }.count
        XCTAssertEqual(words, original, "stepping over an aside must not drop it")
    }
}

/// Reproduces the Budget Thuis rates screen, where stacked labels merged with
/// the footnote below them into one band spanning the full row — which then
/// painted over the amounts on the right and erased them.
final class BlockGroupingLabelValueTests: XCTestCase {

    private func label(_ id: Int, _ text: String, y: Double) -> TextBlock {
        TextBlock(id: id, text: text, box: BoundingBox(x: 0.08, y: y, width: 0.50, height: 0.03))
    }

    private func amount(_ id: Int, _ text: String, y: Double) -> TextBlock {
        TextBlock(id: id, text: text, box: BoundingBox(x: 0.78, y: y, width: 0.15, height: 0.03))
    }

    private func footnote(_ id: Int, y: Double) -> TextBlock {
        TextBlock(
            id: id,
            text: "Bovenstaande tarieven zijn inclusief energiebelasting en btw.",
            box: BoundingBox(x: 0.08, y: y, width: 0.85, height: 0.05)
        )
    }

    private var ratesScreen: [TextBlock] {
        [
            label(0, "Vaste leveringskosten stroom:", y: 0.70),
            amount(1, "€ 9,99", y: 0.70),
            label(2, "Vaste leveringskosten gas:", y: 0.745),
            amount(3, "€ 8,99", y: 0.745),
            footnote(4, y: 0.79),
        ]
    }

    func testAmountsAreNeverEnclosedByAMergedGroup() {
        // The actual damage: a box covering the amounts paints over them.
        let grouped = BlockGrouping.group(ratesScreen)

        for amountText in ["€ 9,99", "€ 8,99"] {
            let holder = grouped.first { $0.text.contains(amountText) }
            XCTAssertNotNil(holder, "\(amountText) vanished from the output")

            for other in grouped where other.id != holder?.id {
                let box = other.box
                let amountBox = holder!.box
                let coveredX = max(0, min(box.maxX, amountBox.maxX) - max(box.x, amountBox.x))
                let coveredY = max(0, min(box.maxY, amountBox.maxY) - max(box.y, amountBox.y))
                let fraction = (coveredX * coveredY) / (amountBox.width * amountBox.height)
                XCTAssertLessThanOrEqual(
                    fraction, 0.5,
                    "a group's box covers \(amountText) and would erase it"
                )
            }
        }
    }

    func testStackedLabelsStaySeparate() {
        let grouped = BlockGrouping.group(ratesScreen)
        XCTAssertFalse(
            grouped.contains { $0.text.contains("stroom:") && $0.text.contains("gas:") },
            "two labels merged into one run: \(grouped.map(\.text))"
        )
    }

    func testFootnoteDoesNotJoinTheLabels() {
        let grouped = BlockGrouping.group(ratesScreen)
        XCTAssertFalse(
            grouped.contains { $0.text.contains("stroom:") && $0.text.contains("Bovenstaande") }
        )
    }

    func testNothingIsLost() {
        let grouped = BlockGrouping.group(ratesScreen)
        let words = grouped.flatMap { $0.text.split(separator: " ") }.count
        let original = ratesScreen.flatMap { $0.text.split(separator: " ") }.count
        XCTAssertEqual(words, original)
    }

    func testOrdinaryProseStillMerges() {
        // The guard must not stop real paragraphs joining.
        let prose = (0..<4).map { index in
            TextBlock(
                id: index, text: "een regel van gewone lopende tekst",
                box: BoundingBox(x: 0.08, y: 0.1 + Double(index) * 0.04, width: 0.85, height: 0.03)
            )
        }
        XCTAssertEqual(BlockGrouping.group(prose).count, 1)
    }

    func testSwallowGuardDetectsEnclosure() {
        let group = [label(0, "a:", y: 0.1), footnote(1, y: 0.16)]
        let outsider = amount(2, "€ 9,99", y: 0.1)
        XCTAssertTrue(
            BlockGrouping.wouldSwallowOutsider(group, among: group + [outsider])
        )
        XCTAssertFalse(
            BlockGrouping.wouldSwallowOutsider(group, among: group),
            "with nothing outside there is nothing to swallow"
        )
    }
}
