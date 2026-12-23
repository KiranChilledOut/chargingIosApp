import Foundation

/// A piece of a picture as plain pixels, four bytes each: red, green, blue and
/// opacity. Rows from the top.
public struct Pixels: Sendable {
    public let width: Int
    public let height: Int
    public let bytes: [UInt8]

    public init?(width: Int, height: Int, bytes: [UInt8]) {
        guard width > 0, height > 0, bytes.count == width * height * 4 else { return nil }
        self.width = width
        self.height = height
        self.bytes = bytes
    }
}

/// A colour, each part from 0 to 255.
public struct RGB: Codable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public static let black = RGB(red: 0, green: 0, blue: 0)
    public static let white = RGB(red: 255, green: 255, blue: 255)

    /// How far apart two colours are: 0 for the same, 765 for black and white.
    public func distance(to other: RGB) -> Double {
        abs(red - other.red) + abs(green - other.green) + abs(blue - other.blue)
    }

    /// Black or white, whichever can be read on this.
    public var readable: RGB {
        0.2126 * red + 0.7152 * green + 0.0722 * blue > 140 ? .black : .white
    }
}

/// What a text stands on: one colour in most apps, a gradient in some headers,
/// a shadow across a sheet of paper. A colour that changes evenly covers all
/// three.
public struct Ground: Codable, Hashable, Sendable {
    /// The colour at (x, y), and how much it changes with every pixel to the
    /// right and down.
    public var colour: RGB
    public var x: Double
    public var y: Double
    public var across: RGB
    public var down: RGB

    public init(_ colour: RGB, x: Double = 0, y: Double = 0, across: RGB = .black, down: RGB = .black) {
        self.colour = colour
        self.x = x
        self.y = y
        self.across = across
        self.down = down
    }

    public func at(_ x: Double, _ y: Double) -> RGB {
        let right = x - self.x, below = y - self.y
        func part(_ value: Double, _ across: Double, _ down: Double) -> Double {
            min(max(value + across * right + down * below, 0), 255)
        }
        return RGB(
            red: part(colour.red, across.red, down.red),
            green: part(colour.green, across.green, down.green),
            blue: part(colour.blue, across.blue, down.blue)
        )
    }
}

/// What one line of text looks like, measured from its letters.
///
/// The recogniser says what a line reads and roughly where it is. Its boxes
/// start below the tops of the letters as easily as above them, and two lines
/// of the same size come back with different heights. English drawn from the
/// boxes alone is a size too small here and a size too large there, black
/// where the Dutch was green, with the dots of the old i's still standing
/// above it. The letters themselves are exact, so they are what is measured.
///
/// All positions are in pixels of the picture. A line on a photo is rarely
/// level: heights are those at its left end, and `slope` says how much lower
/// it gets with every pixel to the right.
public struct LineLook: Codable, Hashable, Sendable {
    /// The edges of the ink.
    public var left: Double
    public var right: Double
    public var top: Double
    public var bottom: Double
    /// Where the pen was put down: left of the ink by the bit of white that
    /// belongs to the first letter, more for an H than for a V.
    public var start: Double
    /// What the letters stand on.
    public var baseline: Double
    public var slope: Double
    public var fontSize: Double
    /// How wide the upright strokes are, as a share of the letter size.
    public var stroke: Double
    public var ink: RGB
    public var ground: Ground
    /// Of letters out of focus, how dark they are on the whole, from 0 for the
    /// paper to 1 for black. Their strokes have no edges to measure, so `focus`
    /// works out the weight and the colour from this. Nil for sharp ones.
    public var darkness: Double?
    /// Of a line under the text: how far below the baseline it starts, and how
    /// thick it is.
    public var underline: Underline?
    /// How far the background goes on undisturbed to either side.
    public var roomLeft: Double
    public var roomRight: Double
    /// Whether that room ends at the edge of the picture rather than at
    /// something in it, such as the side of a button.
    public var openLeft: Bool
    public var openRight: Bool
    /// Whether the first or last word is really an icon: a tick box read as
    /// "V", an arrow as ">". It is not within the edges above, read or not, so
    /// that it stays on the screen.
    public var iconBefore: Bool
    public var iconAfter: Bool
    /// Whether there is something small in front of this line and no other: a
    /// bullet, a number, a check mark. In a list, that is where the next item
    /// begins. The recogniser may have read it, had it in its box, or missed it.
    public var isMarked: Bool

    public struct Underline: Codable, Hashable, Sendable {
        public var below: Double
        public var thickness: Double

        public init(below: Double, thickness: Double) {
            self.below = below
            self.thickness = thickness
        }
    }

    public init(
        left: Double, right: Double, top: Double, bottom: Double, start: Double? = nil,
        baseline: Double, slope: Double = 0, fontSize: Double, stroke: Double = 0.088,
        ink: RGB = .black, ground: Ground = Ground(.white), darkness: Double? = nil, underline: Underline? = nil,
        roomLeft: Double = 0, roomRight: Double = 0, openLeft: Bool = false, openRight: Bool = false,
        iconBefore: Bool = false, iconAfter: Bool = false, isMarked: Bool = false
    ) {
        self.left = left
        self.right = right
        self.top = top
        self.bottom = bottom
        self.start = start ?? left
        self.baseline = baseline
        self.slope = slope
        self.fontSize = fontSize
        self.stroke = stroke
        self.ink = ink
        self.ground = ground
        self.darkness = darkness
        self.underline = underline
        self.roomLeft = roomLeft
        self.roomRight = roomRight
        self.openLeft = openLeft
        self.openRight = openRight
        self.iconBefore = iconBefore
        self.iconAfter = iconAfter
        self.isMarked = isMarked
    }

    public var midX: Double { (left + right) / 2 }

    /// The height of the baseline further along the line.
    public func baseline(at x: Double) -> Double { baseline + slope * (x - left) }

    /// Where the line is, as a share of a picture this large: from the first
    /// letter to the last, and as high as letters of this size get, whichever
    /// it has. The recogniser's own box can have a tick box in it, which makes
    /// it half as high again as the next line of the same sentence.
    public func box(width: Double, height: Double) -> BoundingBox {
        let middle = baseline(at: midX)
        return BoundingBox(
            x: left / width, y: (middle - 0.76 * fontSize) / height,
            width: (right - left) / width, height: 0.98 * fontSize / height
        )
    }

    public enum Weight: Hashable, Sendable { case regular, semibold, bold }

    public var weight: Weight { Self.weight(ofStroke: stroke) }

    /// Measured over the fonts apps use: regular letters have strokes of 0.08
    /// to 0.09 of their size, medium up to 0.11, semibold about 0.12, bold 0.14.
    static func weight(ofStroke stroke: Double) -> Weight {
        stroke < 0.114 ? .regular : stroke < 0.133 ? .semibold : .bold
    }

