import SwiftUI
import NLLensCore

struct SettingsView: View {

    @State private var settings = AppEnvironment.shared.settings
    @State private var usesCloudAI = AppEnvironment.shared.usesCloudAI
    @State private var asking = false
    @State private var account: RelayAccount?
    @State private var remembered: [MemoryFact] = []
    @State private var copiedSupportID = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Cloud AI", isOn: cloudAI)
                    if usesCloudAI, let account, account.limited {
                        AllowanceRow(account: account)
                    }
                } footer: {
                    Text(usesCloudAI
                         ? "Screens and questions go to Nebius, an AI company, to be translated and answered. Turn this off and nothing is sent."
                         : "Nothing is sent. Apple's translator does the translating on this iPhone, without explanations, questions or the scam check.")
                }

                if usesCloudAI {
                    Section {
                        Toggle("Hide postcodes too", isOn: $settings.redactionPolicyIsStrict)
                    } header: {
                        Text("Privacy")
                    } footer: {
                        Text("Bank account, BSN and card numbers, email addresses and phone numbers are hidden before anything is sent: replaced in the text, covered in the picture. The app hides what it recognises, which may not be everything.")
                    }

                    Section {
                        Toggle("Check screens for scams", isOn: $settings.riskCheckEnabled)
                        Toggle("Look things up before answering", isOn: $settings.webSearchEnabled)
                    } header: {
                        Text("Help")
                    } footer: {
                        Text("The scam check looks at every screen you translate and speaks up only when something seems wrong. Looking things up matters for rates, prices and rules, which change every year.")
                    }
                }

                Section {
                    Toggle("Remember translations", isOn: $settings.cacheEnabled)
                    Toggle("Show Dutch alongside English", isOn: $settings.showSourceText)
                } header: {
                    Text("Behaviour")
                } footer: {
                    Text("Remembered translations open at once, without the internet, and use nothing of your day.")
                }

                memory

                Section {
                    NavigationLink("How to translate from any app") {
                        SetupGuideView()
                    }
                    if let support = BuildSettings.support { Link("Help", destination: support) }
                    if let policy = BuildSettings.privacyPolicy { Link("Privacy policy", destination: policy) }
                }

                #if OWNER_BUILD
                Section {
                    NavigationLink("Developer") { OwnerSettingsView() }
                } footer: {
                    Text("Only in builds you run from Xcode. The App Store version does not contain it.")
                }
                #endif

                Section {
                    if let account {
                        Button {
                            UIPasteboard.general.string = account.support
                            copiedSupportID = true
                        } label: {
                            LabeledContent("Support ID", value: copiedSupportID ? "Copied" : account.support)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Copies it")
                    }
                    LabeledContent("Version", value: BuildSettings.version)
                } footer: {
                    Text("Translations and explanations are made by AI and can be wrong. Check anything that costs money or has a deadline.")
                }
            }
            .navigationTitle("Settings")
            .onChange(of: settings) { _, newValue in
                AppEnvironment.shared.settings = newValue
            }
            .task {
                await loadMemory()
                await loadAccount()
            }
            .fullScreenCover(isPresented: $asking) {
                WelcomeView(startsAtChoice: true) {
                    asking = false
                    readChoice()
                }
            }
        }
    }

    // MARK: - Cloud AI

    /// Off is immediate. On goes past the question again, because a switch
    /// says nothing about what is sent and to whom.
    private var cloudAI: Binding<Bool> {
        Binding(
            get: { usesCloudAI },
            set: { wanted in
                if wanted {
                    asking = true
                } else {
                    AppEnvironment.shared.choose(cloudAI: false)
                    readChoice()
                }
            }
        )
    }

    private func readChoice() {
        usesCloudAI = AppEnvironment.shared.usesCloudAI
        settings = AppEnvironment.shared.settings
        account = nil
        Task { await loadAccount() }
    }

    private func loadAccount() async {
        // Without a connection there is simply no row; nothing here is worth
        // an error message.
        account = try? await AppEnvironment.shared.account()
    }

    private struct AllowanceRow: View {
        let account: RelayAccount

        var body: some View {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                HStack {
                    Text("Today's free AI")
                    Spacer()
                    Text("\(Int((account.used * 100).rounded()))% used")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: account.used)
                    .tint(account.used >= 0.9 ? .orange : Theme.Palette.accent)
                Text("Starts again at \(account.resets, format: .dateTime.hour().minute())")
                    .font(Theme.Typeface.detail)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, Theme.Space.xs)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: - Memory

    private var memory: some View {
        Section {
            Toggle("Remember what you tell me", isOn: $settings.memoryEnabled)

            if remembered.isEmpty {
                Text("Nothing remembered yet.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(remembered) { fact in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(fact.label.isEmpty ? fact.key : fact.label)
                            .font(.callout.weight(.medium))
                        Text(fact.value)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .onDelete { offsets in
                    Task { await forget(at: offsets) }
                }

                Button("Forget everything", role: .destructive) {
                    Task { await forgetAll() }
                }
            }
        } header: {
            Text("Memory")
        } footer: {
            // Shown and deletable on purpose. A memory you cannot read is one
            // you cannot correct, and a wrong remembered fact is worse than
            // none: it is quietly applied to every later answer.
            Text("Facts carried between screens, so a question about your energy bill does not start from nothing. Swipe to remove one. They stay on this iPhone and are only sent as part of a question they help answer.")
        }
    }

    private func loadMemory() async {
        remembered = await AppEnvironment.shared.memory().all
    }

    private func forget(at offsets: IndexSet) async {
        let store = await AppEnvironment.shared.memory()
        for index in offsets where remembered.indices.contains(index) {
            try? await store.forget(key: remembered[index].key)
        }
        await loadMemory()
    }

    private func forgetAll() async {
        try? await AppEnvironment.shared.memory().forgetAll()
        await loadMemory()
    }
}
