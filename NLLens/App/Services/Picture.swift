import ImageIO
import NLLensCore
import UIKit

/// A picture waiting its turn.
///
/// Opened, a screenshot takes 13 MB and a photo more, and iOS ends the
/// share-sheet extension at about 120. So what is shared waits as files, and
/// is opened one at a time.
enum IncomingPicture {
    case image(UIImage)
    case file(URL)

    /// Upright, and no larger than `Picture.mostPixels`. Nil when it is not a
    /// picture after all.
    func open() -> UIImage? {
        switch self {
        case .image(let image): return Picture.upright(image)
        case .file(let url): return Picture.load(contentsOf: url)
        }
    }
}

/// Pictures on their way in, and on their way out.
enum Picture {

    /// Every iPhone's screenshot fits as it is, and a photo of a letter stays
    /// sharp enough for small print. A camera's full size is many times this.
    ///
    /// Counted in pixels rather than by the longest side: a page joined into
    /// one tall picture would be shrunk until nobody could read it.
    static let mostPixels: CGFloat = BuildSettings.isExtension ? 4_400_000 : 12_000_000

    // MARK: - In

    static func load(_ data: Data) -> UIImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap(decode)
    }

    static func load(contentsOf url: URL) -> UIImage? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap(decode)
    }

    /// Whether there is a picture in a file, without opening it.
    static func isOne(at url: URL) -> Bool {
        CGImageSourceCreateWithURL(url as CFURL, nil).map { CGImageSourceGetCount($0) > 0 } ?? false
    }

    /// Decodes straight to the size wanted, so a large photo is never in
    /// memory whole, and turned the right way up.
    private static func decode(_ source: CGImageSource) -> UIImage? {
        let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        func number(_ key: CFString) -> CGFloat? { (facts[key] as? NSNumber).map { CGFloat(truncating: $0) } }
        guard let width = number(kCGImagePropertyPixelWidth),
              let height = number(kCGImagePropertyPixelHeight) else { return nil }

        let ratio = shrinking(width, height)
        if ratio == 1, (number(kCGImagePropertyOrientation) ?? 1) == 1 {
            let options = [kCGImageSourceShouldCacheImmediately: true]
            return CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: (max(width, height) * ratio).rounded(),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            .map { UIImage(cgImage: $0) }
    }

    /// One pixel per point, upright, and no larger than `mostPixels`.
    ///
    /// A photo from the camera is stored lying on its side with a note saying
    /// so. Everything that reads the pixels directly, text recognition
    /// included, sees it lying down, so it is turned before anything starts.
    static func upright(_ image: UIImage) -> UIImage {
        let width = image.size.width * image.scale
        let height = image.size.height * image.scale
        let ratio = shrinking(width, height)
        if ratio == 1, image.imageOrientation == .up, let pixels = image.cgImage {
            return UIImage(cgImage: pixels)
        }
        return draw(image, size: CGSize(width: width * ratio, height: height * ratio)) { _ in }
    }

    private static func shrinking(_ width: CGFloat, _ height: CGFloat) -> CGFloat {
        min(1, (mostPixels / max(width * height, 1)).squareRoot())
    }

    /// The same picture, compressed until someone looks at it. For the
    /// extension, where an open one that nobody sees is a tenth of all there
    /// is.
    static func resting(_ image: UIImage) -> UIImage {
        guard BuildSettings.isExtension, let data = image.jpegData(compressionQuality: 0.9) else { return image }
        return UIImage(data: data) ?? image
    }

    // MARK: - Out

    enum Failure: Error, LocalizedError {
        case unreadable
        var errorDescription: String? { "That picture could not be read." }
    }

    /// The picture as Explain and the scam check send it: personal details
    /// covered, and no larger than a model needs.
    ///
    /// Throws rather than send one it could not check first.
    static func forAI(_ image: UIImage, policy: Redactor.Policy) throws -> String {
        guard let pixels = image.cgImage else { throw Failure.unreadable }
        let details = try VisionOCR.personalDetails(in: pixels, policy: policy)

        let ratio = min(1, 2000 / CGFloat(max(pixels.width, pixels.height, 1)))
        let size = CGSize(width: CGFloat(pixels.width) * ratio, height: CGFloat(pixels.height) * ratio)
        let covered = draw(image, size: size) { bounds in
            for detail in details {
                let area = CGRect(
                    x: detail.box.x * bounds.width, y: detail.box.y * bounds.height,
                    width: detail.box.width * bounds.width, height: detail.box.height * bounds.height
                ).insetBy(dx: -4, dy: -3)
                UIColor.black.setFill()
                UIRectFill(area)
                // Named, so the model can still say "your account number"
                // instead of wondering what the black bar is.
                let font = UIFont.boldSystemFont(ofSize: max(8, min(area.height * 0.6, 40)))
                (detail.kind.rawValue as NSString).draw(
                    in: area.insetBy(dx: 4, dy: max(0, (area.height - font.lineHeight) / 2)),
                    withAttributes: [.font: font, .foregroundColor: UIColor.white]
                )
            }
        }
        guard let jpeg = covered.jpegData(compressionQuality: 0.6) else { throw Failure.unreadable }
        return jpeg.base64EncodedString()
    }

    private static func draw(_ image: UIImage, size: CGSize, then finish: (CGRect) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let whole = CGSize(width: max(1, size.width.rounded()), height: max(1, size.height.rounded()))
        return UIGraphicsImageRenderer(size: whole, format: format).image { _ in
            let bounds = CGRect(origin: .zero, size: whole)
            image.draw(in: bounds)
            finish(bounds)
        }
    }
}