    /// Whether two lines are set in the same style, so that they can be parts
    /// of one sentence. A title and the small grey line below it are not. Out of
    /// focus, there is more doubt about where a letter ends.
    public func isAlike(_ other: LineLook) -> Bool {
        max(fontSize, other.fontSize) <= (darkness == nil && other.darkness == nil ? 1.17 : 1.25) * min(fontSize, other.fontSize)
            && abs(stroke - other.stroke) < 0.024
            && ink.distance(to: other.ink) < 90
    }
}

// MARK: - Out of focus

extension LineLook {

    /// The weight and colour of letters that are out of focus, as in most
    /// photos taken by hand.
    ///
    /// Blur makes a stroke wider and paler. One by one, the lines of such a
    /// letter come out bold and grey, each a little differently, and then they
    /// are not even taken for one paragraph. What blur leaves alone is how much
    /// ink there is. So the lines are compared: most of a page is ordinary
    /// text, and what has half as much ink again is bold.
    public static func focus(_ looks: inout [LineLook]) {
        let soft = looks.indices.filter { looks[$0].darkness != nil }.sorted { looks[$0].darkness! < looks[$1].darkness! }
        func length(_ index: Int) -> Double { (looks[index].right - looks[index].left) / looks[index].fontSize }
        let half = soft.reduce(0) { $0 + length($1) } / 2
        var sum = 0.0
        guard let middle = soft.first(where: { sum += length($0); return sum >= half }) else { return }
        // Black letters of ordinary weight cover a third of the space between
        // the baseline and the top of an x. More is a page with only a heading.
        let ordinary = min(looks[middle].darkness!, 0.33)

        for index in soft {
            var look = looks[index]
            let share = look.darkness! / ordinary
            look.stroke = min(max(0.088 + (share - 1) * 0.11, 0.07), 0.16)

            // Paler than that is grey, and stays so.
            let contrast = min(ordinary / 0.33, 0.9) * min(share < 0.8 ? share : 1, 1)
            let paper = look.ground.at(look.midX, look.baseline(at: look.midX))
            let along = contrast * look.furthest(from: paper) / max(look.ink.distance(to: paper), 1)
            func part(_ ink: Double, _ paper: Double) -> Double { min(max(paper + (ink - paper) * along, 0), 255) }
            look.ink = RGB(red: part(look.ink.red, paper.red), green: part(look.ink.green, paper.green), blue: part(look.ink.blue, paper.blue))
            looks[index] = look
        }
    }

    /// How far black, or white on something dark, is from the paper.
    func furthest(from paper: RGB) -> Double {
        let isDark = ink.red + ink.green + ink.blue < paper.red + paper.green + paper.blue
        return max(paper.distance(to: isDark ? .black : .white), 1)
    }
}

// MARK: - Measuring

extension LineLook {

    /// Where the recogniser saw a line, in pixels of the picture. The heights
    /// are those in the middle of the line.
    public struct Box: Hashable, Sendable {
        public var left: Double
        public var top: Double
        public var right: Double
        public var bottom: Double
        /// Which way the line runs by its corners, and which way most lines on
        /// the picture run. Neither has to be right: the letters decide.
        public var slope: Double
        public var page = 0.0

        public init(left: Double, top: Double, right: Double, bottom: Double, slope: Double = 0) {
            self.left = left
            self.top = top
            self.right = right
            self.bottom = bottom
            self.slope = slope
        }

        public var height: Double { bottom - top }
        var midX: Double { (left + right) / 2 }

        /// The rows worth looking at in a picture of this size: the line, and
        /// enough around it to find letters that stick out and to see where
        /// the next line begins.
        public func rows(width: Int, height: Int) -> Range<Int> {
            let drift = max(abs(slope), abs(page)) * max(midX, Double(width) - midX)
            let margin = self.height * 0.5 + drift
            let first = min(max(0, Int((top - margin).rounded(.down))), height)
            let last = min(height, Int((bottom + margin).rounded(.up)))
            return first..<max(first, last)
        }

        /// Tells each line which way most of them run. A long one counts for
        /// more: its corners are no further off than those of a single word.
        public static func compare(_ boxes: inout [Box]) {
            let ranked = boxes.map { (slope: $0.slope, weight: pow(($0.right - $0.left) / max($0.height, 1), 2)) }
                .sorted { $0.slope < $1.slope }
            let half = ranked.reduce(0) { $0 + $1.weight } / 2
            var sum = 0.0
            let page = ranked.first { sum += $0.weight; return sum >= half }?.slope ?? 0
            for index in boxes.indices { boxes[index].page = page }
        }
    }

    /// - Parameters:
    ///   - strip: the rows around the line (`Box.rows`), over the full width of
    ///     the picture.
    ///   - firstRow: which row of the picture the strip starts at.
    ///   - text: what the line says. Whether it has letters that rise or hang
    ///     decides how its height translates into a size.
    public static func measure(_ strip: Pixels, firstRow: Int, box: Box, text: String) -> LineLook {
        strip.bytes.withUnsafeBufferPointer { bytes in
            let first = Double(firstRow)
            var box = box
            box.top -= first
            box.bottom -= first
            let measuring = Measuring(
                bytes: bytes, width: strip.width, height: strip.height, box: box, slope: 0, text: text
            )
            var look = measuring.run()
            look.top += first
            look.bottom += first
            look.baseline += first
            look.ground.y += first
            return look
        }
    }

    /// From the box alone, for a picture too faint or too busy to find letters
    /// in.
    static func guess(box: Box, text: String, ground: Ground) -> LineLook {
        let reach = Reach(of: text)
        let size = max(box.height, 1) / (reach.up + reach.down + 0.12)
        let drop = box.page * (box.left - box.midX)
        return LineLook(
            left: box.left, right: box.right, top: box.top + drop, bottom: box.bottom + drop,
            baseline: box.bottom - (reach.down + 0.06) * size + drop, slope: box.page, fontSize: size,
            ink: ground.at(box.midX, (box.top + box.bottom) / 2).readable, ground: ground
        )
    }
}

/// How far a line's letters go above and below the baseline, as a share of the
/// letter size. "Akkoord" and "aangepast" are set in the same size and are not
/// the same height.
struct Reach {
    /// Small letters, with the bit that round ones stick out at either end.
    var up = 0.555
    var down = 0.0
    /// Whether nothing but the dots of i's and j's stands out above, as in
    /// "nieuw". They are not attached to anything.
    var isDotted = false
    /// Whether nothing but commas hangs down, as in "€ 148,00". They are small,
    /// and in one font twice as long as in another.
    var isOnlyCommas = false

