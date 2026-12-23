import SwiftUI
import Combine
import NLLensCore

/// What is on the full-screen stage: a translated screen, the wait for one, or
/// why there is none.
///
/// An App Intent runs inside the app's own process, so a shared object is
/// enough — no URL scheme, no launch argument. It publishes rather than
/// storing a flag because the work may finish either before or after the
/// SwiftUI scene exists; publishing means the view reacts whenever the value
/// lands, in either order. The share-sheet extension has one of its own.
///
/// The type itself is not `@MainActor` — that would make even reading
/// `.shared` from a `View`'s property initializer an isolation question. The
/// mutating entry points are, which is where it actually matters.
final class OverlayPresenter: ObservableObject {

    static let shared = OverlayPresenter()

    /// How far through a run we are.
    struct Progress: Equatable {
        var completed: Int
        var total: Int

        var fraction: Double {
            total > 0 ? Double(completed) / Double(total) : 0
        }
    }

    /// Which run a result belongs to. Closing the stage ends the run, so an
    /// answer that arrives after someone gave up does not jump back up.
    typealias Run = UUID

    @Published private(set) var pending: LastResultStore.Snapshot?
    @Published private(set) var progress: Progress?
    @Published private(set) var failure: String?
    /// Pictures for Apple's translator, which only works from a view.
    @Published private(set) var onDevice: [IncomingPicture]?
    /// Pictures that arrived before the first-launch choice was made.
    @Published var waiting: [IncomingPicture]?

    private var current: Run?

    /// True while there is anything on the stage.
    var isActive: Bool { pending != nil || progress != nil || failure != nil || onDevice != nil }

    @MainActor
    func begin(total: Int) -> Run {
        clear()
        let run = Run()
        current = run
        progress = Progress(completed: 0, total: max(total, 1))
        return run
    }

    @MainActor
    func report(completed: Int, run: Run) {
        guard run == current, progress != nil else { return }
        progress?.completed = completed
    }

    @MainActor
    func present(_ snapshot: LastResultStore.Snapshot, run: Run) {
        guard run == current else { return }
        clear()
        current = run
        pending = snapshot
    }

    @MainActor
    func translateOnDevice(_ pictures: [IncomingPicture], run: Run) {
        guard run == current else { return }
        onDevice = pictures
    }

    /// From Apple's translator, whose view knows nothing of runs. If the stage
    /// was closed the view is gone, and so is the call.
    @MainActor
    func finishOnDevice(_ result: Result<LastResultStore.Snapshot, Error>, message: (Error) -> String) {
        guard onDevice != nil, let current else { return }
        switch result {
        case .success(let snapshot): present(snapshot, run: current)
        case .failure(let error): fail(message(error), run: current)
        }
    }

    /// Without a run, for what goes wrong before one starts.
    @MainActor
    func fail(_ message: String, run: Run? = nil) {
        guard run == nil || run == current else { return }
        clear()
        failure = message
    }

    @MainActor
    func dismiss() { clear() }

    @MainActor
    private func clear() {
        current = nil
        pending = nil
        progress = nil
        failure = nil
        onDevice = nil
    }
}
