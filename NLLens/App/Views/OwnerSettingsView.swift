#if OWNER_BUILD
import LinkPresentation
import SwiftUI
import NLLensCore

/// Your own keys and models, in a build run from Xcode.
///
/// None of this is in the App Store version: not hidden, not compiled. There
/// the keys are on your server, where only you can set them.
struct OwnerSettingsView: View {

    @State private var apiKey = ""
    @State private var hasKey = !Keychain.key(for: .nebius).isEmpty
    @State private var searchKey = ""
    @State private var searchKeyWarning: String?
    @State private var keyCheck: TavilyKeyCheck?
    @State private var isCheckingKey = false
    /// Masked, and read from the keychain rather than the field — the field
    /// starts empty on every launch, so it cannot show what is actually saved.
    @State private var storedKeyPreview = TavilyClient.preview(of: Keychain.key(for: .tavily))
    @State private var textModel = AppEnvironment.shared.textModel
    @State private var visionModel = AppEnvironment.shared.visionModel
    @State private var textBackups = AppEnvironment.shared.textBackups
    @State private var visionBackups = AppEnvironment.shared.visionBackups
    @State private var availableModels: [ModelInfo] = []
    @State private var isLoadingModels = false
    @State private var modelError: String?
    @State private var savedConfirmation = false
    @State private var sharingExample = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Server", value: BuildSettings.relay?.host() ?? "None in this build")
                LabeledContent("Used now", value: hasKey ? "The key below" : "The server")
            } footer: {
                Text("A key below is used instead of the server, on this phone only. Remove it to use NL Lens exactly as everyone else does.")
            }

            Section {
                Button("Share the example picture") { sharingExample = true }
                if let least = Headroom.least {
                    LabeledContent("Memory left, at the tightest", value: "\(least) MB")
                }
            } footer: {
                Text("A quick way to try Translate to English in the share sheet. iOS gives it about 120 MB and closes it when that runs out, so this is worth a look after sharing several pictures.")
            }

            Section {
                SecureField("Nebius API key", text: $apiKey)
                    .textContentType(.password)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)

                Button("Save key") {
                    savedConfirmation = Keychain.set(apiKey, for: .nebius)
                    hasKey = !Keychain.key(for: .nebius).isEmpty
                    apiKey = ""
                }
                .disabled(apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if hasKey {
                    Button("Remove key", role: .destructive) {
                        Keychain.delete(.nebius)
                        hasKey = false
                    }
                }
            } header: {
                Text("Nebius Token Factory")
            } footer: {
                Text("Kept in this phone's keychain, never in a file.")
            }

            Section {
                SecureField("Tavily API key", text: $searchKey)
                    .textContentType(.password)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)

                Button("Save search key") {
                    // Accepts the MCP URL as well as the bare key; the
                    // URL is what Tavily gives you, so it is what gets
                    // pasted.
                    let normalized = TavilyClient.normalizeKey(searchKey)
                    let stored = Keychain.set(normalized, for: .tavily)
                    searchKey = normalized
                    keyCheck = nil

                    // Read back rather than echoing what was sent: the
                    // preview is only useful if it shows what is actually
                    // in the keychain.
                    storedKeyPreview = TavilyClient.preview(of: Keychain.key(for: .tavily))

                    if !stored {
                        searchKeyWarning = "The keychain refused to save that. Try again."
                    } else if !TavilyClient.looksLikeKey(normalized) {
                        searchKeyWarning = "That does not look like a Tavily key — they start with tvly-."
                    } else {
                        searchKeyWarning = nil
                    }
                    savedConfirmation = stored
                }
                .disabled(searchKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if let searchKeyWarning {
                    Label(searchKeyWarning, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }

                LabeledContent("Saved key", value: storedKeyPreview)
                    .font(.callout)
                    .foregroundStyle(.secondary)

                Button {
                    Task { await checkSearchKey() }
                } label: {
                    HStack(spacing: 8) {
                        Text("Test key")
                        if isCheckingKey {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .disabled(isCheckingKey)

                if let keyCheck {
                    KeyCheckRow(check: keyCheck)
                }
            } header: {
                Text("Web search")
            } footer: {
                Text("Only used together with a Nebius key above. Paste either the key or the whole MCP URL — the key is pulled out of it.")
            }

            if hasKey {
                Section {
                    if availableModels.isEmpty {
                        LabeledContent("Text model", value: textModel)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        LabeledContent("Vision model", value: visionModel)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else {
                        Picker("Text model", selection: $textModel) {
                            ForEach(availableModels) { model in
                                Text(model.id).tag(model.id)
                            }
                        }
                        BackupPicker(
                            title: "Text backup",
                            models: availableModels,
                            exclude: textModel,
                            selection: $textBackups
                        )

                        Picker("Vision model", selection: $visionModel) {
                            ForEach(availableModels) { model in
                                Text(model.id).tag(model.id)
                            }
                        }
                        BackupPicker(
                            title: "Vision backup",
                            models: availableModels,
                            exclude: visionModel,
                            selection: $visionBackups
                        )
                    }

                    Button {
                        Task { await loadModels() }
                    } label: {
                        HStack {
                            Text("Load models from Nebius")
                            Spacer()
                            if isLoadingModels { ProgressView() }
                        }
                    }
                    .disabled(isLoadingModels)

                    if let modelError {
                        Label(modelError, systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(.orange)
                    }
                } header: {
                    Text("Models")
                } footer: {
                    Text("The catalog changes over time. Load the list and pick a current model rather than trusting the defaults. The vision model must accept images.")
                }
            }
        }
        .fullScreenCover(isPresented: $sharingExample) { ExampleScreen() }
        .navigationTitle("Developer")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: textModel) { _, newValue in AppEnvironment.shared.textModel = newValue }
        .onChange(of: visionModel) { _, newValue in AppEnvironment.shared.visionModel = newValue }
        .onChange(of: textBackups) { _, newValue in AppEnvironment.shared.textBackups = newValue }
        .onChange(of: visionBackups) { _, newValue in AppEnvironment.shared.visionBackups = newValue }
        .alert("Key saved", isPresented: $savedConfirmation) {
            Button("OK", role: .cancel) {}
        }
    }

    private func loadModels() async {
        isLoadingModels = true
        modelError = nil
        defer { isLoadingModels = false }

        do {
            let client = AppEnvironment.shared.client
            let models = try await client.listModels().sorted { $0.id < $1.id }
            availableModels = models

            // Keep the current selection valid; a stale id would 404 on every
            // request. A model Nebius retired gets its successor — the named
            // replacement, or the newest dated release of the same model —
            // never just whatever sorts first, which can be an embedding model.
            let available = Set(models.map(\.id))
            AppEnvironment.shared.repairModels(available: available)
            textModel = Self.valid(AppEnvironment.shared.textModel, in: available,
                                   fallback: NebiusConfiguration.defaultTextModel)
            visionModel = Self.valid(AppEnvironment.shared.visionModel, in: available,
                                     fallback: NebiusConfiguration.defaultVisionModel)
        } catch let error as NebiusError {
            modelError = error.userMessage
        } catch {
            modelError = error.localizedDescription
        }
    }

    /// `chosen` if the account offers it; else its successor; else the
    /// default if that is offered. Failing all three it is left as it is: the
    /// backups answer, where a guessed model would fail every time.
    private static func valid(_ chosen: String, in available: Set<String>, fallback: String) -> String {
        if available.contains(chosen) { return chosen }
        if let next = ModelRepair.successor(of: chosen, in: available) { return next }
        if available.contains(fallback) { return fallback }
        return chosen
    }

    /// Asks Tavily what this key actually does.
    ///
    /// A failed search can only ever say "not accepted" — Tavily answers a
    /// rotated key, a mistyped key and no key at all with the same 401 and the
    /// same body. Running one real request here is the only way to separate
    /// those from an exhausted plan, which is a 432 and not a key problem at
    /// all.
    private func checkSearchKey() async {
        isCheckingKey = true
        keyCheck = nil
        defer { isCheckingKey = false }

        // Deliberately from the keychain, not the text field: the field is
        // empty on a fresh launch, and testing what is typed rather than what
        // is saved would pass while the app keeps failing.
        let stored = Keychain.key(for: .tavily)
        storedKeyPreview = TavilyClient.preview(of: stored)
        keyCheck = await TavilyClient(apiKey: stored).check()
    }
}

/// The example as if it were an app of its own, with the share sheet over it.
/// Translate to English opens on top of this, and closing it comes back here.
private struct ExampleScreen: View {
    @Environment(\.dismiss) private var dismiss
    @State private var sharing = false

    var body: some View {
        Image("Example")
            .resizable()
            .ignoresSafeArea()
            .statusBarHidden()
            .accessibilityLabel("The example, in Dutch")
            .onTapGesture { sharing = true }
            .overlay(alignment: .topTrailing) {
                if !hidesClose {
                    Button("Close", systemImage: "xmark.circle.fill") { dismiss() }
                        .labelStyle(.iconOnly)
                        .font(.title2)
                        .foregroundStyle(.white, .black.opacity(0.4))
                        .padding(Theme.Space.l)
                }
            }
            .task { sharing = true }
            .sheet(isPresented: $sharing) {
                ShareSheet(items: items).ignoresSafeArea().presentationDetents([.medium, .large])
            }
    }

    private var hidesClose: Bool {
        #if DEBUG
        return Demo.isOn
        #else
        return false
        #endif
    }

    private var items: [Any] {
        #if DEBUG
        if let files = Demo.filesToShare() { return files }
        #endif
        return UIImage(named: "Example").map { [SharedExample($0)] } ?? []
    }
}

/// The picture itself, with something to show for it at the top of the sheet.
private final class SharedExample: NSObject, UIActivityItemSource {
    private let picture: UIImage

    init(_ picture: UIImage) { self.picture = picture }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { picture }

    func activityViewController(
        _ controller: UIActivityViewController, itemForActivityType type: UIActivity.ActivityType?
    ) -> Any? { picture }

    func activityViewControllerLinkMetadata(_ controller: UIActivityViewController) -> LPLinkMetadata? {
        let about = LPLinkMetadata()
        about.title = "Screenshot"
        about.iconProvider = NSItemProvider(object: picture)
        about.imageProvider = NSItemProvider(object: picture)
        return about
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// The outcome of a key test, said plainly enough to act on.
private struct KeyCheckRow: View {
    let check: TavilyKeyCheck

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(check.headline, systemImage: check.isWorking ? "checkmark.circle" : "xmark.circle")
                .font(.callout.weight(.medium))
                .foregroundStyle(check.isWorking ? Color.green : Color.orange)

            if let advice = check.advice {
                Text(advice)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            // Tavily's own words. Paraphrasing a server error is how a
            // diagnosis turns into a guess.
            if !check.serverMessage.isEmpty {
                Text("Tavily said: \(check.serverMessage)")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Picks the models to fall back to, in order.
///
/// Two slots rather than an editable list: the value is almost entirely in the
/// first backup, the second is insurance, and a reorderable list is a lot of
/// interface for a setting most people touch once.
private struct BackupPicker: View {
    let title: String
    let models: [ModelInfo]
    /// The primary, which would otherwise be offered as its own backup and
    /// fail twice before moving on.
    let exclude: String
    @Binding var selection: [String]

    var body: some View {
        Picker("\(title) 1", selection: first) {
            Text("None").tag("")
            ForEach(candidates) { model in
                Text(model.id).tag(model.id)
            }
        }

        // The second only appears once the first is set: an empty slot above a
        // filled one is a state that does nothing and invites wondering why.
        if !firstValue.isEmpty {
            Picker("\(title) 2", selection: second) {
                Text("None").tag("")
                ForEach(candidates.filter { $0.id != firstValue }) { model in
                    Text(model.id).tag(model.id)
                }
            }
        }
    }

    private var candidates: [ModelInfo] {
        models.filter { $0.id != exclude }
    }

    private var firstValue: String { selection.first ?? "" }

    private var first: Binding<String> {
        Binding(
            get: { firstValue },
            set: { value in
                // Clearing the first drops the second with it, rather than
                // silently promoting a model the user never chose as primary
                // backup.
                selection = value.isEmpty ? [] : [value] + selection.dropFirst()
            }
        )
    }

    private var second: Binding<String> {
        Binding(
            get: { selection.count > 1 ? selection[1] : "" },
            set: { value in
                guard !firstValue.isEmpty else { return }
                selection = value.isEmpty ? [firstValue] : [firstValue, value]
            }
        )
    }
}
#endif