    init(of text: String) {
        for written in text {
            let (character, hasAccent) = Self.letter(written)
            if hasAccent { up = max(up, character.isUppercase ? 0.95 : 0.75) }
            switch character {
            case "b", "d", "f", "h", "k", "l", "ß", "(", ")", "[", "]", "{", "}", "|", "/", "\\": up = max(up, 0.74)
            case "t": up = max(up, 0.65)
            case "i", "j": isDotted = true
            case "%", "€", "$", "£", "&", "?", "!", "'", "\"", "‘", "’", "“", "”": up = max(up, 0.72)
            default: if character.isUppercase || character.isNumber { up = max(up, 0.72) }
            }
            switch character {
            case "g", "j", "p", "q", "y": down = max(down, 0.21)
            case "(", ")", "[", "]", "{", "}", "|", "Q": down = max(down, 0.16)
            case ",", ";": isOnlyCommas = true
            default: break
            }
        }
        isDotted = isDotted && up < 0.72
        if isDotted { up = 0.72 }
        isOnlyCommas = isOnlyCommas && down == 0
        if isOnlyCommas { down = 0.155 }
    }

    /// The letter under an accent, and whether there is one: é, ï, ó.
    private static func letter(_ written: Character) -> (Character, hasAccent: Bool) {
        guard !written.isASCII else { return (written, false) }
        let parts = String(written).decomposedStringWithCanonicalMapping.unicodeScalars
        guard parts.count > 1, let first = parts.first else { return (written, false) }
        return (Character(first), true)
    }

    /// About how long a word is, as a share of the letter size.
    static func length(of word: Substring) -> Double {
        word.reduce(0) { $0 + ("iljtfr1.,:;'!|()[]-".contains($1) ? 0.32 : "mwMW@%".contains($1) ? 0.86 : $1.isUppercase ? 0.68 : 0.56) }
    }

    /// The white in front of a letter: most before an upright stroke, less
    /// before a round one, next to none before a slanted one.
    static func bearing(of written: Character?) -> Double {
        guard let written else { return 0 }
        let letter = letter(written).0
        if "BDEFHIKLMNPRUbhiklmnpru".contains(letter) { return 0.08 }
        if "CGOQcdegoqs€".contains(letter) { return 0.05 }
        return letter == "j" ? -0.02 : 0.02
    }
}

/// One line being measured.
///
/// Rows here follow the line: the same row is lower on the right when the line
/// slopes down, so that everything below can pretend it is level. They are
/// counted at the middle of the box.
private struct Measuring {
    let bytes: UnsafeBufferPointer<UInt8>
    let width: Int
    let height: Int
    let box: LineLook.Box
    let slope: Double
    let text: String
    /// How many rows lower each column is than the middle.
    let drift: [Int]

    init(bytes: UnsafeBufferPointer<UInt8>, width: Int, height: Int, box: LineLook.Box, slope: Double, text: String) {
        self.bytes = bytes
        self.width = width
        self.height = height
        self.box = box
        self.slope = slope
        self.text = text
        let middle = box.midX
        drift = (0..<width).map { slope == 0 ? 0 : Int((slope * (Double($0) - middle)).rounded()) }
    }

    func run() -> LineLook {
        let x = clamp(box.left, width)..<max(clamp(box.left, width), clamp(box.right.rounded(.up), width))
        let y = clamp(box.top, height)..<max(clamp(box.top, height), clamp(box.bottom.rounded(.up), height))
        guard x.count >= 4, y.count >= 6 else { return .guess(box: box, text: text, ground: Ground(.white)) }

        let paper = paper(x, y)
        func guess() -> LineLook { .guess(box: box, text: text, ground: paper.ground) }
        guard var ink = ink(on: paper, x, y) else { return guess() }
        var coverage = Coverage(self, paper, ink)
        if slope == 0 {
            let slope = slope(of: coverage, x, y)
            if slope != 0 {
                return Measuring(bytes: bytes, width: width, height: height, box: box, slope: slope, text: text).run()
            }
        }
        let words = withoutIcons(coverage, x, y)
        if words.columns != x, let own = self.ink(on: paper, words.columns, y), own.distance(to: ink) > 24 {
            // There was more of the icon than of the letters.
            ink = own
            coverage = Coverage(self, paper, ink)
        }
        let reach = Reach(of: text)
        guard let found = rows(of: coverage, words.columns, y, isDotted: reach.isDotted) else { return guess() }
        let rows = found.letters
        guard let columns = columns(of: coverage, rows, words.columns) else { return guess() }

        var size = Double(rows.count) / (reach.up + reach.down)
        var baseline = Double(rows.lowerBound) + reach.up * size
        let strokes = strokes(of: coverage, size: size, baseline: baseline, columns)
        // Sharp letters change from paper to ink within a pixel, and in a photo
        // that is good enough within two.
        let isSoft = strokes.softness > 3
        if isSoft {
            // Blur has made the letters longer at both ends.
            let added = min(0.8 * blur(of: coverage, size: size, baseline: baseline, columns), 0.2 * Double(rows.count))
            size = (Double(rows.count) - 2 * added) / (reach.up + reach.down)
            baseline = Double(rows.lowerBound) + added + reach.up * size
        }
        if reach.isOnlyCommas {
            // Up to where the letters end, then, and not the commas.
            let foot = fall(below: 0.4, of: coverage, size: size, baseline: baseline, columns)
            let high = foot - (baseline - reach.up * size)
            if abs(high / (reach.up * size) - 1) < 0.12 { (size, baseline) = (high / reach.up, foot) }
        }
        let clear = isSoft ? 1 + Int(0.08 * size) : 1
        let left = room(coverage, from: columns.lowerBound - 1 - clear, by: -1, rows)
        let right = room(coverage, from: columns.upperBound + clear, by: 1, rows)
        let drop = slope * (Double(columns.lowerBound) - box.midX)
        let first = words.before ? text.split(separator: " ").dropFirst().first?.first : text.first

        var look = LineLook(
            left: Double(columns.lowerBound), right: Double(columns.upperBound),
            top: Double(rows.lowerBound) + drop, bottom: Double(rows.upperBound) + drop,
            start: Double(columns.lowerBound) - Reach.bearing(of: first) * size,
            baseline: baseline + drop, slope: slope, fontSize: size,
            stroke: strokes.width / size, ink: ink, ground: paper.ground,
            underline: found.rule.map { .init(below: Double($0.lowerBound) - baseline, thickness: Double($0.count)) },
            roomLeft: Double(left.columns), roomRight: Double(right.columns), openLeft: left.isOpen, openRight: right.isOpen,
            iconBefore: words.before, iconAfter: words.after,
            isMarked: words.isMarked || !left.isOpen && Double(left.columns) < 1.6 * size
                && isMark(coverage, endingAt: columns.lowerBound - 1 - clear - left.columns, size: size, baseline: baseline)
        )
        if isSoft {
            let paper = paper.ground.at(look.midX, look.baseline(at: look.midX))
            look.darkness = strokes.density * ink.distance(to: paper) / look.furthest(from: paper)
        }
        return look
    }

