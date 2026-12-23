import XCTest
@testable import NLLensCore

/// Real letters, saved as how much of each pixel they cover: a few lines in
/// Inter, Roboto, Open Sans and Poppins, as a browser draws them at an iPhone's
/// density.
struct Letters: Decodable {
    var name: String
    var text: String
    var weight: Int
    /// In pixels, as is everything here.
    var size: Double
    var width: Int
    var height: Int
    /// Where the pen starts, left of the first ink.
    var start: Double
    var baseline: Double
    var runs: Data

    static let all: [String: Letters] = {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/letters.json")
        let list = try! JSONDecoder().decode([Letters].self, from: Data(contentsOf: file))
        return Dictionary(uniqueKeysWithValues: list.map { ($0.name, $0) })
    }()

    var coverage: [Double] {
        stride(from: 0, to: runs.count, by: 2).flatMap {
            [Double](repeating: Double(runs[runs.startIndex + $0 + 1]) / 255, count: Int(runs[runs.startIndex + $0]))
        }
    }

    /// As a camera sees them that is not quite in focus, with a margin of this
    /// many pixels for what has run out of the letters.
    func blurred(_ radius: Double) -> (coverage: [Double], width: Int, height: Int, margin: Int) {
        let margin = Int(radius * 3), wide = width + 2 * margin, high = height + 2 * margin
        let lens = (-margin...margin).map { exp(-Double($0 * $0) / (2 * radius * radius)) }
        let whole = lens.reduce(0, +), sharp = coverage
        var across = [Double](repeating: 0, count: wide * high), result = across
        for y in 0..<height {
            for x in 0..<width where sharp[y * width + x] > 0 {
                for step in 0..<lens.count { across[(y + margin) * wide + x + step] += sharp[y * width + x] * lens[step] / whole }
            }
        }
        for y in margin..<margin + height {
            for x in 0..<wide where across[y * wide + x] > 0 {
                for step in 0..<lens.count { result[(y - margin + step) * wide + x] += across[y * wide + x] * lens[step] / whole }
            }
        }
        return (result, wide, high, margin)
    }
}

/// A picture made for a test, with real letters on whatever background.
struct TestPicture {
    let width: Int
    let height: Int
    private(set) var bytes: [UInt8]

    init(width: Int = 900, height: Int = 200, ground: (Double, Double) -> RGB) {
        self.width = width
        self.height = height
        bytes = []
        bytes.reserveCapacity(width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let colour = ground(Double(x), Double(y))
                bytes += [UInt8(colour.red), UInt8(colour.green), UInt8(colour.blue), 255]
            }
        }
    }

    init(width: Int = 900, height: Int = 200, _ ground: RGB = .white) {
        self.init(width: width, height: height) { _, _ in ground }
    }

    subscript(x: Int, y: Int) -> RGB {
        get {
            let at = (y * width + x) * 4
            return RGB(red: Double(bytes[at]), green: Double(bytes[at + 1]), blue: Double(bytes[at + 2]))
        }
        set {
            let at = (y * width + x) * 4
            bytes[at] = UInt8(newValue.red.rounded())
            bytes[at + 1] = UInt8(newValue.green.rounded())
            bytes[at + 2] = UInt8(newValue.blue.rounded())
        }
    }

    /// Puts the first ink at `left` and the letters on `baseline`.
    mutating func write(_ letters: Letters, left: Int, baseline: Int, ink: RGB = .black, slope: Double = 0, blur: Double = 0) {
        let (coverage, width, _, margin) = blur > 0 ? letters.blurred(blur) : (letters.coverage, letters.width, letters.height, 0)
        for (place, share) in coverage.enumerated() where share > 0 {
            let column = place % width - margin
            let x = left + column
            let y = baseline - Int(letters.baseline) + place / width - margin + Int((slope * Double(column)).rounded())
            let paper = self[x, y]
            self[x, y] = RGB(
                red: paper.red + (ink.red - paper.red) * share,
                green: paper.green + (ink.green - paper.green) * share,
                blue: paper.blue + (ink.blue - paper.blue) * share
            )
        }
    }

    mutating func fill(_ x: Range<Int>, _ y: Range<Int>, _ colour: RGB) {
        for y in y { for x in x { self[x, y] = colour } }
    }

    /// A line as thick as a pen makes it.
    mutating func draw(_ from: (Int, Int), _ to: (Int, Int), _ colour: RGB) {
        let steps = max(abs(to.0 - from.0), abs(to.1 - from.1))
        for step in 0...steps {
            let x = from.0 + (to.0 - from.0) * step / steps, y = from.1 + (to.1 - from.1) * step / steps
            fill(x - 2..<x + 3, y - 2..<y + 3, colour)
        }
    }

    mutating func addGrain(_ amount: Double) {
        var noise = Grain()
        for y in 0..<height {
            for x in 0..<width {
                let grain = Double.random(in: -amount...amount, using: &noise), colour = self[x, y]
                self[x, y] = RGB(red: min(max(colour.red + grain, 0), 255), green: min(max(colour.green + grain, 0), 255), blue: min(max(colour.blue + grain, 0), 255))
            }
        }
    }

    /// Darker specks here and there: this share of all pixels.
    mutating func addDust(_ share: Double) {
        var noise = Grain()
        for _ in 0..<Int(share * Double(width * height)) {
            let x = Int.random(in: 0..<width, using: &noise), y = Int.random(in: 0..<height, using: &noise), colour = self[x, y]
            self[x, y] = RGB(red: colour.red * 0.7, green: colour.green * 0.7, blue: colour.blue * 0.7)
        }
    }

    mutating func paint(_ patch: OverlayLayout.Patch) {
        guard let (left, top, pixels) = patch.painted() else { return }
        for y in 0..<pixels.height {
            for x in 0..<pixels.width where pixels.bytes[(y * pixels.width + x) * 4 + 3] > 0 {
                let at = (y * pixels.width + x) * 4
                self[left + x, top + y] = RGB(red: Double(pixels.bytes[at]), green: Double(pixels.bytes[at + 1]), blue: Double(pixels.bytes[at + 2]))
            }
        }
    }

    func look(_ box: LineLook.Box, _ text: String) -> LineLook {
        let rows = box.rows(width: width, height: height)
        let strip = Pixels(width: width, height: rows.count, bytes: Array(bytes[rows.lowerBound * width * 4..<rows.upperBound * width * 4]))!
        return LineLook.measure(strip, firstRow: rows.lowerBound, box: box, text: text)
    }

    /// A box around letters written at this place, as loose as the
    /// recogniser's: `off` moves each edge by that share of the letter size.
    static func box(
        _ letters: Letters, left: Int, baseline: Int, off: (Double, Double, Double, Double) = (0, 0, 0, 0), slope: Double = 0
    ) -> LineLook.Box {
        let size = letters.size, middle = slope * Double(letters.width) / 2
        return LineLook.Box(
            left: Double(left) + off.0 * size, top: Double(baseline) - (0.78 - off.1) * size + middle,
            right: Double(left + letters.width) + off.2 * size, bottom: Double(baseline) + (0.22 + off.3) * size + middle, slope: slope
        )
    }
}

