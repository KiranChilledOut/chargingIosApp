import Foundation

/// What a run of text appears to be, judged by how tall it was on screen.
public enum TextRole: String, Sendable, Equatable {
    case heading
    case body
    case caption
}

/// Recovers document structure from the geometry OCR gives us.
///
/// Reading mode shows text rather than a picture of text, which means the
/// visual hierarchy of the original screen — what was a heading, what was
/// fine print — is otherwise thrown away, and a long screen becomes an
/// undifferentiated wall. So each block's letters are compared with what is
/// usual in the document.
///
/// Judged relatively rather than against fixed thresholds because the absolute
/// numbers vary with device and screenshot scale; what stays stable is that a
/// heading is markedly larger than the body around it.
public enum TypographyHints {

    /// Letters this many times the usual size make a heading.
    public static let headingRatio: Double = 1.25
    /// Below this, it reads as fine print.
    public static let captionRatio: Double = 0.78

    public static func roles(for blocks: [TranslatedBlock]) -> [Int: TextRole] {
        guard blocks.count > 2 else {
            // Too little to establish a baseline; treat everything as body
            // rather than inventing a hierarchy from two samples.
            return Dictionary(uniqueKeysWithValues: blocks.map { ($0.id, TextRole.body) })
        }

        // The size of its letters, or the height of its lines when nobody
        // measured them. Never the height of the block: a paragraph is as tall
        // as a heading, and used to be shown as one.
        func size(_ block: TranslatedBlock) -> Double {
            let measured = (block.lines ?? []).compactMap(\.look?.fontSize).sorted()
            return measured.isEmpty ? block.box.height / Double(max(block.lines?.count ?? 1, 1)) : measured[measured.count / 2]
        }
        let sizes = Dictionary(blocks.map { ($0.id, size($0)) }, uniquingKeysWith: { first, _ in first })
        let heights = blocks.flatMap { [Double](repeating: sizes[$0.id]!, count: max($0.lines?.count ?? 1, 1)) }.sorted()
        let median = heights[heights.count / 2]
        guard median > 0 else {
            return Dictionary(uniqueKeysWithValues: blocks.map { ($0.id, TextRole.body) })
        }

        var roles: [Int: TextRole] = [:]
        for block in blocks {
            let ratio = sizes[block.id]! / median
            if ratio >= headingRatio {
                roles[block.id] = .heading
            } else if ratio <= captionRatio {
                roles[block.id] = .caption
            } else {
                roles[block.id] = .body
            }
        }
        return roles
    }

    /// The whole document as plain text, for copying out.
    ///
    /// Headings get a blank line before them so the structure survives being
    /// pasted somewhere with no formatting.
    public static func plainText(
        for blocks: [TranslatedBlock],
        includingSource: Bool = false
    ) -> String {
        let roles = roles(for: blocks)
        var lines: [String] = []

        for block in blocks {
            if roles[block.id] == .heading, !lines.isEmpty {
                lines.append("")
            }
            if includingSource, block.sourceText != block.translatedText {
                lines.append("\(block.translatedText)  [\(block.sourceText)]")
            } else {
                lines.append(block.translatedText)
            }
        }
        return lines.joined(separator: "\n")
    }
}
