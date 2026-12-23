import SwiftUI

/// The wait for a translation.
struct TranslationProgressView: View {
    let progress: OverlayPresenter.Progress
    var note: String?
    var onClose: () -> Void

    var body: some View {
        VStack(spacing: Theme.Space.xl) {
            // One screen has nothing to count, and a bar that sits at zero
            // looks stuck.
            if progress.total <= 1 {
                ProgressView()
                    .controlSize(.large)
            } else {
                ProgressView(value: progress.fraction)
                    .progressViewStyle(.linear)
                    .frame(maxWidth: 220)
            }

            VStack(spacing: Theme.Space.s) {
                Text(
                    progress.total <= 1
                        ? "Translating…"
                        : "Translating screen \(min(progress.completed + 1, progress.total)) of \(progress.total)"
                )
                .font(.callout)
                .monospacedDigit()
                .contentTransition(.numericText())

                if let note {
                    Text(note)
                        .font(Theme.Typeface.detail)
                        .foregroundStyle(.secondary)
                }
            }

            Button("Cancel", action: onClose)
                .font(.callout)
        }
        .multilineTextAlignment(.center)
        .padding(Theme.Space.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.Palette.page)
        .animation(Theme.Motion.quick, value: progress)
    }
}

/// Why there is no translation, and what can be done about it.
struct TranslationFailureView: View {
    let message: String
    var onDismiss: () -> Void

    var body: some View {
        VStack(spacing: Theme.Space.xl) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(.orange)
                .accessibilityHidden(true)

            Text(message)
                .font(.callout)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Button("Close", action: onDismiss)
                .buttonStyle(.borderedProminent)
        }
        .padding(Theme.Space.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.Palette.page)
    }
}
