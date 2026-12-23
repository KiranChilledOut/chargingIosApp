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
        let images = await SharedPictures.load(from: extensionContext)
        guard !images.isEmpty else {
            presenter.fail("There was no picture in what you shared. Take a screenshot and share that.")
            return
        }
        await TranslationRun.start(images)
    }

    private func close() {
        presenter.dismiss()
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

/// The pictures someone chose before tapping Share.
private enum SharedPictures {

    /// As many screenshots as make sense as one document, and as fit in the
    /// memory an extension gets.
    private static let most = 10

    @MainActor
    static func load(from context: NSExtensionContext?) async -> [UIImage] {
        let providers = (context?.inputItems ?? [])
            .compactMap { $0 as? NSExtensionItem }
            .flatMap { $0.attachments ?? [] }
            .filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }

        var images: [UIImage] = []
        for provider in providers.prefix(most) {
            if let image = await load(provider) { images.append(image) }
        }
        return images
    }

    /// Apps hand a picture over as a file, as data or as an image object,
    /// depending on the app. All three are asked for.
    @MainActor
    private static func load(_ provider: NSItemProvider) async -> UIImage? {
        if let data = await data(from: provider), let image = Picture.load(data) { return image }
        guard provider.canLoadObject(ofClass: UIImage.self) else { return nil }
        return await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: UIImage.self) { object, _ in
                continuation.resume(returning: object as? UIImage)
            }
        }
    }

    @MainActor
    private static func data(from provider: NSItemProvider) async -> Data? {
        await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }
}
