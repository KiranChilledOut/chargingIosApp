import UIKit
import NLLensCore

/// Draws the English back onto the screenshot, in the place the Dutch was.
///
/// The alternative — a list of translated strings — loses the thing that makes
/// a screen readable, which is knowing which label belongs to which control.
///
/// What goes where is decided in the core, by `OverlayLayout`, from what
/// `LineLook` measured of the Dutch. This is the part that needs a phone: its
/// fonts, and a canvas.
public enum OverlayRenderer {

    public static func render(image: UIImage, blocks: [TranslatedBlock]) -> UIImage {
        guard let pixels = image.cgImage else { return image }

        // Runs whose text did not change — numbers, prices, brand names — keep
        // their original pixels. Nothing drawn could be a better likeness.
        let changed = blocks.compactMap { block -> OverlayLayout.Block? in
            let looks = (block.lines ?? []).compactMap(\.look)
            guard block.translatedText != block.sourceText, !looks.isEmpty, looks.count == block.lines?.count else { return nil }
            return .init(id: block.id, source: block.sourceText, english: block.translatedText, lines: looks)
        }
        guard !changed.isEmpty else { return image }

        let size = CGSize(width: pixels.width, height: pixels.height)
        // Letters are set wider and heavier at the size of a label than at the
        // size of a poster. So text is set at the size it had on the phone and
        // then enlarged, and not at three times that size.
        let scale = max(1, (size.width / 400).rounded())
        func font(_ pixels: Double, _ weight: LineLook.Weight) -> UIFont {
            .systemFont(ofSize: pixels / scale, weight: weight.asUIFont)
        }

        let runs = OverlayLayout.plan(changed, width: size.width) { text, fontSize, weight in
            (text as NSString).size(withAttributes: [.font: font(fontSize, weight)]).width * scale
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        // The range the colours were measured in, and half the memory.
        format.preferredRange = .standard

        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            image.draw(in: CGRect(origin: .zero, size: size))
            for patch in runs.flatMap(\.patches) {
                guard let (x, y, painted) = patch.painted(), let picture = painted.image else { continue }
                UIImage(cgImage: picture).draw(at: CGPoint(x: x, y: y))
            }
            for run in runs {
                draw(run, font: font(run.fontSize, run.weight), scale: scale, in: context.cgContext)
            }
        }
    }

    private static func draw(_ run: OverlayLayout.Run, font: UIFont, scale: CGFloat, in context: CGContext) {
        let colour = UIColor(run.colour)
        for line in run.lines {
            let text = NSAttributedString(string: line.text, attributes: [.font: font, .foregroundColor: colour])
            context.saveGState()
            context.translateBy(x: line.left, y: line.baseline)
            context.rotate(by: atan(run.slope))
            context.scaleBy(x: scale, y: scale)
            text.draw(at: CGPoint(x: 0, y: -font.ascender))
            if let underline = run.underline {
                colour.setFill()
                UIRectFill(CGRect(
                    x: 0, y: underline.below / scale, width: text.size().width, height: underline.thickness / scale
                ))
            }
            context.restoreGState()
        }
    }
}

private extension LineLook.Weight {
    var asUIFont: UIFont.Weight {
        switch self {
        case .regular: return .regular
        case .semibold: return .semibold
        case .bold: return .bold
        }
    }
}

private extension UIColor {
    convenience init(_ colour: RGB) {
        self.init(red: colour.red / 255, green: colour.green / 255, blue: colour.blue / 255, alpha: 1)
    }
}

// MARK: - Pixels in and out

extension Pixels {

    /// Colours are compared and copied in this one, whatever the picture's own
    /// is. Screenshots come in a wider one.
    private static let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    /// A strip of a picture, over its full width.
    init?(rows: Range<Int>, of picture: CGImage) {
        let area = CGRect(x: 0, y: rows.lowerBound, width: picture.width, height: rows.count)
        guard !rows.isEmpty, let strip = picture.cropping(to: area) else { return nil }

        var bytes = [UInt8](repeating: 0, count: picture.width * rows.count * 4)
        let isDrawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: picture.width, height: rows.count,
                bitsPerComponent: 8, bytesPerRow: picture.width * 4, space: Self.space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.interpolationQuality = .none
            context.draw(strip, in: CGRect(x: 0, y: 0, width: picture.width, height: rows.count))
            return true
        }
        guard isDrawn else { return nil }
        self.init(width: picture.width, height: rows.count, bytes: bytes)
    }

    var image: CGImage? {
        CGDataProvider(data: Data(bytes) as CFData).flatMap {
            CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                space: Self.space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: $0, decode: nil, shouldInterpolate: false, intent: .defaultIntent
            )
        }
    }
}
