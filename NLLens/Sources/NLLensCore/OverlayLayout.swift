import Foundation

/// Where the English goes and what it looks like, so that a translated screen
/// still looks like the screen it was.
///
/// Every decision starts from what was measured of the Dutch (`LineLook`): the
/// same size, weight and colour, the same left edge or the same middle, on the
/// same baseline. English is often as short as the Dutch it replaces, but not
/// always. Then it takes the free room beside it, then more lines, and only
/// then does it get smaller. It is never cut off: a reader cannot tell a
/// shortened sentence from a complete one.
public enum OverlayLayout {

    /// A translated block, with a look for each line the Dutch stood on.
    public struct Block {
        public var id: Int
        public var source: String
        public var english: String
        public var lines: [LineLook]

        public init(id: Int, source: String, english: String, lines: [LineLook]) {
            self.id = id
            self.source = source
            self.english = english
            self.lines = lines
        }
    }

    /// A block as it is to be drawn. First the patches, over the Dutch, then
    /// the lines. In pixels of the picture.
    public struct Run: Hashable, Sendable {
        public struct Line: Hashable, Sendable {
            public var text: String
            /// The left end of the text, and what its letters stand on there.
            public var left: Double
            public var baseline: Double
        }

        public var id: Int
        public var patches: [Patch]
        public var lines: [Line]
        /// How much lower a line gets with every pixel to the right.
        public var slope: Double
        public var fontSize: Double
        public var weight: LineLook.Weight
        public var colour: RGB
        public var underline: LineLook.Underline?
    }

    /// A piece of background to lay over a line of Dutch.
    public struct Patch: Hashable, Sendable {
        public var left: Double
        public var right: Double
        /// At the left end.
        public var top: Double
        public var bottom: Double
        public var slope: Double
        public var ground: Ground

        /// The patch as pixels, and where in the picture they belong. Clear
        /// where the line slopes away.
        public func painted() -> (x: Int, y: Int, pixels: Pixels)? {
            let columns = Int(left.rounded(.down))..<Int(right.rounded(.up))
            let drop = slope * (right - left)
            let rows = Int((top + min(drop, 0)).rounded(.down))..<Int((bottom + max(drop, 0)).rounded(.up))
            guard !columns.isEmpty, !rows.isEmpty, columns.count * rows.count < 40_000_000 else { return nil }

            var bytes = [UInt8](repeating: 0, count: columns.count * rows.count * 4)
            for (column, x) in columns.enumerated() {
                let down = slope * (Double(x) - left)
                for (row, y) in rows.enumerated() where Double(y) + 1 > top + down && Double(y) < bottom + down {
                    let colour = ground.at(Double(x), Double(y))
                    let at = (row * columns.count + column) * 4
                    bytes[at] = UInt8(colour.red.rounded())
                    bytes[at + 1] = UInt8(colour.green.rounded())
                    bytes[at + 2] = UInt8(colour.blue.rounded())
                    bytes[at + 3] = 255
                }
            }
            return Pixels(width: columns.count, height: rows.count, bytes: bytes).map { (columns.lowerBound, rows.lowerBound, $0) }
        }
    }

    enum Alignment { case left, centre, right }

    /// How wide a text is at a letter size. Only the caller knows its fonts.
    public typealias Ruler = (_ text: String, _ fontSize: Double, _ weight: LineLook.Weight) -> Double

    /// Smaller than this next to the others and it is a different kind of
    /// text: one long label should not shrink a whole screen.
    private static let together = 0.86
    private static let smallest = 0.5

    public static func plan(_ blocks: [Block], width: Double, ruler: Ruler) -> [Run] {
        var drafts = blocks.filter { !$0.lines.isEmpty }.map(Draft.init)
        guard !drafts.isEmpty else { return [] }
        centreRows(&drafts)
        evenOut(&drafts)

        // Text keeps as far from the edge of the screen as the rest does.
        let margin = drafts.flatMap { $0.block.lines.map(\.start) }.min() ?? 0
        for index in drafts.indices {
            drafts[index].room = room(for: drafts[index], among: drafts, margin: min(margin, width * 0.1))
            drafts[index].measure(ruler)
            drafts[index].scale = drafts[index].largestScale()
        }
        agreeOnScale(&drafts)
        return drafts.map { $0.run(ruler) }
    }