    private func clamp(_ value: Double, _ limit: Int) -> Int { min(max(Int(value), 0), limit) }

    func pixel(_ x: Int, _ y: Int) -> RGB {
        let at = (min(max(y + drift[x], 0), height - 1) * width + x) * 4
        return RGB(red: Double(bytes[at]), green: Double(bytes[at + 1]), blue: Double(bytes[at + 2]))
    }

    // MARK: Slope

    /// Which way the line runs.
    ///
    /// The recogniser puts the corners of a box around the outermost letters,
    /// so a word that ends in a g hangs down on that side: "omhoog", on a
    /// screen where everything is level, by three and a half degrees. The
    /// letters know better. Along the line they are written on, they all stand
    /// on one row, and that is a sharp edge; along any other it is smeared out.
    private func slope(of coverage: Coverage, _ x: Range<Int>, _ y: Range<Int>) -> Double {
        let length = Double(x.count), margin = y.count * 3 / 10
        let rows = max(0, y.lowerBound - margin)..<min(height, y.upperBound + margin)
        func sharpness(_ slope: Double) -> Double { coverage.sharpness(along: slope, from: box.midX, x, rows) }

        // Level, as on any screenshot, unless another way is clearly better.
        let suggested = [box.page, box.slope].filter { abs($0) * length > 1.5 }
        guard !suggested.isEmpty else { return 0 }
        var best = 0.0, sharpest = 1.15 * sharpness(0)
        for slope in suggested {
            let sharp = sharpness(slope)
            if sharp > sharpest { (best, sharpest) = (slope, sharp) }
        }
        guard best != 0 else { return 0 }

        // On a photo, then. The corners are near, and from there it is found.
        var step = 0.08 * Double(y.count) / length
        while step * length > 1 {
            let sides = [best - step, best + step].map { (slope: $0, sharp: sharpness($0)) }
            if let better = sides.max(by: { $0.sharp < $1.sharp }), better.sharp > sharpest {
                (best, sharpest) = better
            } else {
                step /= 2
            }
        }
        return best
    }

    // MARK: Paper

    struct Paper {
        var ground: Ground
        /// How much it varies by itself: nothing in an app, some on a photo.
        var grain: Double
    }

    private struct Sample {
        var x: Double
        var y: Double
        var colour: RGB
    }

    /// The background. That is what is above and below the letters, if it also
    /// goes on between them. A badge can be so tight that it does not; then it
    /// is that or the most common colour in the box, whichever explains more of
    /// it. Not simply the most common one: in a tight box, heavy letters are.
    private func paper(_ x: Range<Int>, _ y: Range<Int>) -> Paper {
        let near = max(1, Int(Double(y.count) * 0.06))
        let far = max(near + 2, Int(Double(y.count) * 0.28))
        let above = max(0, y.lowerBound - far)..<max(0, y.lowerBound - near)
        let below = min(height, y.upperBound + near)..<min(height, y.upperBound + far)

        func samples(_ rows: [Int]) -> [Sample] {
            let step = max(1, x.count * rows.count / 1_500)
            return stride(from: 0, to: x.count * rows.count, by: step).map { place in
                let column = x.lowerBound + place % x.count, row = rows[place / x.count]
                return Sample(x: Double(column), y: Double(row + drift[column]), colour: pixel(column, row))
            }
        }
        let within = samples(Array(y))
        let around = samples(Array(above) + Array(below))

        func isPaper(_ sample: Sample, _ paper: Paper) -> Bool {
            sample.colour.distance(to: paper.ground.at(sample.x, sample.y)) < max(36, 4 * paper.grain)
        }
        func share(_ paper: Paper) -> Double { Double(within.filter { isPaper($0, paper) }.count) / Double(within.count) }

        /// Whether there are gaps between the letters that are nothing but this,
        /// from above the line to below it.
        func runsThrough(_ paper: Paper) -> Bool {
            let rows = above.lowerBound..<max(above.lowerBound + 1, below.upperBound)
            let edge = x.count / 10, step = max(1, x.count / 240)
            var gaps = 0
            for column in stride(from: x.lowerBound + edge, to: x.upperBound - edge, by: step) {
                var others = 0
                for row in stride(from: rows.lowerBound, to: rows.upperBound, by: max(1, rows.count / 24)) {
                    let sample = Sample(x: Double(column), y: Double(row + drift[column]), colour: pixel(column, row))
                    if !isPaper(sample, paper) { others += 1 }
                    if others > 2 { break }
                }
                if others <= 2 { gaps += 1 }
                if gaps > 1 { return true }
            }
            return false
        }

        let outer = around.count > 20 ? fit(around, from: median(around)) : nil
        if let outer, runsThrough(outer) { return outer }
        var tally = Tally()
        within.forEach { tally.add($0.colour, 1) }
        let choices = [outer, tally.most.flatMap { fit(within, from: $0) }].compactMap { $0 }
        return choices.max { share($0) < share($1) } ?? Paper(ground: Ground(tally.most ?? .white), grain: 0)
    }

    private func median(_ samples: [Sample]) -> RGB {
        func middle(_ part: (RGB) -> Double) -> Double { samples.map { part($0.colour) }.sorted()[samples.count / 2] }
        return RGB(red: middle(\.red), green: middle(\.green), blue: middle(\.blue))
    }

    /// The even colour closest to these samples, starting from a first guess
    /// and leaving out what is nothing like it.
    private func fit(_ samples: [Sample], from start: RGB) -> Paper? {
        let x = samples.map(\.x).reduce(0, +) / Double(samples.count)
        let y = samples.map(\.y).reduce(0, +) / Double(samples.count)
        var ground = Ground(start, x: x, y: y)
        for reach in [96.0, 48, 30] {
            let alike = samples.filter { $0.colour.distance(to: ground.at($0.x, $0.y)) < reach }
            guard alike.count >= 12, alike.count * 5 >= samples.count else { return nil }
            var fit = PlaneFit()
            alike.forEach { fit.add($0.x - x, $0.y - y, $0.colour) }
            ground = fit.ground(x: x, y: y)
        }
        // Not of those alike, which are the ones with little grain. Of all of
        // them, the third nearest to the paper is paper, and half as far off as
        // paper is on average.
        let off = samples.map { $0.colour.distance(to: ground.at($0.x, $0.y)) }.sorted()
        return Paper(ground: ground, grain: 2 * off[off.count * 3 / 10])
    }

