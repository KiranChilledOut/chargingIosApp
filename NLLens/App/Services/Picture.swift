import ImageIO
import NLLensCore
import UIKit

/// Pictures on their way in, and on their way out.
enum Picture {

    /// Larger than any screenshot, and enough to read a page of small print.
    /// A camera's full size is many times this, and the share-sheet extension
    /// is ended by iOS if it uses more than about 120 MB.
    static let longestSide: CGFloat = BuildSettings.isExtension ? 3000 : 4096

    // MARK: - In

    static func load(_ data: Data) -> UIImage? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap(decode)
    }

    static func load(contentsOf url: URL) -> UIImage? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap(decode)
    }

    /// Decodes straight to the size wanted, so a large photo is never in
    /// memory whole, and turned the right way up.
    private static func decode(_ source: CGImageSource) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: longestSide,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            .map { UIImage(cgImage: $0) }
    }

    /// One pixel per point, upright, and no larger than `longestSide`.
    ///
    /// A photo from the camera is stored lying on its side with a note saying
    /// so. Everything that reads the pixels directly, text recognition
    /// included, sees it lying down, so it is turned before anything starts.
    static func upright(_ image: UIImage) -> UIImage {
        let width = image.size.width * image.scale
        let height = image.size.height * image.scale
        let ratio = min(1, longestSide / max(width, height, 1))
        if ratio == 1, image.imageOrientation == .up, let pixels = image.cgImage {
            return UIImage(cgImage: pixels)
        }
        return draw(image, size: CGSize(width: width * ratio, height: height * ratio)) { _ in }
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