    // MARK: - Alignment

    static func alignment(of lines: [LineLook]) -> Alignment {
        let size = lines[0].fontSize
        guard lines.count > 1 else {
            let line = lines[0]
            let sides = line.roomLeft + line.roomRight
            let isEven = abs(line.roomLeft - line.roomRight) <= max(4, sides * 0.05)
            // Between the two sides of a button, or alone in the middle of the
            // screen. A line that fills the screen has equal sides as well.
            if isEven, !line.openLeft, !line.openRight { return .centre }
            if isEven, line.roomLeft >= 1.5 * size { return .centre }
            // An amount at the end of a row, far from what it belongs to.
            if !line.openRight, line.roomRight < 2.2 * size, line.roomLeft > 3 * line.roomRight { return .right }
            return .left
        }
        func spread(_ edge: (LineLook) -> Double) -> Double {
            let edges = lines.map(edge)
            return edges.max()! - edges.min()!
        }
        let close = 0.35 * size
        if spread(\.start) <= close { return .left }
        if spread(\.midX) <= close { return .centre }
        if spread(\.right) <= close { return .right }
        return .left
    }

    /// The outer labels of a tab bar have the screen's edge on one side and a
    /// neighbour on the other. They follow the ones in between.
    private static func centreRows(_ drafts: inout [Draft]) {
        for index in drafts.indices where drafts[index].alignment == .left && drafts[index].block.lines.count == 1 {
            let line = drafts[index].block.lines[0]
            let centred = drafts.filter {
                $0.alignment == .centre && $0.block.lines.count == 1
                    && abs($0.block.lines[0].baseline - line.baseline) < 0.3 * line.fontSize
                    && abs($0.size - line.fontSize) < 0.25 * line.fontSize
            }
            if centred.count >= 2 { drafts[index].alignment = .centre }
        }
    }

    // MARK: - Size

    /// Measured one by one, lines of the same style differ by a pixel or two,
    /// and now and then in weight. On the screen they were equal, and next to
    /// each other it shows.
    private static func evenOut(_ drafts: inout [Draft]) {
        for group in groups(of: drafts) {
            let size = middle(group.map { drafts[$0].size }), stroke = middle(group.map { drafts[$0].stroke })
            for index in group {
                drafts[index].size = size
                drafts[index].stroke = stroke
                drafts[index].group = group[0]
            }
        }
    }

    private static func groups(of drafts: [Draft]) -> [[Int]] {
        var groups: [[Int]] = []
        for index in drafts.indices.sorted(by: { drafts[$0].size < drafts[$1].size }) {
            if let place = groups.indices.last(where: { place in
                drafts[index].size <= middle(groups[place].map { drafts[$0].size }) * 1.09
                    && abs(drafts[index].stroke - middle(groups[place].map { drafts[$0].stroke })) < 0.016
            }) {
                groups[place].append(index)
            } else {
                groups.append([index])
            }
        }
        return groups
    }

    private static func middle(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }

    /// What was one size stays one size, unless one of them would have to pull
    /// the others down too far.
    private static func agreeOnScale(_ drafts: inout [Draft]) {
        for (_, members) in Dictionary(grouping: drafts.indices, by: { drafts[$0].group }) {
            let near = members.filter { drafts[$0].scale >= together }
            guard let scale = near.map({ drafts[$0].scale }).min() else { continue }
            for index in near { drafts[index].scale = scale }
        }
    }

    // MARK: - Room