    /// Least squares for a colour that changes evenly across and down.
    private struct PlaneFit {
        private var count = 0.0, x = 0.0, y = 0.0, xx = 0.0, xy = 0.0, yy = 0.0
        private var sums = [[Double]](repeating: [0, 0, 0], count: 3)

        mutating func add(_ right: Double, _ below: Double, _ colour: RGB) {
            count += 1
            x += right
            y += below
            xx += right * right
            xy += right * below
            yy += below * below
            for (part, value) in [colour.red, colour.green, colour.blue].enumerated() {
                sums[part][0] += value
                sums[part][1] += value * right
                sums[part][2] += value * below
            }
        }

        func ground(x originX: Double, y originY: Double) -> Ground {
            let a = xx - x * x / count, b = xy - x * y / count, d = yy - y * y / count
            let area = a * d - b * b
            let parts = sums.map { sum -> (Double, Double, Double) in
                guard area > 1e-6 * max(a * d, 1) else { return (sum[0] / count, 0, 0) }
                let p = sum[1] - x * sum[0] / count, q = sum[2] - y * sum[0] / count
                let across = (p * d - q * b) / area, down = (q * a - p * b) / area
                return ((sum[0] - across * x - down * y) / count, across, down)
            }
            func colour(_ part: ((Double, Double, Double)) -> Double) -> RGB {
                RGB(red: part(parts[0]), green: part(parts[1]), blue: part(parts[2]))
            }
            return Ground(colour { $0.0 }, x: originX, y: originY, across: colour { $0.1 }, down: colour { $0.2 })
        }
    }

    // MARK: Ink

    /// The colour there is most of among what is not background, counting more
    /// the further it is from it. The soft edges of letters are many, but
    /// every one of them is a different mixture.
    ///
    /// Not simply by the pixel: a tick box in front of the words is solid, and
    /// has more of them than a line of thin letters. But it stands in one
    /// place, and letters are everywhere. So a column counts for no more than
    /// a stroke through it would.
    ///
    /// On a photo the letters are blurred and most of that is still soft edge.
    /// So from what goes the same way, the far end is taken.
    private func ink(on paper: Paper, _ x: Range<Int>, _ y: Range<Int>) -> RGB? {
        let step = max(1, Int((Double(x.count * y.count) / 6_000).squareRoot()))
        let least = max(48, 5 * paper.grain)
        let stroke = max(1, y.count / 8 / step)
        var tally = Tally()
        var found: [(colour: RGB, distance: Double)] = []
        for column in stride(from: x.lowerBound, to: x.upperBound, by: step) {
            for row in stride(from: y.lowerBound, to: y.upperBound, by: step) {
                let colour = pixel(column, row)
                let distance = colour.distance(to: paper.ground.at(Double(column), Double(row + drift[column])))
                if distance > least {
                    tally.add(colour, distance, in: column, atMost: stroke)
                    found.append((colour, distance))
                }
            }
        }
        guard found.count >= 8, let most = tally.most else { return nil }

        let base = paper.ground.at(box.midX, (box.top + box.bottom) / 2)
        let far = most.distance(to: base)
        let alike = found.filter { item in
            // Where it would be if it were the same mixture, further along.
            let along = item.distance / max(far, 1)
            return RGB(
                red: base.red + (most.red - base.red) * along,
                green: base.green + (most.green - base.green) * along,
                blue: base.blue + (most.blue - base.blue) * along
            ).distance(to: item.colour) < 40
        }.sorted { $0.distance > $1.distance }
        let end = alike.prefix(max(4, alike.count / 10))
        guard end.count >= 4 else { return most }
        func mean(_ part: (RGB) -> Double) -> Double { end.reduce(0) { $0 + part($1.colour) } / Double(end.count) }
        return RGB(red: mean(\.red), green: mean(\.green), blue: mean(\.blue))
    }

    /// Colours counted in groups of nearly the same, so a little noise does not
    /// make a hundred colours out of one.
    private struct Tally {
        private struct Group {
            var weight = 0.0, count = 0.0, red = 0.0, green = 0.0, blue = 0.0
            var column = -1, inColumn = 0
        }
        private var groups: [Int: Group] = [:]

        /// Column by column, if it matters how many there are in one.
        mutating func add(_ colour: RGB, _ weight: Double, in column: Int = 0, atMost most: Int = .max) {
            let key = (Int(colour.red) / 8 * 32 + Int(colour.green) / 8) * 32 + Int(colour.blue) / 8
            var group = groups[key] ?? Group()
            if group.column != column { (group.column, group.inColumn) = (column, 0) }
            group.inColumn += 1
            if group.inColumn <= most { group.weight += weight }
            group.count += 1
            group.red += colour.red
            group.green += colour.green
            group.blue += colour.blue
            groups[key] = group
        }

        var most: RGB? {
            groups.values.max { $0.weight < $1.weight }.map {
                RGB(red: $0.red / $0.count, green: $0.green / $0.count, blue: $0.blue / $0.count)
            }
        }
    }

    /// How much of every pixel in the strip is ink, from 0 to 1: how far its
    /// colour is on the way from the background to the ink. Little enough to be
    /// grain is 0: over the width of a page, a little of it in every row would
    /// join one line of text to the next.
    ///
    /// Worked out once, because every question below is about the same pixels.
    /// In plain loops, and past the plain background without a thought: in a
    /// build that is not optimised, as one run from Xcode is, anything nicer
    /// takes seconds for a full screen.
    struct Coverage {
        private let width: Int
        private var share: [Float]
        /// Whatever is not background, ink or not.
        private var strange: [Bool]
        /// Whether the paper itself is not even, as in any photo.
        let hasGrain: Bool

        init(_ line: Measuring, _ paper: Paper, _ ink: RGB) {
            width = line.width
            hasGrain = paper.grain > 4
            let width = line.width, height = line.height, ground = paper.ground
            share = [Float](repeating: 0, count: width * height)
            strange = [Bool](repeating: false, count: width * height)

            let base = ground.at(line.box.midX, (line.box.top + line.box.bottom) / 2)
            let red = ink.red - base.red, green = ink.green - base.green, blue = ink.blue - base.blue
            let length = max(red * red + green * green + blue * blue, 1)
            let least = max(36, 5 * paper.grain)
            let faintest = max(0.2, 4 * paper.grain / max(ink.distance(to: base), 1))

            let changes = [ground.across, ground.down].map { $0.distance(to: .black) }
            let isFlat = changes[0] * Double(width) + changes[1] * Double(height) < 1
            let plain = (UInt8(base.red.rounded()), UInt8(base.green.rounded()), UInt8(base.blue.rounded()))
            let bytes = line.bytes.baseAddress!

            line.drift.withUnsafeBufferPointer { drift in
                share.withUnsafeMutableBufferPointer { share in
                    strange.withUnsafeMutableBufferPointer { strange in
                        let drift = drift.baseAddress!, share = share.baseAddress!, strange = strange.baseAddress!
                        var place = 0, y = 0
                        while y < height {
                            var x = 0
                            while x < width {
                                let down = y + drift[x]
                                let row = down < 0 ? 0 : down < height ? down : height - 1
                                let at = (row * width + x) * 4
                                let r = bytes[at], g = bytes[at + 1], b = bytes[at + 2]
                                if !isFlat || r != plain.0 || g != plain.1 || b != plain.2 {
                                    let paper = isFlat ? base : ground.at(Double(x), Double(down))
                                    let dr = Double(r) - paper.red, dg = Double(g) - paper.green, db = Double(b) - paper.blue
                                    let along = (dr * red + dg * green + db * blue) / length
                                    if along >= faintest { share[place] = along < 1 ? Float(along) : 1 }
                                    if dr.magnitude + dg.magnitude + db.magnitude > least { strange[place] = true }
                                }
                                place += 1
                                x += 1
                            }
                            y += 1
                        }
                    }
                }
            }
        }

