import SwiftUI
import NLLensCore

/// Every screen you have translated, searchable in English.
struct HistoryView: View {

    @State private var entries: [ArchiveEntry] = []
    @State private var query = ""
    @State private var opened: ArchiveEntry?
    @State private var confirmingClear = false
    @Environment(\.scenePhase) private var scenePhase

    private var results: [ArchiveEntry] {
        ArchiveStore.search(query, in: entries)
    }

    var body: some View {
        NavigationStack {
            Group {
                if entries.isEmpty {
                    ContentUnavailableView(
                        "Nothing saved yet",
                        systemImage: "clock.arrow.circlepath",
                        description: Text("Screens you translate are kept here, searchable in English.")
                    )
                } else if results.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    list
                }
            }
            .navigationTitle("History")
            .toolbar {
                if !entries.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Clear", role: .destructive) { confirmingClear = true }
                    }
                }
            }
            .searchable(text: $query, prompt: "Search in English or Dutch")
            .confirmationDialog(
                "Delete everything saved?",
                isPresented: $confirmingClear,
                titleVisibility: .visible
            ) {
                Button("Delete All", role: .destructive) {
                    ArchiveStore.deleteAll()
                    reload()
                }
            } message: {
                Text("Every saved screen and conversation will be lost.")
            }
            .fullScreenCover(item: $opened) { entry in
                ArchivedScreenView(entry: entry) {
                    opened = nil
                    reload()
                }
            }
            .task { reload() }
            .refreshable { reload() }
            // The share-sheet extension may have added something meanwhile.
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { reload() }
            }
        }
    }

    private var list: some View {
        List {
            ForEach(results) { entry in
                Button {
                    opened = entry
                } label: {
                    HistoryRow(entry: entry)
                }
                .buttonStyle(.plain)
                .swipeActions {
                    Button("Delete", role: .destructive) {
                        ArchiveStore.delete(entry)
                        reload()
                    }
                }
            }
        }
        .listStyle(.plain)
    }

    private func reload() {
        entries = ArchiveStore.all()
    }
}

private struct HistoryRow: View {
    let entry: ArchiveEntry

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            thumbnail

            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(entry.title)
                    .font(Theme.Typeface.reading)
                    .lineLimit(2)
                    // The line under a row starts here. Left to itself it
                    // starts at the number of questions.
                    .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }

                HStack(spacing: Theme.Space.s) {
                    Text(entry.createdAt, format: .dateTime.day().month().hour().minute())
                    if entry.questionCount > 0 {
                        Label("\(entry.questionCount)", systemImage: "bubble.left")
                    }
                }
                .font(Theme.Typeface.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, Theme.Space.xs)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let image = ArchiveStore.thumbnail(for: entry) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 44, height: 58)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.small)
                        .strokeBorder(Theme.Palette.hairline, lineWidth: 0.5)
                )
        } else {
            RoundedRectangle(cornerRadius: Theme.Radius.small)
                .fill(Theme.Palette.surface)
                .frame(width: 44, height: 58)
                .overlay(
                    Image(systemName: "doc.text")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                )
        }
    }
}

/// Reopens an archived screen as it was left: the image, the text and the
/// conversation, which goes on from there.
private struct ArchivedScreenView: View {
    let entry: ArchiveEntry
    var onDismiss: () -> Void

    var body: some View {
        OverlayViewerView(
            snapshot: LastResultStore.Snapshot(
                renderedImage: ArchiveStore.image(for: entry),
                originalImage: nil,
                pairs: pairs,
                createdAt: entry.createdAt
            ),
            entry: entry,
            onDismiss: onDismiss
        )
    }

    /// The archive keeps text, not geometry, so the blocks are reconstructed
    /// flat. Reading and asking work. Drawing an overlay does not, and nor does
    /// explaining: that needs the Dutch picture, which is not kept.
    private var pairs: [TranslatedBlock] {
        let english = entry.englishText.components(separatedBy: "\n")
        let dutch = entry.dutchText.components(separatedBy: "\n")

        return english.enumerated().map { index, line in
            TranslatedBlock(
                id: index,
                sourceText: index < dutch.count ? dutch[index] : line,
                translatedText: line,
                box: BoundingBox(
                    x: 0, y: Double(index) * 0.04, width: 1, height: 0.03
                ),
                fromCache: true
            )
        }
    }
}
