import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// "Translate to English" in the share sheet.
///
/// iOS puts this over whatever is open, full screen, and takes it away again
/// when it is closed, so the Dutch app is never left. What it shows is the
/// same stage the app has: the same viewer, with explaining and asking in it.
@objc(ActionViewController)
final class ActionViewController: UIViewController {

    private let presenter = OverlayPresenter.shared

    override func viewDidLoad() {
        super.viewDidLoad()
        #if DEBUG
        // Before anything asks how the AI is reached.
        Demo.continueInExtension()
        #endif
        Headroom.watch()
        view.backgroundColor = .systemBackground

        let stage = UIHostingController(rootView: ExtensionStage(presenter: presenter) { [weak self] in
            self?.close()
        })
        addChild(stage)
        stage.view.frame = view.bounds
        stage.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(stage.view)
        stage.didMove(toParent: self)

        Task { await start() }
    }

    private func start() async {
        let pictures = await SharedPictures.load(from: extensionContext)
        guard !pictures.isEmpty else {
            presenter.fail("There was no picture in what you shared. Take a screenshot and share that.")
            return
        }
        await TranslationRun.start(pictures)
    }

    private func close() {
        presenter.dismiss()
        SharedPictures.forget()
        extensionContext?.completeRequest(returningItems: nil)
    }
}

/// Links behave differently here: an extension may not send anyone to Safari,
/// so a source opens on top instead.
private struct ExtensionStage: View {
    @ObservedObject var presenter: OverlayPresenter
    var onClose: () -> Void

    @State private var page: Page?

    private struct Page: Identifiable {
        let url: URL
        var id: URL { url }
    }

    var body: some View {
        OverlayStage(presenter: presenter, onClose: onClose)
            .environment(\.openURL, OpenURLAction { url in
                guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return .discarded }
                page = Page(url: url)
                return .handled
            })
            .sheet(item: $page) { page in
                WebPageView(url: page.url).ignoresSafeArea()
            }
    }
}

/// The pictures someone chose before tapping Share, kept as files until each
/// one's turn comes.
private enum SharedPictures {

    /// As many screenshots as make sense as one document.
    private static let most = 10

    private static let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("Shared", isDirectory: true)

    @MainActor
    static func load(from context: NSExtensionContext?) async -> [IncomingPicture] {
        // What an earlier share left, if iOS ended it before it could tidy up.
        forget()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let providers = (context?.inputItems ?? [])
            .compactMap { $0 as? NSExtensionItem }
            .flatMap { $0.attachments ?? [] }
            .filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }

        var pictures: [IncomingPicture] = []
        for provider in providers.prefix(most) {
            if let file = await file(from: provider) { pictures.append(.file(file)) }
        }
        return pictures
    }

    static func forget() { try? FileManager.default.removeItem(at: folder) }

    /// Two ways of asking, because apps have two ways of sharing. A file or
    /// data comes with the first. An app that shares a picture it has in
    /// memory only answers the second, and then with whatever it likes.
    @MainActor
    private static func file(from provider: NSItemProvider) async -> URL? {
        let type = UTType.image.identifier
        let copy: URL? = await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                // Taken now: the file is gone when this returns.
                continuation.resume(returning: url.flatMap { from in
                    keep { try FileManager.default.copyItem(at: from, to: $0) }
                })
            }
        }
        if let copy { return copy }

        return await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: type, options: nil) { item, _ in
                let kept: URL?
                switch item {
                case let from as URL: kept = keep { try FileManager.default.copyItem(at: from, to: $0) }
                case let data as Data: kept = keep { try data.write(to: $0) }
                case let image as UIImage: kept = keep { try image.jpegData(compressionQuality: 0.95)?.write(to: $0) }
                default: kept = nil
                }
                continuation.resume(returning: kept)
            }
        }
    }

    /// A file of our own with a picture in it, or nil when what came was
    /// something else.
    private static func keep(_ write: (URL) throws -> Void) -> URL? {
        let file = folder.appendingPathComponent(UUID().uuidString)
        guard (try? write(file)) != nil, Picture.isOne(at: file) else {
            try? FileManager.default.removeItem(at: file)
            return nil
        }
        return file
    }
}