        func callAsFunction(_ x: Int, _ y: Int) -> Double { Double(share[y * width + x]) }

        /// All the ink in part of a row.
        func inRow(_ y: Int, _ columns: Range<Int>) -> Double {
            sum(from: y * width + columns.lowerBound, count: columns.count, step: 1)
        }

        /// All the ink in part of a column.
        func inColumn(_ x: Int, _ rows: Range<Int>) -> Double {
            sum(from: rows.lowerBound * width + x, count: rows.count, step: width)
        }

        private func sum(from: Int, count: Int, step: Int) -> Double {
            share.withUnsafeBufferPointer { share in
                guard count > 0, let share = share.baseAddress else { return 0 }
                var sum: Float = 0, at = from, left = count
                while left > 0 {
                    sum += share[at]
                    at += step
                    left -= 1
                }
                return Double(sum)
            }
        }

        /// How abruptly the ink begins and ends from one row to the next, when
        /// the rows follow this slope.
        func sharpness(along slope: Double, from middle: Double, _ columns: Range<Int>, _ rows: Range<Int>) -> Double {
            var ink = [Float](repeating: 0, count: rows.count)
            let height = share.count / width
            share.withUnsafeBufferPointer { share in
                ink.withUnsafeMutableBufferPointer { ink in
                    guard let share = share.baseAddress, let ink = ink.baseAddress else { return }
                    var x = columns.lowerBound
                    while x < columns.upperBound {
                        let down = Int((slope * (Double(x) - middle)).rounded())
                        var row = max(rows.lowerBound, -down)
                        let end = min(rows.upperBound, height - down)
                        while row < end {
                            ink[row - rows.lowerBound] += share[(row + down) * width + x]
                            row += 1
                        }
                        x += 1
                    }
                }
            }
            var sum = 0.0, place = 1
            while place < ink.count {
                let step = Double(ink[place] - ink[place - 1])
                sum += step * step
                place += 1
            }
            return sum
        }

        /// Whether there is anything in part of a row that is not background.
        func hasStrangers(inRow y: Int, _ columns: ClosedRange<Int>) -> Bool { columns.contains { strange[y * width + $0] } }

        /// Whether a pixel is something, but not ink.
        func isOther(_ x: Int, _ y: Int) -> Bool { strange[y * width + x] && share[y * width + x] == 0 }

        /// How many pixels in part of a column are not background.
        func strangers(inColumn x: Int, _ rows: Range<Int>) -> Int {
            strange.withUnsafeBufferPointer { strange in
                guard let strange = strange.baseAddress else { return 0 }
                var count = 0, y = rows.lowerBound
                while y < rows.upperBound {
                    if strange[y * width + x] { count += 1 }
                    y += 1
                }
                return count
            }
        }
    }

    // MARK: Icons

    /// The box without an icon at either end, and whether that icon was read as
    /// one of the words: a tick box as "V", an arrow as ">".
    ///
    /// There are two ways to tell. It is no letter by the look of it. Or it
    /// stands further off than the words do from each other, and is not one of
    /// them: a check mark is as thin as a letter, and without the cross in front
    /// of it, "cover abroad" says the opposite.
    private func withoutIcons(
        _ coverage: Coverage, _ x: Range<Int>, _ y: Range<Int>
    ) -> (columns: Range<Int>, before: Bool, after: Bool, isMarked: Bool) {
        // What the line falls into: the words, and whatever else there is. Two
        // upright strokes in a word are up to 0.16 of the letter size apart, and
        // words at least 0.28. An icon may well have a colour of its own.
        var pieces: [Range<Int>] = []
        for column in x where coverage.inColumn(column, y) >= 0.6 || coverage.strangers(inColumn: column, y) > 1 {
            if let last = pieces.last, Double(column - last.upperBound) <= 0.21 * Double(y.count) {
                pieces[pieces.count - 1] = last.lowerBound..<column + 1
            } else {
                pieces.append(column..<column + 1)
            }
        }
        let spoken = text.split(separator: " ")
        guard pieces.count > 1, let widest = pieces.max(by: { $0.count < $1.count }),
              let longest = spoken.max(by: { Reach.length(of: $0) < Reach.length(of: $1) }) else { return (x, false, false, false) }

        // The letter size. An icon stands little further off than words do from
        // each other, so the height of the box is too rough a measure. It only
        // limits what comes out if the widest piece is the icon itself.
        let reach = Reach(of: String(longest))
        let letters = rows(of: coverage, widest, y, isDotted: reach.isDotted)?.letters.count ?? y.count
        let size = min(Double(letters) / (reach.up + reach.down), 1.15 * Double(y.count))

        /// How little these pieces are like these words, going by their length.
        /// There may be one too many, for an icon at the other end.
        func mismatch(_ pieces: [Range<Int>], _ words: [Substring]) -> Double {
            let pairs = Array(zip(pieces, words).prefix(3))
            let off = pairs.reduce(0) { $0 + abs(log(Double($1.0.count) / (size * Reach.length(of: $1.1)))) }
            return off / Double(max(pairs.count, 1)) + 0.4 * Double(max(words.count - pieces.count, 0))
        }

        /// How many of the first pieces are an icon, and whether it was read.
        func icon(_ pieces: [Range<Int>], _ words: [Substring], _ inPicture: (Range<Int>) -> Range<Int>) -> (count: Int, isRead: Bool) {
            guard let word = words.first else { return (0, false) }
            // "V", ">", "2." or "a)", which an icon may have been read as, and
            // which are the same in English. "€" is not, nor "U", for you.
            let isWord = ["€", "$", "£", "U", "u"].contains(word)
            let letters = word.filter(\.isLetter).count
            let isMarker = !isWord && word.count < 4 && (letters == 0 || letters == 1 && !word.contains(where: \.isNumber))
            func isRead(_ count: Int) -> Bool {
                let rest = Array(pieces[count...])
                return mismatch([pieces[0].lowerBound..<pieces[count - 1].upperBound] + rest, words) <= mismatch(rest, words)
            }

            let gaps = zip(pieces, pieces.dropFirst()).map { $1.lowerBound - $0.upperBound }
            let between = gaps.dropFirst().dropLast().sorted()
            let usual = between.isEmpty ? 0 : Double(between[between.count / 2])
            var count = 0
            for (last, gap) in gaps.enumerated() {
                let shape = pieces[count].lowerBound..<pieces[last].upperBound, next = pieces[last + 1].lowerBound
                // Next to small print, a tick box is large.
                guard Double(next - pieces[0].lowerBound) < 4 * size, !(isWord && isRead(last + 1)) else { break }
                let isApart = last == count && Double(shape.count) < 3 * size && Double(gap) > max(0.5 * size, 1.5 * usual)
                    && (isMarker || !isRead(last + 1))
                guard isApart || looksDrawn(coverage, inPicture(shape), size: size, y) else { break }
                // An empty tick box is two strokes, one after the other: its top
                // and bottom are outside the box around the text.
                count = last + 1
            }
            return count > 0 ? (count, isMarker && isRead(count)) : (0, false)
        }

        // The other end is the same thing in a mirror.
        func mirrored(_ columns: Range<Int>) -> Range<Int> {
            x.lowerBound + x.upperBound - columns.upperBound..<x.lowerBound + x.upperBound - columns.lowerBound
        }
        let left = icon(pieces, spoken) { $0 }
        let right = icon(pieces.reversed().map(mirrored), spoken.reversed(), mirrored)
        guard left.count + right.count < pieces.count else { return (x, false, false, false) }
        let from = left.count > 0 ? pieces[left.count].lowerBound : x.lowerBound
        let to = right.count > 0 ? pieces[pieces.count - right.count - 1].upperBound : x.upperBound
        guard to - from >= 4 else { return (x, false, false, false) }

        // What goes on outside the box, or up to the edge of the screen, is no
        // icon but what is beside a card.
        let edge = stride(from: pieces[0].lowerBound, through: 0, by: -1).prefix { coverage.strangers(inColumn: $0, y) > 1 }.last ?? 0
        let isMark = left.count > 0 && edge > 1 && Double(pieces[0].lowerBound - edge) < 0.6 * size
        return (from..<to, left.isRead, right.isRead, isMark)
    }

