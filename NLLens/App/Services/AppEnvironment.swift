import Foundation
import NLLensCore

/// Wires the core package to the device: where things are kept, how the AI is
/// reached, and what the person using the app has agreed to.
///
/// The app and its share-sheet extension each have one of these, over the same
/// files and settings.
public final class AppEnvironment: @unchecked Sendable {

    public static let shared = AppEnvironment()

    private let defaults: UserDefaults
    private let cacheActor: TranslationCache
    private let memoryActor: MemoryStore

    private init() {
        defaults = BuildSettings.appGroup.flatMap { UserDefaults(suiteName: $0) } ?? .standard
        if !BuildSettings.isExtension { Self.moveIntoGroup(defaults) }
        cacheActor = TranslationCache(fileURL: Self.cacheFileURL())
        memoryActor = MemoryStore(fileURL: Self.memoryFileURL())
        relay = Relay.make()
    }

    // MARK: - Storage locations

    static func containerURL() -> URL {
        // Without the App Group (a build signed with a free account), the app
        // keeps to its own folder and works, minus the extension.
        groupURL ?? privateURL
    }

    private static var groupURL: URL? {
        BuildSettings.appGroup.flatMap {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)
        }
    }

    private static var privateURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }

    /// Brings along what earlier versions kept where the extension cannot see
    /// it. Once, and only when the shared folder is empty.
    private static func moveIntoGroup(_ defaults: UserDefaults) {
        let moved = "nllens.movedIntoGroup"
        guard let groupURL, !defaults.bool(forKey: moved) else { return }

        for old in [UserDefaults.standard, UserDefaults(suiteName: "group.com.nllens.shared")].compactMap({ $0 }) {
            for (key, value) in old.dictionaryRepresentation()
            where key.hasPrefix("nllens.") && defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
            }
        }
        let from = privateURL.appendingPathComponent("NLLens", isDirectory: true)
        let to = groupURL.appendingPathComponent("NLLens", isDirectory: true)
        if FileManager.default.fileExists(atPath: from.path), !FileManager.default.fileExists(atPath: to.path) {
            do {
                try FileManager.default.moveItem(at: from, to: to)
            } catch {
                // Tried again next launch rather than marked as done.
                NSLog("NLLens: could not move saved screens: \(error.localizedDescription)")
                return
            }
        }
        defaults.set(true, forKey: moved)
    }

    static func cacheFileURL() -> URL {
        containerURL()
            .appendingPathComponent("NLLens", isDirectory: true)
            .appendingPathComponent("translations.jsonl")
    }

    static func memoryFileURL() -> URL {
        containerURL()
            .appendingPathComponent("NLLens", isDirectory: true)
            .appendingPathComponent("memory.jsonl")
    }

    // MARK: - Settings

    private enum Key {
        static let settings = "nllens.settings"
        static let textModel = "nllens.textModel"
        static let visionModel = "nllens.visionModel"
        static let textBackups = "nllens.textBackups"
        static let visionBackups = "nllens.visionBackups"
        static let learnedModels = "nllens.learnedModels"
        static let modelsCheckedAt = "nllens.modelsCheckedAt"
        static let agreed = "nllens.agreedToCloudAI"
        static let introduced = "nllens.introduced"
    }

    public var settings: AppSettings {
        get {
            guard let data = defaults.data(forKey: Key.settings),
                  let decoded = try? JSONDecoder().decode(AppSettings.self, from: data)
            else { return .default }
            return decoded
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue) else { return }
            defaults.set(data, forKey: Key.settings)
        }
    }

    /// The models chosen, each read as the model that answers now: a model
    /// Nebius retired is its replacement, and one that vanished from the
    /// account's list is the successor found for it (`learnedModels`).
    public var textModel: String {
        get { learnedModels.resolve(defaults.string(forKey: Key.textModel) ?? NebiusConfiguration.defaultTextModel) }
        set { defaults.set(newValue, forKey: Key.textModel) }
    }

    public var visionModel: String {
        get { learnedModels.resolve(defaults.string(forKey: Key.visionModel) ?? NebiusConfiguration.defaultVisionModel) }
        set { defaults.set(newValue, forKey: Key.visionModel) }
    }

    /// Models to try when the primary fails in a way another model could fix.
    ///
    /// Stored beside the primary rather than as one list, so an existing
    /// install keeps its chosen model and simply gains an empty backup list.
    public var textBackups: [String] {
        get {
            (defaults.stringArray(forKey: Key.textBackups) ?? NebiusConfiguration.defaultTextBackups)
                .map(learnedModels.resolve)
        }
        set { defaults.set(newValue, forKey: Key.textBackups) }
    }

    public var visionBackups: [String] {
        get {
            (defaults.stringArray(forKey: Key.visionBackups) ?? NebiusConfiguration.defaultVisionBackups)
                .map(learnedModels.resolve)
        }
        set { defaults.set(newValue, forKey: Key.visionBackups) }
    }

    /// Successors found for models that vanished from the account's list.
    public var learnedModels: LearnedModels {
        get {
            guard let data = defaults.data(forKey: Key.learnedModels),
                  let decoded = try? JSONDecoder().decode(LearnedModels.self, from: data)
            else { return LearnedModels() }
            return decoded
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue) else { return }
            defaults.set(data, forKey: Key.learnedModels)
        }
    }

    /// When the account's model list was last read for repairs.
    public var modelsCheckedAt: Date? {
        get { defaults.object(forKey: Key.modelsCheckedAt) as? Date }
        set { defaults.set(newValue, forKey: Key.modelsCheckedAt) }
    }

    /// Takes in the account's model list: a model in use that is no longer on
    /// it is swapped for its successor, if one is there, and remembered.
    @discardableResult
    public func repairModels(available: Set<String>) -> [ModelSwap] {
        var learned = learnedModels
        let swaps = learned.learn(available: available, inUse: textChain.models + visionChain.models)
        if !swaps.isEmpty { learnedModels = learned }
        return swaps
    }

    // MARK: - What was agreed to

    /// Raised when the app starts sending something it did not send before,
    /// which asks everyone again. Apple's guideline 5.1.2(i), and only fair:
    /// a yes covers what was described at the time.
    private static let agreementVersion = 1

    /// Whether someone using this copy has seen what cloud AI sends and to
    /// whom, and said yes. Until then nothing is sent.
    public var hasAgreedToCloudAI: Bool {
        get { defaults.integer(forKey: Key.agreed) >= Self.agreementVersion }
        set { defaults.set(newValue ? Self.agreementVersion : 0, forKey: Key.agreed) }
    }

    /// Whether the first-launch choice has been made, whichever way.
    public var hasBeenIntroduced: Bool {
        get { defaults.bool(forKey: Key.introduced) }
        set { defaults.set(newValue, forKey: Key.introduced) }
    }

    /// Records the choice, and does what it means: the server learns of this
    /// phone only after a yes, and forgets it after a no.
    public func choose(cloudAI: Bool) {
        let before = hasAgreedToCloudAI
        hasAgreedToCloudAI = cloudAI
        settings.cloudEnabled = cloudAI
        hasBeenIntroduced = true
        if cloudAI {
            introducePhone()
        } else if before, let transport = relay?.transport {
            Task.detached { try? await transport.forget() }
        }
    }

    /// Whether to ask before anything else: on first launch, and again when
    /// what was agreed to no longer covers what is sent.
    public var needsChoice: Bool {
        !hasBeenIntroduced || (settings.cloudEnabled && !hasAgreedToCloudAI)
    }

    public var usesCloudAI: Bool { settings.cloudEnabled && hasAgreedToCloudAI }

    // MARK: - How the AI is reached

    private struct Relay {
        let server: URL
        /// One for the whole process, so requests sent together enrol once.
        let transport: RelayTransport

        static func make() -> Relay? {
            #if DEBUG
            if Demo.isOn {
                return Relay(server: DemoServer.url, transport: RelayTransport(
                    server: DemoServer.url, identity: ThisPhone.shared,
                    app: BuildSettings.version, transport: DemoServer()
                ))
            }
            #endif
            return BuildSettings.relay.map {
                Relay(server: $0, transport: RelayTransport(
                    server: $0, identity: ThisPhone.shared, app: BuildSettings.version
                ))
            }
        }
    }

    private let relay: Relay?

    private enum Access {
        /// The developer's key, typed into a build run from Xcode.
        case ownKey(String)
        case relay(Relay)
        case none
    }

    private var access: Access {
        #if OWNER_BUILD
        let key = Keychain.key(for: .nebius)
        if !key.isEmpty { return .ownKey(key) }
        #endif
        return relay.map(Access.relay) ?? .none
    }

    /// Whether the models are chosen on this phone. Otherwise the server
    /// decides, and there is no list to show.
    public var choosesModels: Bool {
        if case .ownKey = access { return true }
        return false
    }

    /// Why the AI cannot be asked, said so it can be acted on. Nil when it can.
    public var obstacle: String? {
        guard hasBeenIntroduced else { return "Open NL Lens first and choose how it should translate." }
        guard usesCloudAI else { return "This needs cloud AI, which is off. You can turn it on in NL Lens, in Settings." }
        if case .none = access {
            #if OWNER_BUILD
            return "No Nebius API key set. Add one in Settings, under Developer."
            #else
            return NebiusError.missingAPIKey.userMessage
            #endif
        }
        return nil
    }

    /// Makes sure the server knows this phone before it is asked for
    /// anything, so the first translation is not kept waiting. A failure is no
    /// matter: any request sees to it if it has to.
    ///
    /// It asks how the phone stands rather than enrolling it. That enrols one
    /// the server does not know and leaves the rest alone. Apple watches how
    /// often a phone asks to be vouched for, and once is right.
    public func introducePhone() {
        #if DEBUG
        // A simulator cannot be vouched for, and the demo does not ask.
        guard !Demo.isOn else { return }
        #endif
        guard case .relay(let relay) = access, usesCloudAI else { return }
        Task.detached(priority: .utility) {
            let account = try? await relay.transport.account()
            #if OWNER_BUILD
            // A phone that had the App Store version first is known as anyone
            // else's. This build is signed as the developer's own, which the
            // server can only see by looking again. Once.
            let known = "nllens.shownAsOwner"
            if account?.limited == true, !UserDefaults.standard.bool(forKey: known),
               (try? await relay.transport.enrol()) != nil {
                UserDefaults.standard.set(true, forKey: known)
            }
            #endif
        }
    }

    /// How much of today is left. Nil for a build with its own key.
    public func account() async throws -> RelayAccount? {
        guard case .relay(let relay) = access, usesCloudAI else { return nil }
        return try await relay.transport.account()
    }

    // MARK: - Assembly

    public var textChain: ModelChain {
        choosesModels ? ModelChain(primary: textModel, backups: textBackups) : .relayText
    }

    public var visionChain: ModelChain {
        choosesModels ? ModelChain(primary: visionModel, backups: visionBackups) : .relayVision
    }

    public var client: NebiusClient {
        switch access {
        case .ownKey(let key):
            return NebiusClient(configuration: NebiusConfiguration(
                apiKey: key, textModel: textModel, visionModel: visionModel
            ))
        case .relay(let relay):
            return NebiusClient(configuration: .relay(server: relay.server), transport: relay.transport)
        case .none:
            return NebiusClient(configuration: NebiusConfiguration(apiKey: ""))
        }
    }

    /// Nil when there is no way to search, which turns the lookup step off.
    public var searchClient: TavilyClient? {
        switch access {
        case .relay(let relay):
            return TavilyClient(relay: relay.server, transport: relay.transport)
        case .ownKey, .none:
            #if OWNER_BUILD
            let key = Keychain.key(for: .tavily)
            return key.isEmpty ? nil : TavilyClient(apiKey: key)
            #else
            return nil
            #endif
        }
    }

    public var canSearch: Bool { searchClient != nil }

    /// Saved translations, as they are on disk now: the extension adds to
    /// them while the app is open.
    public func cache() async -> TranslationCache {
        do {
            try await cacheActor.refresh()
        } catch {
            // A cache that fails to load is a degraded experience, never a
            // failed translation. Carry on with what there is.
            NSLog("NLLens: cache load failed: \(error.localizedDescription)")
        }
        return cacheActor
    }

    /// What the app remembers between screens.
    public func memory() async -> MemoryStore {
        do {
            try await memoryActor.refresh()
        } catch {
            // Same posture as the cache: a memory that will not load is a
            // duller assistant, never a failed answer.
            NSLog("NLLens: memory load failed: \(error.localizedDescription)")
        }
        return memoryActor
    }

    public func pipeline() async -> TranslationPipeline {
        var settings = settings
        // The one place that decides whether anything may be sent, so no
        // screen has to remember to ask.
        settings.cloudEnabled = usesCloudAI
        return TranslationPipeline(
            client: client,
            cache: settings.cacheEnabled ? await cache() : nil,
            settings: settings,
            textModel: textChain,
            search: searchClient,
            memory: settings.memoryEnabled ? await memory() : nil
        )
    }
}
