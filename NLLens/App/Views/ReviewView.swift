import AVFoundation
import SwiftUI
import PhotosUI
import NLLensCore

/// The last translated screen, with every pair correctable, and the ways to
/// translate another.
///
/// Correcting here is the point: a wrong translation of a label you see daily
/// is worth fixing once, and a pinned correction then outranks the model
/// forever and costs nothing to serve.
struct ReviewView: View {

    @State private var snapshot: LastResultStore.Snapshot?
    @State private var showingOriginal = false
    @State private var editing: TranslatedBlock?
    @State private var isLoading = true
    @State private var pickedItem: PhotosPickerItem?
    @State private var showingCamera = false
    @State private var cameraRefused = false
    @State private var errorMessage: String?
    @State private var viewing: Viewing?
    @ObservedObject private var presenter = OverlayPresenter.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    /// The last screen, opened again, and its place in History.
    private struct Viewing: Identifiable {
        let id = UUID()
        let snapshot: LastResultStore.Snapshot
        let entry: ArchiveEntry?
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    // Above the fold in every state: burying the reason under
                    // the empty state looks like nothing happened at all.
                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(.orange)
                    }

                    if isLoading {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    } else if let snapshot {
                        content(for: snapshot)
                    } else {
                        StartView(pickedItem: $pickedItem, onCamera: openCamera, onExample: tryExample)
                    }
                }
                .padding()
            }
            .navigationTitle(snapshot == nil ? "NL Lens" : "Last Screen")
            .toolbar {
                if snapshot?.originalImage != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            showingOriginal.toggle()
                        } label: {
                            Image(systemName: showingOriginal
                                  ? "eye.fill" : "eye")
                        }
                        .accessibilityLabel(
                            showingOriginal ? "Show translation" : "Show original"
                        )
                    }
                }
                // The start screen has these as buttons with words on them.
                if snapshot != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        PhotosPicker(selection: $pickedItem, matching: .images) {
                            Image(systemName: "photo.badge.plus")
                        }
                        .accessibilityLabel("Translate a picture from Photos")
                    }
                    if CameraPicker.isAvailable {
                        ToolbarItem(placement: .topBarLeading) {
                            Button(action: openCamera) {
                                Image(systemName: "camera")
                            }
                            .accessibilityLabel("Photograph a letter or sign to translate")
                        }
                    }
                }
            }
            .onChange(of: pickedItem) { _, item in
                guard let item else { return }
                Task { await translatePicked(item) }
            }
            .fullScreenCover(isPresented: $showingCamera) {
                CameraPicker { image in
                    Task { await TranslationRun.start([image]) }
                }
                .ignoresSafeArea()
            }
            .fullScreenCover(item: $viewing) { opened in
                OverlayViewerView(snapshot: opened.snapshot, entry: opened.entry) {
                    viewing = nil
                    Task { await reload() }
                }
            }
            .alert("NL Lens may not use the camera", isPresented: $cameraRefused) {
                Button("Open Settings") {
                    if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Allow it in Settings to photograph a letter. A photo you already have works too.")
            }
            .sheet(item: $editing) { block in
                CorrectionSheet(
                    sourceText: block.sourceText,
                    translatedText: block.translatedText
                ) { corrected in
                    await applyCorrection(for: block, to: corrected)
                }
            }
            .task { await reload() }
            .refreshable { await reload() }
            // The share-sheet extension may have translated something while
            // this was in the background.
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await reload() } }
            }
            .onChange(of: presenter.isActive) { _, active in
                if !active { Task { await reload() } }
            }
        }
    }

    @ViewBuilder
    private func content(for snapshot: LastResultStore.Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if let image = showingOriginal
                ? snapshot.originalImage : snapshot.renderedImage {
                Button {
                    viewing = Viewing(snapshot: snapshot, entry: ArchiveStore.entry(for: snapshot.pairs))
                } label: {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.medium))
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.Radius.medium)
                                .strokeBorder(.quaternary)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open full screen, to read, explain or ask about it")
            }

            Text(showingOriginal ? "Original" : "Translated")
                .font(.caption)
                .foregroundStyle(.secondary)

            let changed = snapshot.pairs.filter { $0.translatedText != $0.sourceText }
            if !changed.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Tap any line to correct it")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 6)

                    ForEach(changed) { block in
                        Button {
                            editing = block
                        } label: {
                            PairRow(block: block)
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                }
            }
        }
    }

    private func reload() async {
        snapshot = LastResultStore.load()
        isLoading = false
    }

    /// iOS asks the first time. After a no its camera opens all the same,
    /// black and without a word, so the word is here.
    private func openCamera() {
        Task {
            if await AVCaptureDevice.requestAccess(for: .video) {
                showingCamera = true
            } else {
                cameraRefused = true
            }
        }
    }

    private func tryExample() {
        guard let example = UIImage(named: "Example") else { return }
        Task { await TranslationRun.start([example]) }
    }

    private func translatePicked(_ item: PhotosPickerItem) async {
        errorMessage = nil
        defer { pickedItem = nil }
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = Picture.load(data) else {
            errorMessage = "That picture could not be read."
            return
        }
        await TranslationRun.start([image])
    }

    private func applyCorrection(for block: TranslatedBlock, to corrected: String) async {
        await Corrections.pin(source: block.sourceText, to: corrected)

        // Reflect the fix immediately rather than waiting for the next run.
        guard let index = snapshot?.pairs.firstIndex(where: { $0.id == block.id }) else { return }
        snapshot?.pairs[index].translatedText = corrected
        snapshot?.pairs[index].fromCache = true
    }
}

private struct PairRow: View {
    let block: TranslatedBlock

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(block.sourceText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(block.translatedText)
                    .font(.body)
            }
            Spacer()
            Image(systemName: "pencil")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
        .padding(.vertical, 8)
    }
}

/// Before the first translation: what to do, with something to do it to.
private struct StartView: View {
    @Binding var pickedItem: PhotosPickerItem?
    var onCamera: () -> Void
    var onExample: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            Text("Point it at Dutch and read it in English.")
                .font(.title3)
                .foregroundStyle(.secondary)

            VStack(spacing: Theme.Space.m) {
                Button(action: onExample) {
                    Label("Try an example", systemImage: "sparkles")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                PhotosPicker(selection: $pickedItem, matching: .images) {
                    Label("Choose a picture", systemImage: "photo")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                // Left out where there is no camera, rather than shown and
                // then failing.
                if CameraPicker.isAvailable {
                    Button(action: onCamera) {
                        Label("Photograph a letter", systemImage: "camera")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .controlSize(.large)
            .buttonBorderShape(.roundedRectangle(radius: Theme.Radius.medium))

            LabeledSection(title: "From any other app", systemImage: "square.and.arrow.up") {
                ShareSheetSteps()
            }
            .cardSurface()

            NavigationLink {
                SetupGuideView()
            } label: {
                Label("Faster still: tap the back of your iPhone", systemImage: "hand.tap")
            }
            .font(.callout)
        }
    }
}