    /// One shape rather than several letters, and taller than letters get: a
    /// tick box, a round button, a pictogram. Or small and nearly solid: a
    /// bullet.
    private func looksDrawn(_ coverage: Coverage, _ columns: Range<Int>, size: Double, _ y: Range<Int>) -> Bool {
        // In its own colour, if it has none of the ink.
        let isOther = !y.contains { coverage.inRow($0, columns) >= 1 }
        func isThere(_ column: Int, _ row: Int) -> Bool { isOther ? coverage.isOther(column, row) : coverage(column, row) > 0.3 }
        func ink(_ row: Int) -> Double {
            isOther ? Double(columns.filter { coverage.isOther($0, row) }.count) : coverage.inRow(row, columns)
        }
        guard var top = y.first(where: { ink($0) >= 1 }), var bottom = y.last(where: { ink($0) >= 1 }) else { return false }
        // It may well stick out of the box around the text.
        while top > 0, ink(top - 1) >= 1 { top -= 1 }
        while bottom < height - 1, ink(bottom + 1) >= 1 { bottom += 1 }
        let rows = top...bottom
        guard columns.allSatisfy({ column in rows.contains { isThere(column, $0) } }) else { return false }

        let wide = Double(columns.count), high = Double(rows.count)
        if high > 1.2 * size { return true }
        if high > size, wide > 0.75 * high, wide < 1.35 * high { return true }
        return min(wide, high) > 0.22 * size && rows.reduce(0.0) { $0 + ink($1) } > 0.75 * wide * high
    }

    // MARK: Letters

    /// The rows with letters in them: out from the middle of the box, until
    /// there is a gap wider than the one under the dot of an i. And the rows
    /// of a line under the text, if there is one.
    private func rows(
        of coverage: Coverage, _ x: Range<Int>, _ y: Range<Int>, isDotted: Bool
    ) -> (letters: Range<Int>, rule: Range<Int>?)? {
        let ink = (0..<height).map { coverage.inRow($0, x) }
        // Over the length of a line, specks add up. How much they do shows
        // between this line and the next.
        let least = max(0.9, coverage.hasGrain ? 5 * ink.sorted()[ink.count / 10] : 0)
        // Few letters cover this much of a row. An underline, a border or a
        // divider does.
        func isFull(_ row: Int) -> Bool { ink[row] > 0.8 * Double(x.count) }
        func hasLetters(_ row: Int) -> Bool { ink[row] >= least }

        let quarter = y.count / 4
        guard let middle = (y.lowerBound + quarter..<y.upperBound - quarter)
            .filter({ !isFull($0) }).max(by: { ink[$0] < ink[$1] }), hasLetters(middle) else { return nil }

        /// The feet of "12" and the bowls of "Dag" can be as wide as the word
        /// too. But they are attached to the rest of it, and a rule stands off:
        /// coming from the middle, there is next to nothing just before it.
        let usual = y.map { ink[$0] }.filter { $0 >= least }.sorted()
        let centre = (y.lowerBound + y.upperBound) / 2
        func isRule(_ row: Int) -> Bool {
            guard isFull(row) else { return false }
            let step = row > centre ? 1 : -1
            guard let before = stride(from: row, to: centre, by: -step).first(where: { !isFull($0) }) else { return true }
            return min(ink[before], ink[before - step]) < 0.4 * usual[usual.count / 2]
        }

        let gap = max(2, Int(Double(y.count) * 0.12))
        let above = isDotted ? max(gap, Int((Double(y.count) * 0.17).rounded(.up))) : gap
        var top = middle, row = middle - 1
        while row >= 0, top - row <= above, !isRule(row) {
            if hasLetters(row) { top = row }
            row -= 1
        }

        var bottom = middle, rule: Range<Int>?
        var reached = middle
        row = middle + 1
        while row < height, row - reached <= gap {
            if isRule(row) {
                let end = (row..<height).first { !isFull($0) } ?? height
                // An underline is as long as its text. What goes on past both
                // ends is the side of a button, or a divider.
                guard rule == nil, end - row <= max(2, y.count / 7), !goesOn(coverage, row, x, by: y.count / 3) else { break }
                rule = row..<end
                reached = end - 1
                row = end
                continue
            }
            if hasLetters(row) {
                bottom = row
                reached = row
            }
            row += 1
        }
        let letters = top..<bottom + 1
        // Much smaller or larger than the box is something else that was found.
        guard Double(letters.count) > 0.35 * Double(y.count), Double(letters.count) < 1.9 * Double(y.count) else { return nil }
        return (letters, rule)
    }

