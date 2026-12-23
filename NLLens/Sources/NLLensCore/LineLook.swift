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
    /// Whether the recogniser read an icon as part of the line: a tick box in
    /// front of the words, an arrow behind them. It is not in the edges above,
    /// so that it stays on the screen.
    public var iconBefore: Bool
    public var iconAfter: Bool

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
        ink: RGB = .black, ground: Ground = Ground(.white), underline: Underline? = nil,
        roomLeft: Double = 0, roomRight: Double = 0, openLeft: Bool = false, openRight: Bool = false,
        iconBefore: Bool = false, iconAfter: Bool = false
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
        self.underline = underline
        self.roomLeft = roomLeft
        self.roomRight = roomRight
        self.openLeft = openLeft
        self.openRight = openRight
        self.iconBefore = iconBefore
        self.iconAfter = iconAfter
    }

    public var midX: Double { (left + right) / 2 }

    /// The height of the baseline further along the line.
    public func baseline(at x: Double) -> Double { baseline + slope * (x - left) }

    public enum Weight: Hashable, Sendable { case regular, semibold, bold }

    public var weight: Weight { Self.weight(ofStroke: stroke) }

    /// Measured over the fonts apps use: regular letters have strokes of 0.08
    /// to 0.09 of their size, medium up to 0.11, semibold about 0.12, bold 0.14.
    static func weight(ofStroke stroke: Double) -> Weight {
        stroke < 0.114 ? .regular : stroke < 0.133 ? .semibold : .bold
    }

    /// Whether two lines are set in the same style, so that they can be parts
    /// of one sentence. A title and the small grey line below it are not.
    public func isAlike(_ other: LineLook) -> Bool {
        max(fontSize, other.fontSize) <= 1.17 * min(fontSize, other.fontSize)
            && abs(stroke - other.stroke) < 0.024
            && ink.distance(to: other.ink) < 90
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
        public var slope: Double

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
            let drift = abs(slope) * max(midX, Double(width) - midX)
            let margin = self.height * 0.5 + drift
            let first = min(max(0, Int((top - margin).rounded(.down))), height)
            let last = min(height, Int((bottom + margin).rounded(.up)))
            return first..<max(first, last)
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
            let measuring = Measuring(
                bytes: bytes, width: strip.width, height: strip.height,
                box: Box(left: box.left, top: box.top - first, right: box.right, bottom: box.bottom - first, slope: box.slope),
                text: text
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
        let size = box.height / (reach.up + reach.down + 0.12)
        let drop = box.slope * (box.left - box.midX)
        return LineLook(
            left: box.left, right: box.right, top: box.top + drop, bottom: box.bottom + drop,
            baseline: box.bottom - (reach.down + 0.06) * size + drop, slope: box.slope, fontSize: size,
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

    init(of text: String) {
        for written in text {
            let (character, hasAccent) = Self.letter(written)
            if hasAccent { up = max(up, character.isUppercase ? 0.95 : 0.75) }
            switch character {
            case "b", "d", "f", "h", "k", "l", "ß", "(", ")", "[", "]", "{", "}", "|", "/", "\\": up = max(up, 0.74)
            case "t": up = max(up, 0.65)
            case "i", "j", "%", "€", "$", "£", "&", "?", "!", "'", "\"", "‘", "’", "“", "”": up = max(up, 0.72)
            default: if character.isUppercase || character.isNumber { up = max(up, 0.72) }
            }
            switch character {
            case "g", "j", "p", "q", "y": down = max(down, 0.21)
            case "(", ")", "[", "]", "{", "}", "|", "Q": down = max(down, 0.16)
            case ",", ";": down = max(down, 0.13)
            default: break
            }
        }
    }

    /// The letter under an accent, and whether there is one: é, ï, ó.
    private static func letter(_ written: Character) -> (Character, hasAccent: Bool) {
        guard !written.isASCII else { return (written, false) }
        let parts = String(written).decomposedStringWithCanonicalMapping.unicodeScalars
        guard parts.count > 1, let first = parts.first else { return (written, false) }
        return (Character(first), true)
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
    let text: String
    /// How many rows lower each column is than the middle.
    let drift: [Int]

    init(bytes: UnsafeBufferPointer<UInt8>, width: Int, height: Int, box: LineLook.Box, text: String) {
        self.bytes = bytes
        self.width = width
        self.height = height
        self.box = box
        self.text = text
        let middle = box.midX, slope = box.slope
        drift = (0..<width).map { slope == 0 ? 0 : Int((slope * (Double($0) - middle)).rounded()) }
    }

    func run() -> LineLook {
        let x = clamp(box.left, width)..<max(clamp(box.left, width), clamp(box.right.rounded(.up), width))
        let y = clamp(box.top, height)..<max(clamp(box.top, height), clamp(box.bottom.rounded(.up), height))
        guard x.count >= 4, y.count >= 6 else { return .guess(box: box, text: text, ground: Ground(.white)) }

        let paper = paper(x, y)
        func guess() -> LineLook { .guess(box: box, text: text, ground: paper.ground) }
        guard let ink = ink(on: paper, x, y) else { return guess() }
        let coverage = Coverage(self, paper, ink)
        let words = withoutIcons(coverage, x, y)
        guard let found = rows(of: coverage, words.columns, y) else { return guess() }
        let rows = found.letters
        guard let columns = columns(of: coverage, rows, words) else { return guess() }

        let reach = Reach(of: text)
        let size = Double(rows.count) / (reach.up + reach.down)
        let baseline = Double(rows.lowerBound) + reach.up * size
        let left = room(coverage, from: columns.lowerBound - 2, by: -1, rows)
        let right = room(coverage, from: columns.upperBound + 1, by: 1, rows)
        let drop = box.slope * (Double(columns.lowerBound) - box.midX)
        let first = words.before ? text.split(separator: " ").dropFirst().first?.first : text.first

        return LineLook(
            left: Double(columns.lowerBound), right: Double(columns.upperBound),
            top: Double(rows.lowerBound) + drop, bottom: Double(rows.upperBound) + drop,
            start: Double(columns.lowerBound) - Reach.bearing(of: first) * size,
            baseline: baseline + drop, slope: box.slope, fontSize: size,
            stroke: stroke(of: coverage, size: size, baseline: baseline, columns) / size,
            ink: ink, ground: paper.ground,
            underline: found.rule.map { .init(below: Double($0.lowerBound) - baseline, thickness: Double($0.count)) },
            roomLeft: Double(left.columns), roomRight: Double(right.columns), openLeft: left.isOpen, openRight: right.isOpen,
            iconBefore: words.before, iconAfter: words.after
        )
    }

    private func clamp(_ value: Double, _ limit: Int) -> Int { min(max(Int(value), 0), limit) }

    func pixel(_ x: Int, _ y: Int) -> RGB {
        let at = (min(max(y + drift[x], 0), height - 1) * width + x) * 4
        return RGB(red: Double(bytes[at]), green: Double(bytes[at + 1]), blue: Double(bytes[at + 2]))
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

    /// The background, as it is just above and below the letters or as most of
    /// it is between them, whichever explains more of the box. A badge can be
    /// so tight that what is around the text is no longer what it stands on;
    /// on a gradient, the most common colour is that of the letters.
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

        func share(_ paper: Paper) -> Double {
            let reach = max(36, 4 * paper.grain)
            return Double(within.filter { $0.colour.distance(to: paper.ground.at($0.x, $0.y)) < reach }.count) / Double(within.count)
        }
        var tally = Tally()
        within.forEach { tally.add($0.colour, 1) }
        let choices = [
            around.count > 20 ? fit(around, from: median(around)) : nil,
            tally.most.flatMap { fit(within, from: $0) },
        ].compactMap { $0 }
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
        var grain = 0.0
        for reach in [96.0, 48, 30] {
            let alike = samples.filter { $0.colour.distance(to: ground.at($0.x, $0.y)) < reach }
            guard alike.count >= 12, alike.count * 5 >= samples.count else { return nil }
            var fit = PlaneFit()
            alike.forEach { fit.add($0.x - x, $0.y - y, $0.colour) }
            ground = fit.ground(x: x, y: y)
            grain = alike.reduce(0) { $0 + $1.colour.distance(to: ground.at($1.x, $1.y)) } / Double(alike.count)
        }
        return Paper(ground: ground, grain: grain)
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
    /// On a photo the letters are blurred and most of that is still soft edge.
    /// So from what goes the same way, the far end is taken.
    private func ink(on paper: Paper, _ x: Range<Int>, _ y: Range<Int>) -> RGB? {
        let step = max(1, Int((Double(x.count * y.count) / 6_000).squareRoot()))
        let least = max(48, 5 * paper.grain)
        var tally = Tally()
        var found: [(colour: RGB, distance: Double)] = []
        for row in stride(from: y.lowerBound, to: y.upperBound, by: step) {
            for column in stride(from: x.lowerBound, to: x.upperBound, by: step) {
                let colour = pixel(column, row)
                let distance = colour.distance(to: paper.ground.at(Double(column), Double(row + drift[column])))
                if distance > least {
                    tally.add(colour, distance)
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
        private var groups: [Int: (weight: Double, count: Double, red: Double, green: Double, blue: Double)] = [:]
        private(set) var count = 0

        mutating func add(_ colour: RGB, _ weight: Double) {
            let key = (Int(colour.red) / 8 * 32 + Int(colour.green) / 8) * 32 + Int(colour.blue) / 8
            var group = groups[key] ?? (0, 0, 0, 0, 0)
            group.weight += weight
            group.count += 1
            group.red += colour.red
            group.green += colour.green
            group.blue += colour.blue
            groups[key] = group
            count += 1
        }

        var most: RGB? {
            groups.values.max { $0.weight < $1.weight }.map {
                RGB(red: $0.red / $0.count, green: $0.green / $0.count, blue: $0.blue / $0.count)
            }
        }
    }

    /// How much of every pixel in the strip is ink, from 0 to 1: how far its
    /// colour is on the way from the background to the ink. Little enough to be
    /// grain is 0.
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

        init(_ line: Measuring, _ paper: Paper, _ ink: RGB) {
            width = line.width
            let width = line.width, height = line.height, ground = paper.ground
            share = [Float](repeating: 0, count: width * height)
            strange = [Bool](repeating: false, count: width * height)

            let base = ground.at(line.box.midX, (line.box.top + line.box.bottom) / 2)
            let red = ink.red - base.red, green = ink.green - base.green, blue = ink.blue - base.blue
            let length = max(red * red + green * green + blue * blue, 1)
            let least = max(36, 5 * paper.grain)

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
                                    if along >= 0.2 { share[place] = along < 1 ? Float(along) : 1 }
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

    /// The box without an icon at either end that was read as a letter.
    ///
    /// Either it is no letter by the look of it, or it was read as a single
    /// character and stands further off than words do from each other. "U" is a
    /// word too.
    private func withoutIcons(
        _ coverage: Coverage, _ x: Range<Int>, _ y: Range<Int>
    ) -> (columns: Range<Int>, before: Bool, after: Bool) {
        let size = Double(y.count) * 0.85
        let isInk = x.map { coverage.inColumn($0, y) >= 0.6 }
        let spoken = text.split(separator: " ")
        guard spoken.count > 1 else { return (x, false, false) }

        /// Where the words begin, seen from one end, if an icon comes first.
        func start(_ order: [Int], word: Substring) -> Int? {
            let places = order.indices.filter { isInk[order[$0]] }
            guard let outer = places.first else { return nil }
            var from = outer, last = outer
            var words: Int?
            for place in places.dropFirst() {
                let gap = Double(place - last - 1)
                if gap > 0.3 * size {
                    let ends = [order[from], order[last]].sorted()
                    let columns = x.lowerBound + ends[0]..<x.lowerBound + ends[1] + 1
                    let isAlone = word.count == 1 && gap > 0.65 * size
                    guard Double(place - outer) < 3 * size, isAlone || looksDrawn(coverage, columns, size: size, y) else { break }
                    // An empty tick box is two strokes, one after the other:
                    // its top and bottom are outside the box around the text.
                    words = order[place]
                    from = place
                }
                last = place
            }
            return words
        }
        let left = start(Array(isInk.indices), word: spoken[0])
        let right = start(isInk.indices.reversed(), word: spoken[spoken.count - 1])
        let from = x.lowerBound + (left ?? 0), to = x.lowerBound + (right ?? isInk.count - 1) + 1
        guard to - from >= 4 else { return (x, false, false) }
        return (from..<to, left != nil, right != nil)
    }

    /// One shape rather than several letters, and taller than letters get: a
    /// tick box, a round button, a pictogram. Or small and nearly solid: a
    /// bullet.
    private func looksDrawn(_ coverage: Coverage, _ columns: Range<Int>, size: Double, _ y: Range<Int>) -> Bool {
        func ink(_ row: Int) -> Double { coverage.inRow(row, columns) }
        guard var top = y.first(where: { ink($0) >= 1 }), var bottom = y.last(where: { ink($0) >= 1 }) else { return false }
        // It may well stick out of the box around the text.
        while top > 0, ink(top - 1) >= 1 { top -= 1 }
        while bottom < height - 1, ink(bottom + 1) >= 1 { bottom += 1 }
        let rows = top...bottom
        guard columns.allSatisfy({ column in rows.contains { coverage(column, $0) > 0.3 } }) else { return false }

        let wide = Double(columns.count), high = Double(rows.count)
        if high > 1.35 * size { return true }
        if high > 1.05 * size, wide > 0.75 * high, wide < 1.35 * high { return true }
        return min(wide, high) > 0.25 * size && rows.reduce(0.0) { $0 + ink($1) } > 0.75 * wide * high
    }

    // MARK: Letters

    /// The rows with letters in them: out from the middle of the box, until
    /// there is a gap wider than the one under the dot of an i. And the rows
    /// of a line under the text, if there is one.
    private func rows(of coverage: Coverage, _ x: Range<Int>, _ y: Range<Int>) -> (letters: Range<Int>, rule: Range<Int>?)? {
        let ink = (0..<height).map { coverage.inRow($0, x) }
        // Letters never cover this much of a row. An underline, a border or a
        // divider does.
        func isRule(_ row: Int) -> Bool { ink[row] > 0.8 * Double(x.count) }
        func hasLetters(_ row: Int) -> Bool { ink[row] >= 0.9 && !isRule(row) }

        let quarter = y.count / 4
        guard let middle = (y.lowerBound + quarter..<y.upperBound - quarter)
            .filter({ !isRule($0) }).max(by: { ink[$0] < ink[$1] }), hasLetters(middle) else { return nil }

        let gap = max(2, Int(Double(y.count) * 0.12))
        var top = middle, row = middle - 1
        while row >= 0, top - row <= gap, !isRule(row) {
            if hasLetters(row) { top = row }
            row -= 1
        }

        var bottom = middle, rule: Range<Int>?
        var reached = middle
        row = middle + 1
        while row < height, row - reached <= gap {
            if isRule(row) {
                let end = (row..<height).first { !isRule($0) } ?? height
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
        of coverage: Coverage, _ rows: Range<Int>, _ words: (columns: Range<Int>, before: Bool, after: Bool)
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
        guard let left = edge(from: words.columns.lowerBound - slack, step: 1),
              let right = edge(from: words.columns.upperBound + slack, step: -1), right > left else { return nil }
        return left..<right + 1
    }

    /// How wide the upright strokes are, taking the middle one of all strokes
    /// crossed on the way through the small letters.
    private func stroke(of coverage: Coverage, size: Double, baseline: Double, _ columns: Range<Int>) -> Double {
        let rows = max(0, Int(baseline - 0.46 * size))..<min(height, max(0, Int(baseline - 0.07 * size)) + 1)
        var strokes: [Double] = []
        for row in rows {
            var stroke = 0.0
            for column in columns {
                let ink = coverage(column, row)
                if ink > 0 { stroke += ink; continue }
                if stroke > 0 { strokes.append(stroke) }
                stroke = 0
            }
            if stroke > 0 { strokes.append(stroke) }
        }
        // Longer ones run along a letter instead of across it.
        strokes = strokes.filter { $0 > 1 && $0 < 0.35 * size }.sorted()
        return strokes.isEmpty ? 0 : strokes[strokes.count / 2]
    }

    // MARK: Room

    /// How many columns the background goes on for, and whether that is all the
    /// way to the edge of the picture.
    private func room(_ coverage: Coverage, from start: Int, by step: Int, _ rows: Range<Int>) -> (columns: Int, isOpen: Bool) {
        let margin = rows.count / 10
        let band = max(0, rows.lowerBound - margin)..<min(height, rows.upperBound + margin)
        var column = start
        while column >= 0, column < width {
            // A single one is a speck.
            if coverage.strangers(inColumn: column, band) > 1 { return (abs(column - start), false) }
            column += step
        }
        return (abs(column - start), true)
    }
}