    /// The left and right limits of a block. It may use the free background
    /// beside it: up to the margin if that runs to the edge of the screen, or
    /// up to the arrow, the amount or the side of the button that is there.
    /// Another translation may want to grow as well, so with one of those it
    /// shares. From the side of a card it stays as far as it does on the left.
    private static func room(for draft: Draft, among drafts: [Draft], margin: Double) -> ClosedRange<Double> {
        let lines = draft.block.lines
        let others = drafts.filter { $0.block.id != draft.block.id }.flatMap(\.block.lines)
        func isShared(_ line: LineLook, onLeft: Bool) -> Bool {
            let end = onLeft ? line.left - line.roomLeft : line.right + line.roomRight
            return others.contains { other in
                abs((onLeft ? other.right : other.left) - end) < 0.5 * line.fontSize
                    && other.top < line.bottom && other.bottom > line.top
            }
        }
        func padding(_ line: LineLook) -> Double {
            let isInside = !line.openLeft && line.roomLeft < 4 * line.fontSize && !isShared(line, onLeft: true)
            return max(0.6 * line.fontSize, draft.alignment == .left && isInside ? line.roomLeft : 0)
        }
        func limit(_ line: LineLook, onLeft: Bool) -> Double {
            let free = onLeft ? line.roomLeft : line.roomRight
            let usable: Double
            if onLeft ? line.openLeft : line.openRight {
                usable = free - margin
            } else if isShared(line, onLeft: onLeft) {
                usable = free / 2 - 0.3 * line.fontSize
            } else {
                usable = free - padding(line)
            }
            return onLeft ? line.left - max(0, usable) : line.right + max(0, usable)
        }
        // What is free beside every line, but at least what the Dutch had.
        let left = min(lines.map { limit($0, onLeft: true) }.max()!, lines.map(\.left).min()!)
        let right = max(lines.map { limit($0, onLeft: false) }.min()!, lines.map(\.right).max()!)

        switch draft.alignment {
        case .left: return min(middle(lines.map(\.start)), right)...right
        case .right: return left...lines.map(\.right).max()!
        case .centre:
            let middle = draft.middle
            let half = max(min(middle - left, right - middle), 1)
            return middle - half...middle + half
        }
    }

    // MARK: - One block

    private struct Draft {
        let block: Block
        let words: [String]
        var alignment: Alignment
        var size: Double
        var stroke: Double
        var group = 0
        var room: ClosedRange<Double> = 0...0
        var scale = 1.0
        /// Of the words and of a space, at full size.
        var widths: [Double] = []
        var space = 0.0

        init(_ block: Block) {
            self.block = block
            alignment = OverlayLayout.alignment(of: block.lines)
            size = OverlayLayout.middle(block.lines.map(\.fontSize))
            stroke = OverlayLayout.middle(block.lines.map(\.stroke))
            words = Self.words(of: block)
        }

        var weight: LineLook.Weight { LineLook.weight(ofStroke: stroke) }
        var middle: Double { block.lines.map(\.midX).reduce(0, +) / Double(block.lines.count) }
        private var slope: Double { block.lines.map(\.slope).reduce(0, +) / Double(block.lines.count) }

        /// Without the character that stood for an icon, if the translation
        /// kept it: the icon itself is still there. Never a whole word. An icon
        /// is not always read, and "Online betalen" starts with the same word
        /// in English.
        private static func words(of block: Block) -> [String] {
            var words = block.english.split(whereSeparator: \.isWhitespace).map(String.init)
            let dutch = block.source.split(whereSeparator: \.isWhitespace).map(String.init)
            if block.lines[0].iconBefore, words.count > 1, words[0].count == 1, words.first == dutch.first { words.removeFirst() }
            if block.lines[block.lines.count - 1].iconAfter, words.count > 1, words[words.count - 1].count == 1, words.last == dutch.last {
                words.removeLast()
            }

            // "€" at the end of one line and the amount on the next is read as
            // nothing followed by a number.
            for place in words.indices.dropLast().reversed() where ["€", "$", "£"].contains(words[place]) {
                words[place] += "\u{A0}" + words.remove(at: place + 1)
            }
            return words
        }

        mutating func measure(_ ruler: Ruler) {
            widths = words.map { ruler($0, size, weight) }
            space = max(ruler("n n", size, weight) - ruler("nn", size, weight), 0)
        }