    private func goesOn(_ coverage: Coverage, _ row: Int, _ x: Range<Int>, by distance: Int) -> Bool {
        let left = x.lowerBound - distance, right = x.upperBound + distance
        return (left >= 0 && coverage(left, row) > 0.5) || (right < width && coverage(right, row) > 0.5)
    }

    /// The columns with letters in them: the box, corrected to where the ink
    /// starts and stops.
    private func columns(
        of coverage: Coverage, _ rows: Range<Int>, _ words: Range<Int>
    ) -> Range<Int>? {
        let ink = (0..<width).map { coverage.inColumn($0, rows) >= 0.6 }
        let slack = Int(Double(rows.count) * 0.15)
        let letter = Int(Double(rows.count) * 0.4)

        /// `from` is just outside the box, `step` points into it.
        func edge(from: Int, step: Int) -> Int? {
            var column = min(max(from, 0), width - 1)
            if ink[column] {
                // Cut through something. The rest of a letter is part of the
                // line; anything longer is an icon beside it.
                var outside = column
                while outside - step >= 0, outside - step < width, ink[outside - step], abs(outside - column) <= letter { outside -= step }
                if abs(outside - column) <= letter { return outside }
                while ink[column] {
                    column += step
                    guard column >= 0, column < width else { return nil }
                }
            }
            while !ink[column] {
                column += step
                guard column >= 0, column < width else { return nil }
            }
            return column
        }
        guard let left = edge(from: words.lowerBound - slack, step: 1),
              let right = edge(from: words.upperBound + slack, step: -1), right > left else { return nil }
        return left..<right + 1
    }

    /// What is crossed on the way through the small letters: how wide the
    /// upright strokes are, taking the middle one, over how many pixels each
    /// side of them goes from paper to ink, and how much of it all is ink.
    private func strokes(
        of coverage: Coverage, size: Double, baseline: Double, _ columns: Range<Int>
    ) -> (width: Double, softness: Double, density: Double) {
        let rows = max(0, Int(baseline - 0.46 * size))..<max(1, min(height, max(0, Int(baseline - 0.07 * size)) + 1))
        var strokes: [Double] = [], between = 0, ink = 0.0
        for row in rows {
            var stroke = 0.0
            for column in columns {
                let share = coverage(column, row)
                if share > 0 {
                    stroke += share
                    if share > 0.25, share < 0.75 { between += 1 }
                    continue
                }
                if stroke > 0 { strokes.append(stroke) }
                stroke = 0
            }
            if stroke > 0 { strokes.append(stroke) }
        }
        ink = strokes.reduce(0, +)
        let softness = Double(between) / Double(max(2 * strokes.count, 1))

        // Without the spaces between words.
        var covered = 0, last = Int.min / 2
        for column in columns where coverage.inColumn(column, rows) > 0.5 {
            covered += Double(column - last) < 0.2 * size ? column - last : 1
            last = column
        }

        // Longer ones run along a letter instead of across it.
        strokes = strokes.filter { $0 > 1 && $0 < 0.35 * size }.sorted()
        return (strokes.isEmpty ? 0 : strokes[strokes.count / 2], softness, ink / Double(max(covered * rows.count, 1)))
    }

    /// How far the letters have run out, in pixels: how many rows it takes from
    /// full to little at the baseline, where all of them end at once.
    private func blur(of coverage: Coverage, size: Double, baseline: Double, _ columns: Range<Int>) -> Double {
        func fall(_ share: Double) -> Double { self.fall(below: share, of: coverage, size: size, baseline: baseline, columns) }
        // Of what is blurred evenly, that is 1.06 times how far it went.
        return max(0, fall(0.35) - fall(0.75)) / 1.06
    }

    /// Where the letters end: how far down the ink falls below this share of
    /// what there is in the rows of the small letters. Between two rows, if need
    /// be.
    private func fall(below share: Double, of coverage: Coverage, size: Double, baseline: Double, _ columns: Range<Int>) -> Double {
        let from = min(clamp(baseline - 0.4 * size, height), height - 1), foot = min(max(from, clamp(baseline - 0.12 * size, height)), height - 1)
        let full = (from...foot).reduce(0) { $0 + coverage.inRow($1, columns) } / Double(foot - from + 1)
        var last = coverage.inRow(foot, columns)
        for row in foot + 1..<max(foot + 2, min(height, Int(baseline + 0.3 * size))) where row < height {
            let ink = coverage.inRow(row, columns)
            if ink < share * full {
                let past = last > ink ? (share * full - ink) / (last - ink) : 1
                return Double(row) + 1 - min(max(past, 0), 1)
            }
            last = ink
        }
        return baseline
    }

    // MARK: Room

    /// Whether what stands to the left, up to this column, is there for this
    /// line alone. A bullet ends above and below it. The side of a card goes on,
    /// and so does an icon beside two lines.
    private func isMark(_ coverage: Coverage, endingAt right: Int, size: Double, baseline: Double) -> Bool {
        let top = clamp(baseline - 1.25 * size, height), band = top..<max(top, clamp(baseline + 0.5 * size, height))
        guard right > 1, band.count > 2 else { return false }
        // "1." is two shapes, and "10." three.
        var left = right, column = right - 1
        while column >= 0, Double(left - column) < 0.3 * size, Double(right - left) < 2.2 * size {
            if coverage.strangers(inColumn: column, band) > 1 { left = column }
            column -= 1
        }
        guard left > 1, Double(right - left) < 2.2 * size else { return false }
        return !coverage.hasStrangers(inRow: band.lowerBound, left...right) && !coverage.hasStrangers(inRow: band.upperBound - 1, left...right)
    }

    /// How many columns the background goes on for, and whether that is all the
    /// way to the edge of the picture.
    private func room(_ coverage: Coverage, from start: Int, by step: Int, _ rows: Range<Int>) -> (columns: Int, isOpen: Bool) {
        let margin = rows.count / 10
        let band = max(0, rows.lowerBound - margin)..<min(height, rows.upperBound + margin)
        // A single one is a speck, and on a photo so are a few.
        let specks = coverage.hasGrain ? max(1, band.count / 8) : 1
        var column = start
        while column >= 0, column < width {
            if coverage.strangers(inColumn: column, band) > specks { return (abs(column - start), false) }
            column += step
        }
        return (abs(column - start), true)
    }
}
