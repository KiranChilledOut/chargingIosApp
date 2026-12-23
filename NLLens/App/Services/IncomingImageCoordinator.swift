import UIKit

/// Handles pictures opened in the app from the system share sheet.
///
/// The share sheet offers two ways in. "Translate to English" is the
/// extension, which shows the result over whatever is open. This is the other
/// one, the app's own icon, for going on to the rest of NL Lens afterwards. It
/// works because the app declares itself a viewer of images.
@MainActor
final class IncomingImageCoordinator {

    static let shared = IncomingImageCoordinator()

    private var buffered: [UIImage] = []
    private var drainTask: Task<Void, Never>?

    /// Sharing several screenshots at once delivers them as separate calls in
    /// quick succession, so they are collected before processing — otherwise
    /// three shared screenshots would start three translations that each
    /// overwrite the last, instead of one stitched document.
    private let coalescingWindow: Duration = .milliseconds(400)

    private init() {}

    func handle(url: URL) {
        let image = Self.loadImage(at: url)
        Self.discardInboxCopy(at: url)
        guard let image else {
            // Says that it could not be read, instead of nothing at all.
            Task { await TranslationRun.start([UIImage]()) }
            return
        }

        buffered.append(image)
        drainTask?.cancel()
        drainTask = Task { [weak self, coalescingWindow] in
            try? await Task.sleep(for: coalescingWindow)
            guard !Task.isCancelled else { return }
            await self?.drain()
        }
    }

    private func drain() async {
        let images = buffered
        buffered.removeAll()
        guard !images.isEmpty else { return }
        await TranslationRun.start(images)
    }

    // MARK: - Files

    private static func loadImage(at url: URL) -> UIImage? {
        // Shared files arrive copied into the app's Inbox, so no scope is
        // needed; opening in place does need one. Ask either way and only
        // release what was granted.
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return Picture.load(contentsOf: url)
    }

    /// Inbox copies are ours to clean up; left alone they accumulate for the
    /// life of the install.
    private static func discardInboxCopy(at url: URL) {
        guard url.path.contains("/Inbox/") else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