/// Noise that is the same every time: a test should not fail by chance.
private struct Grain: RandomNumberGenerator {
    private var state: UInt64 = 7

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = (state ^ (state >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

final class LineLookTests: XCTestCase {

    private let green = RGB(red: 15, green: 107, blue: 79)
    private let grey = RGB(red: 102, green: 115, blue: 109)
    private let dark = RGB(red: 22, green: 33, blue: 28)

    /// The recogniser's boxes for lines of one size differ by half. What is
    /// measured may not.
    func testTheLettersAreMeasuredAndNotTheBox() {
        for letters in Letters.all.values {
            for off in [(0, 0, 0, 0), (0.05, 0.12, -0.05, 0.08), (-0.08, -0.12, 0.08, -0.08), (-0.06, 0.12, 0.04, -0.06)] {
                var picture = TestPicture(green)
                picture.write(letters, left: 40, baseline: 110, ink: .white)
                let look = picture.look(TestPicture.box(letters, left: 40, baseline: 110, off: off), letters.text)
                let what = "\(letters.name) \(off)"

                XCTAssertEqual(look.fontSize / letters.size, 1.03, accuracy: 0.06, what)
                XCTAssertEqual(look.baseline, 110, accuracy: 0.06 * letters.size, what)
                XCTAssertEqual(look.left, 40, accuracy: 1, what)
                XCTAssertEqual(look.right, Double(40 + letters.width), accuracy: 1, what)
                XCTAssertFalse(look.iconBefore || look.iconAfter, what)
                XCTAssertEqual(look.start, 40 + letters.start, accuracy: 0.06 * letters.size, what)
                XCTAssertEqual(look.weight, letters.weight >= 650 ? .bold : .regular, what)
                XCTAssertEqual(look.ink, .white, what)
                XCTAssertLessThan(look.ground.at(100, 100).distance(to: green), 1, what)
                XCTAssertNil(look.darkness, "\(what) is in focus")
            }
        }
    }

    func testAPaleTextKeepsItsColour() {
        let letters = Letters.all["small"]!
        var picture = TestPicture()
        picture.write(letters, left: 300, baseline: 100, ink: grey)
        XCTAssertEqual(picture.look(TestPicture.box(letters, left: 300, baseline: 100), letters.text).ink, grey)
    }

    /// In the headers of half the apps there are. The most common colour there
    /// is that of the letters.
    func testOnAGradient() {
        let letters = Letters.all["heading"]!
        func paper(_ x: Double, _ y: Double) -> RGB { RGB(red: 255 - x * 0.03, green: 122 - x * 0.1, blue: x * 0.15 + y * 0.05) }
        var picture = TestPicture(ground: paper)
        picture.write(letters, left: 30, baseline: 110, ink: .white)
        let look = picture.look(TestPicture.box(letters, left: 30, baseline: 110, off: (0, 0.1, 0, 0)), letters.text)

        XCTAssertEqual(look.fontSize / letters.size, 1.03, accuracy: 0.06)
        XCTAssertEqual(look.ink, .white)
        for x in [40.0, 400, 850] { XCTAssertLessThan(look.ground.at(x, 90).distance(to: paper(x, 90)), 4) }
    }

    /// A sheet of paper on a table: half a degree off, uneven light, grain. Over
    /// the width of the page, that is a quarter of the height of the letters.
    func testOnAPhoto() {
        let letters = Letters.all["link"]!, slope = 0.012
        var noise = Grain()
        var picture = TestPicture(width: 1100) { x, y in
            let light = 236 - x * 0.02 - y * 0.04 + Double.random(in: -5...5, using: &noise)
            return RGB(red: light, green: light - 4, blue: light - 14)
        }
        let ink = RGB(red: 48, green: 46, blue: 44), second = 60 + letters.width + 14
        picture.write(letters, left: 60, baseline: 90, ink: ink, slope: slope)
        picture.write(letters, left: second, baseline: 90 + Int((slope * Double(second - 60)).rounded()), ink: ink, slope: slope)
        var box = TestPicture.box(letters, left: 60, baseline: 90, slope: slope)
        let drop = slope * Double(second - 60) / 2
        box = .init(left: box.left, top: box.top + drop, right: Double(second + letters.width), bottom: box.bottom + drop, slope: slope)
        let look = picture.look(box, letters.text + " " + letters.text)

        XCTAssertEqual(look.fontSize / letters.size, 1.03, accuracy: 0.08)
        XCTAssertEqual(look.baseline, 90, accuracy: 2, "at the left end of the line")
        XCTAssertEqual(look.baseline(at: 960), 90 + 900 * slope, accuracy: 2)
        XCTAssertEqual(look.weight, .regular)
        XCTAssertLessThan(look.ink.distance(to: ink), 40)
    }

    /// A letter photographed by hand. Blur makes every stroke wide and pale, so
    /// one by one all lines were bold and grey, and no two of them alike.
    func testLettersOutOfFocusKeepTheirWeightAndColour() {
        let black = RGB(red: 43, green: 42, blue: 40), pale = RGB(red: 150, green: 148, blue: 144)
        let lines = [("link", black), ("label", black), ("until", black), ("accent", black), ("step", black), ("hanging", black), ("link", pale)]
        var looks: [LineLook] = []
        for (name, ink) in lines {
            let letters = Letters.all[name]!
            var picture = TestPicture { x, y in RGB(red: 246 - x * 0.01, green: 243 - x * 0.01, blue: 234 - y * 0.02) }
            picture.write(letters, left: 60, baseline: 110, ink: ink, blur: 2.4)
            picture.addGrain(8)
            looks.append(picture.look(TestPicture.box(letters, left: 60, baseline: 110), letters.text))
        }
        XCTAssertFalse(looks.contains { $0.darkness == nil }, "none has an edge to measure")
        XCTAssertEqual(looks[0].weight, .bold, "or there would be nothing to put right")

        LineLook.focus(&looks)
        for ((name, ink), look) in zip(lines, looks) {
            let letters = Letters.all[name]!
            XCTAssertEqual(look.fontSize / letters.size, 1.03, accuracy: 0.12, name)
            XCTAssertEqual(look.weight == .regular, letters.weight < 650, name)
            XCTAssertLessThan(look.ink.distance(to: ink), 120, name)
        }
        for one in looks[0..<4] { for other in looks[0..<4] { XCTAssertTrue(one.isAlike(other)) } }
        XCTAssertFalse(looks[0].isAlike(looks[6]), "grey stays grey")
        XCTAssertFalse(looks[4].isAlike(looks[0]), "a heading stays one")
    }

    /// A fifth larger is another style on a screen, and doubt in a photo.
    func testLinesOutOfFocusNeedNotMatchAsClosely() {
        func line(_ size: Double, _ darkness: Double?) -> LineLook {
            LineLook(left: 0, right: 600, top: 0, bottom: 40, baseline: 36, fontSize: size, darkness: darkness)
        }
        XCTAssertFalse(line(30, nil).isAlike(line(36, nil)))
        XCTAssertTrue(line(30, 0.24).isAlike(line(36, 0.25)))
        XCTAssertFalse(line(30, 0.24).isAlike(line(40, 0.25)))
    }

    func testNothingIsBroughtIntoFocusThatIsSharp() {
        let sharp = LineLook(left: 0, right: 400, top: 0, bottom: 40, baseline: 36, fontSize: 48, stroke: 0.141, ink: grey)
        var looks = [sharp], none: [LineLook] = []
        LineLook.focus(&looks)
        LineLook.focus(&none)
        XCTAssertEqual(looks, [sharp])
    }

    /// Over the length of a line, grain and specks add up, and joined the line
    /// to the next: it came out twice as large.
    func testAPoorPhotoDoesNotJoinALineToTheNext() {
        let letters = Letters.all["heading"]!, pale = RGB(red: 110, green: 108, blue: 104)
        for (grain, dust) in [(24.0, 0.0), (8, 0.006)] {
            var picture = TestPicture(width: 960, height: 330) { _, _ in RGB(red: 236, green: 233, blue: 226) }
            for baseline in [100, 190, 280] { picture.write(letters, left: 60, baseline: baseline, ink: pale, blur: 1.6) }
            picture.addGrain(grain)
            picture.addDust(dust)
            let look = picture.look(TestPicture.box(letters, left: 60, baseline: 190), letters.text)
            let what = "grain \(grain), dust \(dust)"
            XCTAssertEqual(look.fontSize / letters.size, 1.03, accuracy: 0.08, what)
            XCTAssertEqual(look.baseline, 190, accuracy: 4, what)
            XCTAssertEqual(look.roomLeft, 60, accuracy: 10, "\(what): there is still room beside it")
            XCTAssertTrue(look.openLeft && look.openRight, what)
        }
    }

    /// An amount and the label beside it are the same size, comma or not.
    func testACommaDoesNotMakeAnAmountLarger() {
        for name in ["amount", "label"] {
            let letters = Letters.all[name]!
            var picture = TestPicture()
            picture.write(letters, left: 40, baseline: 110)
            let look = picture.look(TestPicture.box(letters, left: 40, baseline: 110), letters.text)
            XCTAssertEqual(look.fontSize / letters.size, 1.03, accuracy: 0.03, name)
            XCTAssertEqual(look.baseline, 110, accuracy: 1.5, name)
        }
    }

    /// By the recogniser's corners "omhoog" hangs down on the right, because its
    /// g does. A screenshot is level, and the letters show it.
    func testALevelLineStaysLevelWhateverItsCornersSay() {
        for letters in Letters.all.values {
            var picture = TestPicture()
            picture.write(letters, left: 40, baseline: 110)
            for lean in [-0.3, -0.1, 0.1, 0.3] {
                var box = TestPicture.box(letters, left: 40, baseline: 110)
                box.slope = lean * letters.size / Double(letters.width)
                // As on a screen with nothing but such words.
                box.page = lean > 0 ? box.slope : 0
                let look = picture.look(box, letters.text)
                let what = "\(letters.name) \(lean)"

                XCTAssertEqual(look.slope, 0, what)
                XCTAssertEqual(look.fontSize / letters.size, 1.03, accuracy: 0.06, what)
                XCTAssertEqual(look.baseline, 110, accuracy: 0.06 * letters.size, what)
            }
        }
    }

    /// On a photo nothing is level, and the corners of a short word are as far
    /// off as ever. The other lines know which way the page lies.
    func testAShortWordOnAPhotoRunsTheWayTheOthersDo() {
        let letters = Letters.all["hanging"]!, slope = 0.05
        var picture = TestPicture()
        picture.write(letters, left: 60, baseline: 100, slope: slope)
        for lean in [-0.25, 0, 0.25] {
            var box = TestPicture.box(letters, left: 60, baseline: 100, slope: slope)
            box.slope += lean * letters.size / Double(letters.width)
            box.page = slope - 0.004
            let look = picture.look(box, letters.text)
            XCTAssertEqual(look.slope, slope, accuracy: 0.006, "\(lean)")
            XCTAssertEqual(look.fontSize / letters.size, 1.03, accuracy: 0.08, "\(lean)")
        }
    }

    /// A page seen from an angle: at the top lines run less steeply than at the
    /// bottom, so neither the corners nor the other lines are quite right. Over
    /// this length a hundredth is ten pixels.
    func testTheSlopeOfALongLineIsFoundFromNearby() {
        let letters = Letters.all["heading"]!, slope = 0.02
        for (corners, others) in [(0.028, 0.012), (0.012, 0.012), (0.0275, 0.0275)] {
            var picture = TestPicture(ground: { x, _ in RGB(red: 240 - x * 0.02, green: 236 - x * 0.02, blue: 225 - x * 0.02) })
            picture.write(letters, left: 40, baseline: 90, ink: dark, slope: slope)
            var box = TestPicture.box(letters, left: 40, baseline: 90, slope: slope)
            box.slope = corners
            box.page = others
            let look = picture.look(box, letters.text)
            XCTAssertEqual(look.slope, slope, accuracy: 0.002, "\(corners)")
            XCTAssertEqual(look.fontSize / letters.size, 1.03, accuracy: 0.06, "\(corners)")
            XCTAssertEqual(look.baseline, 90, accuracy: 3, "\(corners)")
        }
    }

    func testALineWithAnAngleOfItsOwnKeepsIt() {
        let letters = Letters.all["label"]!
        for slope in [-0.12, 0.12] {
            var picture = TestPicture()
            picture.write(letters, left: 60, baseline: 100, slope: slope)
            let look = picture.look(TestPicture.box(letters, left: 60, baseline: 100, slope: slope), letters.text)
            XCTAssertEqual(look.slope, slope, accuracy: 0.008)
            XCTAssertEqual(look.baseline, 100, accuracy: 3, "at the left end")
        }
    }

    func testLongLinesSayWhichWayThePageLies() {
        func box(_ width: Double, _ slope: Double) -> LineLook.Box { .init(left: 0, top: 0, right: width, bottom: 50, slope: slope) }
        var boxes = [box(120, 0.09), box(110, 0.08), box(900, 0.013), box(140, -0.07), box(950, 0.012), box(130, 0.1), box(880, 0.011)]
        LineLook.Box.compare(&boxes)
        XCTAssertEqual(boxes.map(\.page), Array(repeating: 0.012, count: 7))
        XCTAssertEqual(boxes[0].slope, 0.09, "still there, to be tried")

        var none: [LineLook.Box] = []
        LineLook.Box.compare(&none)
        XCTAssertTrue(none.isEmpty)
    }

    /// Drawn in the green of the tick box, the first line of a sentence no
    /// longer looked like the second, and that one stayed in Dutch.
    func testTheTextDoesNotTakeOnTheColourOfItsIcon() {
        // At night, red has nothing in common with blue: seen from one, the
        // other is not there at all.
        let night = RGB(red: 28, green: 28, blue: 30), red = RGB(red: 255, green: 69, blue: 58), blue = RGB(red: 10, green: 132, blue: 255)
        for (name, ground, icon, ink, letter, gap) in [
            ("small", RGB.white, green, dark, "V", 30), ("small", night, red, blue, "V", 30), ("small", night, red, blue, "V", 14),
            ("small", .white, green, dark, "", 30), ("dotted", .white, green, grey, "V", 30),
        ] {
            let letters = Letters.all[name]!
            for isBefore in [true, false] {
                var picture = TestPicture(ground)
                let left = isBefore ? 180 : 60, end = left + letters.width
                let place = isBefore ? left - gap - 80..<left - gap : end + gap..<end + gap + 80
                picture.fill(place, 60..<140, icon)
                picture.write(letters, left: left, baseline: 112, ink: ink)
                var box = TestPicture.box(letters, left: left, baseline: 112)
                if isBefore { box.left = Double(place.lowerBound) } else { box.right = Double(place.upperBound) }
                let text = isBefore ? letter + " " + letters.text : letters.text + " " + letter
                let look = picture.look(box, text.trimmingCharacters(in: .whitespaces))

                let what = "'\(text)' in \(ink)"

                XCTAssertEqual(look.ink, ink, what)
                XCTAssertEqual([look.iconBefore, look.iconAfter], [isBefore && letter != "", !isBefore && letter != ""], what)
                XCTAssertEqual(look.left, Double(left), accuracy: 1, what)
                XCTAssertEqual(look.right, Double(end), accuracy: 1, what)
                XCTAssertEqual(look.fontSize / letters.size, 1.03, accuracy: 0.06, what)
            }
        }
    }

    /// Too close to be told from a letter. But it stands in one place, and the
    /// letters are everywhere.
    func testASolidShapeRightBesideTheTextDoesNotGiveItItsColour() {
        let letters = Letters.all["small"]!
        var picture = TestPicture()
        picture.fill(80..<130, 84..<114, green)
        picture.write(letters, left: 137, baseline: 112, ink: grey)
        var box = TestPicture.box(letters, left: 137, baseline: 112)
        box.left = 80
        XCTAssertEqual(picture.look(box, letters.text).ink, grey)
    }

    /// Most of the box around "Dag" is yellow, and one row of it so much that it
    /// was taken for an underline.
    func testHeavyLettersInATightBoxAreStillTheLetters() {
        let letters = Letters.all["heavy"]!
        let navy = RGB(red: 28, green: 43, blue: 90), yellow = RGB(red: 255, green: 212, blue: 0)
        var picture = TestPicture(navy)
        picture.write(letters, left: 40, baseline: 110, ink: yellow)
        let look = picture.look(.init(left: 41, top: 56, right: 187, bottom: 113), letters.text)
        XCTAssertLessThan(look.ground.at(100, 90).distance(to: navy), 1)
        XCTAssertEqual(look.ink, yellow)
        XCTAssertEqual(look.fontSize / letters.size, 1.03, accuracy: 0.06)
        XCTAssertNil(look.underline)
    }

    /// The recogniser says nothing about a bullet. It is still there to be seen,
    /// in front of the first line of an item and not the second.
    func testABulletOrANumberMarksTheLineItStandsBefore() {
        let letters = Letters.all["label"]!, number = Letters.all["short"]!
        func isMarked(_ prepare: (inout TestPicture) -> Void) -> Bool {
            var picture = TestPicture(height: 260)
            prepare(&picture)
            picture.write(letters, left: 150, baseline: 130)
            return picture.look(TestPicture.box(letters, left: 150, baseline: 130), letters.text).isMarked
        }
        XCTAssertFalse(isMarked { _ in })
        XCTAssertTrue(isMarked { $0.fill(108..<120, 108..<120, .black) }, "a bullet")
        XCTAssertTrue(isMarked { $0.write(number, left: 58, baseline: 130) }, "a number, or a letter")
        XCTAssertTrue(isMarked { $0.fill(58..<118, 82..<142, self.green) }, "a tick box")
        XCTAssertFalse(isMarked { $0.fill(108..<120, 38..<50, .black) }, "that of the line above")
        XCTAssertFalse(isMarked { $0.fill(100..<106, 0..<260, self.grey) }, "a bar beside all lines")
        XCTAssertFalse(isMarked { $0.fill(20..<116, 60..<156, self.green) }, "an icon beside this line and the next")
    }

    func testTheSideOfACardIsNoMark() {
        let letters = Letters.all["label"]!
        var picture = TestPicture(dark)
        picture.fill(100..<800, 40..<170, .white)
        picture.write(letters, left: 136, baseline: 110)
        var box = TestPicture.box(letters, left: 136, baseline: 110)
        box.left = 84
        let look = picture.look(box, letters.text)
        XCTAssertFalse(look.isMarked)
        XCTAssertEqual(look.left, 136, accuracy: 1)
    }

    /// And here what is around the text is not what it stands on.
    func testABadgeIsTheBackgroundOfItsText() {
        let letters = Letters.all["step"]!
        var picture = TestPicture()
        picture.fill(28..<52 + letters.width, 68..<126, green)
        picture.write(letters, left: 40, baseline: 110, ink: .white)
        let look = picture.look(TestPicture.box(letters, left: 40, baseline: 110), letters.text)
        XCTAssertLessThan(look.ground.at(100, 90).distance(to: green), 1)
        XCTAssertEqual(look.ink, .white)
        XCTAssertEqual(look.fontSize / letters.size, 1.03, accuracy: 0.06)
    }

    /// The box that extends your contract by a year has to stay on the screen.
    func testATickBoxIsNotPartOfTheText() {
        let letters = Letters.all["label"]!
        for (isRead, isTicked) in [(true, true), (true, false), (false, true)] {
            var picture = TestPicture()
            picture.fill(60..<132, 60..<132, green)
            if !isTicked { picture.fill(66..<126, 66..<126, .white) }
            picture.write(letters, left: 168, baseline: 110)
            var box = TestPicture.box(letters, left: 168, baseline: 110)
            if isRead { box.left = 58 }
            let look = picture.look(box, isRead ? "V " + letters.text : letters.text)

            XCTAssertEqual(look.iconBefore, isRead)
            XCTAssertEqual(look.left, 168, accuracy: 1)
            XCTAssertEqual(look.fontSize / letters.size, 1.03, accuracy: 0.06, "the tick box is taller than the text")
            XCTAssertFalse(look.openLeft)
        }
    }

    /// As thin as a letter and no taller. Painted over, "not included" becomes
    /// the same as "included".
    func testACheckMarkOrACrossStaysWhetherItWasReadOrNot() {
        let letters = Letters.all["label"]!
        for isCheck in [true, false] {
            for letter in ["V ", "x ", ""] {
                var picture = TestPicture()
                if isCheck {
                    picture.draw((64, 96), (74, 106), green)
                    picture.draw((74, 106), (92, 82), green)
                } else {
                    picture.draw((66, 82), (90, 106), grey)
                    picture.draw((90, 82), (66, 106), grey)
                }
                picture.write(letters, left: 124, baseline: 110)
                var box = TestPicture.box(letters, left: 124, baseline: 110)
                box.left = 60
                let look = picture.look(box, letter + letters.text)
                XCTAssertEqual(look.left, 124, accuracy: 1, letter)
                XCTAssertEqual(look.iconBefore, letter != "")
                XCTAssertTrue(look.isMarked, "where an item of a list begins")
                XCTAssertEqual(look.ink, .black)
            }
        }
    }

    /// "Stap 8" with an icon behind it. That was not read, so the 8 is a word
    /// like any other, and has to be in the English.
    func testANumberIsNotTakenForTheIconBesideIt() {
        let letters = Letters.all["step"]!
        var picture = TestPicture()
        picture.write(letters, left: 40, baseline: 110)
        picture.fill(230..<290, 64..<124, green)
        var box = TestPicture.box(letters, left: 40, baseline: 110)
        box.right = 292
        let look = picture.look(box, letters.text)
        XCTAssertEqual(look.right, Double(40 + letters.width), accuracy: 1)
        XCTAssertFalse(look.iconAfter)
    }

    /// Wider than the word itself, so it cannot say how large the letters are:
    /// a solid one, and a bank card with its stripe.
    func testAWideIconBesideAShortWord() {
        let letters = Letters.all["short"]!
        for isCard in [false, true] {
            var picture = TestPicture()
            picture.fill(50..<150, 60..<132, green)
            if isCard {
                picture.fill(54..<146, 64..<88, .white)
                picture.fill(54..<146, 94..<128, .white)
            }
            picture.write(letters, left: 176, baseline: 110)
            var box = TestPicture.box(letters, left: 176, baseline: 110)
            box.left = 50
            let look = picture.look(box, letters.text)
            XCTAssertEqual(look.left, 176, accuracy: 1, "\(isCard)")
            XCTAssertEqual(look.ink, .black, "\(isCard)")
        }
    }

    /// "Op:", a wide gap, and when. It is no icon, or it would stay in Dutch.
    func testAShortWordFarFromTheRestIsStillAWord() {
        let short = Letters.all["short"]!, letters = Letters.all["accent"]!
        var picture = TestPicture()
        picture.write(short, left: 40, baseline: 110)
        picture.write(letters, left: 40 + short.width + 60, baseline: 110)
        var box = TestPicture.box(letters, left: 40 + short.width + 60, baseline: 110)
        box.left = 38
        let look = picture.look(box, short.text + " " + letters.text)
        XCTAssertEqual(look.left, 40, accuracy: 1)
        XCTAssertFalse(look.iconBefore)
    }

    /// In a letter with straight margins on both sides, every word stands far
    /// from the next.
    func testNothingIsAnIconWhereAllGapsAreWide() {
        let short = Letters.all["short"]!, letters = Letters.all["accent"]!
        var picture = TestPicture()
        var left = 40
        for word in [short, letters, letters] {
            picture.write(word, left: left, baseline: 110)
            left += word.width + 40
        }
        var box = TestPicture.box(letters, left: 40, baseline: 110)
        box.right = Double(left - 38)
        let look = picture.look(box, "1a. " + letters.text + " " + letters.text)
        XCTAssertEqual(look.left, 40, accuracy: 1)
        let marked = picture.look(box, "1). " + letters.text + " " + letters.text)
        XCTAssertEqual(marked.left, 40, accuracy: 1)
    }

    func testAnArrowBehindTheTextIsNotPartOfIt() {
        let letters = Letters.all["label"]!
        var picture = TestPicture()
        picture.write(letters, left: 40, baseline: 110)
        for step in 0..<14 { picture.fill(420 + step..<424 + step, 80 + step..<81 + step, grey); picture.fill(420 + step..<424 + step, 107 - step..<108 - step, grey) }
        var box = TestPicture.box(letters, left: 40, baseline: 110)
        box.right = 442
        let look = picture.look(box, letters.text + " >")
        XCTAssertTrue(look.iconAfter)
        XCTAssertEqual(look.right, Double(40 + letters.width), accuracy: 1)
    }

    func testAnUnderlineBelongsToItsTextAndABorderDoesNot() {
        let letters = Letters.all["link"]!
        for isBorder in [false, true] {
            var picture = TestPicture()
            picture.write(letters, left: 40, baseline: 110)
            picture.fill(isBorder ? 0..<900 : 40..<40 + letters.width, isBorder ? 126..<129 : 113..<116, .black)
            let look = picture.look(TestPicture.box(letters, left: 40, baseline: 110), letters.text)

            XCTAssertEqual(look.fontSize / letters.size, 1.03, accuracy: 0.08)
            if isBorder {
                XCTAssertNil(look.underline)
            } else {
                XCTAssertEqual(look.underline?.below ?? 0, 3, accuracy: 1.5)
                XCTAssertEqual(look.underline?.thickness ?? 0, 3, accuracy: 1)
            }
        }
    }

    func testRoomIsMeasuredToWhateverIsThere() {
        let letters = Letters.all["button"]!
        var picture = TestPicture()
        picture.fill(100..<700, 40..<160, green)
        picture.write(letters, left: 300, baseline: 115, ink: .white)
        let inButton = picture.look(TestPicture.box(letters, left: 300, baseline: 115), letters.text)
        XCTAssertEqual(inButton.roomLeft, 200, accuracy: 4)
        XCTAssertEqual(inButton.roomRight, Double(400 - letters.width), accuracy: 4)
        XCTAssertFalse(inButton.openLeft || inButton.openRight)

        var bare = TestPicture()
        bare.write(letters, left: 300, baseline: 115)
        let onScreen = bare.look(TestPicture.box(letters, left: 300, baseline: 115), letters.text)
        XCTAssertEqual(onScreen.roomLeft, 299, accuracy: 4)
        XCTAssertTrue(onScreen.openLeft && onScreen.openRight)
    }

    /// A picture can be anything. A flaw in the drawing is a pity; stopping is
    /// the end of the app, on top of someone else's.
    func testNonsenseIsSurvived() {
        let texts = ["", " ", ",", "i", "€ 12,50", "1.", "U", "één", "😀 Hoi", "V Ja, verleng", "||||", "Uw termijnbedrag gaat omhoog", "漢字", "•"]
        var dice = Grain()
        func any(_ from: Double, _ to: Double) -> Double { Double.random(in: from...to, using: &dice) }
        for round in 0..<220 {
            let one = RGB(red: any(0, 255), green: any(0, 255), blue: any(0, 255)), other = RGB(red: any(0, 255), green: any(0, 255), blue: any(0, 255))
            let step = any(1, 20), width = Int(any(1, 160)), height = Int(any(1, 90))
            let picture = TestPicture(width: width, height: height) { x, y in
                switch round % 5 {
                case 0: return one
                case 1: return any(0, 20) < step ? one : other
                case 2: return Int(x / step) % 2 == 0 ? one : other
                case 3: return Int(y / step) % 2 == 0 ? one : other
                default: return Int(x / step + y / step) % 3 == 0 ? one : other
                }
            }
            var boxes = (0..<4).map { _ -> LineLook.Box in
                let left = any(-40, Double(width) + 40), top = any(-40, Double(height) + 40)
                return .init(left: left, top: top, right: left + any(-5, 200), bottom: top + any(-5, 80), slope: any(-0.35, 0.35))
            }
            LineLook.Box.compare(&boxes)
            let lines = boxes.compactMap { box -> (LineLook, String)? in
                guard !box.rows(width: width, height: height).isEmpty else { return nil }
                let text = texts[Int(any(0, Double(texts.count) - 0.01))]
                return (picture.look(box, text), text)
            }
            var looks = lines.map(\.0)
            LineLook.focus(&looks)
            for look in looks { XCTAssertTrue(look.fontSize > 0 && look.fontSize < 400 && look.baseline.isFinite && look.stroke.isFinite) }

            let blocks = zip(looks, lines).enumerated().map { id, line in
                TextBlock(id: id, text: line.1.1, box: line.0.box(width: Double(width), height: Double(height)), look: line.0)
            }
            let runs = OverlayLayout.plan(BlockGrouping.group(blocks).map {
                .init(id: $0.id, source: $0.text, english: "Your monthly payment", lines: $0.lines.compactMap(\.look))
            }, width: Double(width)) { text, size, _ in Double(text.count) * size / 2 }
            for patch in runs.flatMap(\.patches) { _ = patch.painted() }
        }
    }

    /// Nothing there, a box half off the picture, a box of nothing: something
    /// usable comes back for each.
    func testWhatCannotBeMeasuredIsGuessed() {
        let picture = TestPicture(green)
        for box in [
            LineLook.Box(left: 40, top: 60, right: 400, bottom: 110),
            LineLook.Box(left: -30, top: -20, right: 60, bottom: 15),
            LineLook.Box(left: 850, top: 180, right: 1400, bottom: 260),
            LineLook.Box(left: 100, top: 100, right: 101, bottom: 101),
        ] {
            let look = picture.look(box, "Akkoord")
            XCTAssertTrue(look.fontSize > 0 && look.fontSize < 200, "\(box)")
            XCTAssertTrue(look.baseline.isFinite && look.left.isFinite)
        }
        let guessed = picture.look(LineLook.Box(left: 40, top: 60, right: 400, bottom: 110), "Akkoord")
        XCTAssertEqual(guessed.fontSize, 50 / 0.86, accuracy: 1)
        XCTAssertEqual(guessed.ink, .white, "readable on what it stands on")
    }
}
