import SwiftUI

/// Everything between a picture coming in and someone closing the result, in
/// one place. The app shows it over whichever tab is open; the share-sheet
/// extension shows it over the Dutch app.
struct OverlayStage: View {

    @ObservedObject var presenter: OverlayPresenter
    var onClose: () -> Void

    var body: some View {
        // One view that changes, so the wait turns into the result instead of
        // one screen leaving and another arriving.
        if let snapshot = presenter.pending {
            OverlayViewerView(snapshot: snapshot, onDismiss: onClose)
        } else if let message = presenter.failure {
            TranslationFailureView(message: message, onDismiss: onClose)
        } else if let pictures = presenter.onDevice {
            OnDeviceRunView(pictures: pictures, presenter: presenter, onClose: onClose)
        } else {
            TranslationProgressView(
                progress: presenter.progress ?? .init(completed: 0, total: 1), onClose: onClose
            )
        }
    }
}