        /// From one baseline to the next, as the Dutch had it.
        private var leading: Double {
            let lines = block.lines
            guard lines.count > 1 else { return 1.22 * size }
            let from = lines[0].left
            let apart = (lines[lines.count - 1].baseline(at: from) - lines[0].baseline) / Double(lines.count - 1)
            return apart > 0.9 * size && apart < 2.2 * size ? apart : 1.22 * size
        }

        /// The words of each line when it is this much smaller.
        private func wrapped(_ scale: Double) -> [[String]] {
            let width = room.upperBound - room.lowerBound + 0.5
            var lines: [[String]] = []
            var used = 0.0
            for (word, natural) in zip(words, widths) {
                let wide = natural * scale
                if !lines.isEmpty, used + space * scale + wide <= width {
                    lines[lines.count - 1].append(word)
                    used += space * scale + wide
                } else {
                    lines.append([word])
                    used = wide
                }
            }
            return lines
        }

        private func leading(_ count: Int, _ scale: Double) -> Double {
            count > block.lines.count ? min(leading, 1.22 * size) * scale : leading
        }

        /// The largest size at which it fits where the Dutch was: no higher
        /// than that was, or barely, and no word wider than the room.
        func largestScale() -> Double {
            let width = room.upperBound - room.lowerBound + 0.5
            let height = Double(block.lines.count - 1) * leading + 1.5 * size
            var scale = 1.0
            while scale > OverlayLayout.smallest {
                let count = wrapped(scale).count
                let needed = Double(count - 1) * leading(count, scale) + size * scale
                if count <= block.lines.count || needed <= height, (widths.max() ?? 0) * scale <= width { return scale }
                scale -= 0.02
            }
            return OverlayLayout.smallest
        }

        func run(_ ruler: Ruler) -> Run {
            let lines = wrapped(scale).map { $0.joined(separator: " ") }
            let final = size * scale
            let step = leading(lines.count, scale)

            // One line for one line stands on the same baseline. Smaller or
            // more, it is kept around the middle of what was there; fewer
            // lines of running text start where the Dutch did.
            let from = room.lowerBound
            let first = block.lines[0].baseline(at: from)
            let last = block.lines[block.lines.count - 1].baseline(at: from)
            let height = Double(lines.count - 1) * step
            let isMoved = lines.count > block.lines.count || alignment == .centre
            let baseline = (isMoved ? (first + last - height) / 2 : first) - 0.36 * (size - final)

            return Run(
                id: block.id,
                patches: block.lines.map(patch),
                lines: lines.enumerated().map { number, text in
                    let left: Double
                    switch alignment {
                    case .left: left = from
                    case .centre: left = middle - ruler(text, final, weight) / 2
                    case .right: left = room.upperBound - ruler(text, final, weight)
                    }
                    return Run.Line(
                        text: text, left: left,
                        baseline: baseline + Double(number) * step + slope * (left - from)
                    )
                },
                slope: slope,
                fontSize: final,
                weight: weight,
                colour: colour,
                underline: block.lines[0].underline.map {
                    .init(below: $0.below * scale, thickness: max(1, $0.thickness * scale))
                }
            )
        }

        private var colour: RGB {
            let line = block.lines[0]
            let paper = line.ground.at(line.midX, line.baseline(at: line.midX))
            return line.ink.distance(to: paper) > 60 ? line.ink : paper.readable
        }

        /// All of a line's ink and its soft edge, and nothing that stands
        /// beside it.
        private func patch(_ line: LineLook) -> Patch {
            let edge = max(2, 0.08 * line.fontSize)
            let left = line.left - min(edge, max(2, line.roomLeft / 2))
            let under = line.underline.map { line.baseline + $0.below + $0.thickness } ?? line.bottom
            let up = line.slope * (line.left - left)
            return Patch(
                left: left, right: line.right + min(edge, max(2, line.roomRight / 2)),
                top: line.top - edge - up, bottom: max(line.bottom, under) + edge - up,
                slope: line.slope, ground: line.ground
            )
        }
    }
}
