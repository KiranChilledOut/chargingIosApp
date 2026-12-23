import Foundation

/// Everything the pipeline needs to talk to Nebius Token Factory.
public struct NebiusConfiguration: Sendable, Equatable, Codable {
    public var baseURL: URL
    public var apiKey: String

    /// Text model used for the translate path. Cheap and fast is right here:
    /// the job is repairing OCR noise and translating short UI strings.
    public var textModel: String

    /// Vision model used for the "explain this screen" path, where icons and
    /// layout carry meaning that extracted text alone loses.
    public var visionModel: String

    public var requestTimeout: TimeInterval
    public var maxRetries: Int

    /// Goes to NL Lens's own server, which holds the key. Requests then carry
    /// a signature (`RelayTransport`) and no key at all.
    public var viaRelay = false

    /// Defaults point at models observed on Token Factory, but the catalog
    /// changes. The app fetches `/v1/models` at runtime and lets you pick,
    /// so a wrong default here is a one-tap fix rather than a rebuild.
    /// One model for both paths, because it does both: DeepSeek-V4.1-Flash is
    /// natively multimodal — its own vision encoder, interleaved image and
    /// text — so the screenshot and the conversation go to the same place.
    /// The dated 1017 release: Nebius retired the undated id on November 9,
    /// 2026, and with it every translation until this default moved.
    public static let defaultTextModel = "deepseek-ai/DeepSeek-V4.1-Flash-1017"
    public static let defaultVisionModel = "deepseek-ai/DeepSeek-V4.1-Flash-1017"

    /// Which makes the backups matter more, not less. One model serving both
    /// primaries means one bad deployment takes translation *and* the
    /// screenshot paths down together — exactly the position a single model
    /// for both slots put this app in before. The backups are deliberately
    /// different models, two of each, all on Nebius's list in December 2026
    /// — the November retirement took the primary and the only text backup at
    /// once, and one backup was not enough — and the two slots still share
    /// none. The vision backups are gemma, whose image support has been relied
    /// on here for months, and a model Nebius lists as taking images.
    public static let defaultTextBackups = ["Qwen/Qwen3-30B-A3B-Instruct-2507", "openai/gpt-oss-120b"]
    public static let defaultVisionBackups = ["google/gemma-3-27b-it", "nvidia/Nemotron-3.5-Super-VL"]
    public static let defaultBaseURL = URL(string: "https://api.tokenfactory.nebius.com/v1")!

    public init(
        baseURL: URL = NebiusConfiguration.defaultBaseURL,
        apiKey: String,
        textModel: String = NebiusConfiguration.defaultTextModel,
        visionModel: String = NebiusConfiguration.defaultVisionModel,
        requestTimeout: TimeInterval = 30,
        maxRetries: Int = 2
    ) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.textModel = textModel
        self.visionModel = visionModel
        self.requestTimeout = requestTimeout
        self.maxRetries = maxRetries
    }

    public var isUsable: Bool {
        viaRelay || !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// For a copy of the app without a key: everything through the server at
    /// `server`, which is `https://host` without a path.
    public static func relay(server: URL) -> NebiusConfiguration {
        var configuration = NebiusConfiguration(
            baseURL: server.appendingPathComponent("v1"),
            apiKey: "",
            textModel: ModelChain.relayText.primary,
            visionModel: ModelChain.relayVision.primary,
            // Longer than Nebius directly: the server may be waiting on it.
            requestTimeout: 60
        )
        configuration.viaRelay = true
        return configuration
    }

    var authorization: [String: String] {
        viaRelay ? [:] : ["Authorization": "Bearer \(apiKey)"]
    }
}

/// User-facing behaviour switches, persisted in the App Group.
public struct AppSettings: Sendable, Equatable, Codable {
    /// When false, nothing ever leaves the device — the app falls back to
    /// Apple's on-device translation. This is the kill switch for banking apps.
    public var cloudEnabled: Bool
    public var redactionPolicyIsStrict: Bool
    public var cacheEnabled: Bool
    /// Show repaired Dutch beside the English, for learning.
    public var showSourceText: Bool
    /// Look things up on the web before answering a question.
    ///
    /// On when a Tavily key is present. Costs one search per question, and
    /// buys answers that rest on current figures rather than on whatever the
    /// model remembers — which for rates, thresholds and prices is usually
    /// both confident and out of date.
    public var webSearchEnabled: Bool
    /// Whether to carry facts between screens. On by default: a translator
    /// that forgets what you told it last week is the thing people complain
    /// about, not a feature they opt into.
    public var memoryEnabled: Bool
    /// Check captured screens for phishing signals automatically.
    ///
    /// On by default and automatic on purpose: a scam check you have to
    /// remember to ask for is one you will not run on the screen that needed
    /// it. It costs one extra vision call per capture.
    public var riskCheckEnabled: Bool
    public var defaultRegister: Register

    public init(
        cloudEnabled: Bool = true,
        redactionPolicyIsStrict: Bool = false,
        cacheEnabled: Bool = true,
        showSourceText: Bool = false,
        riskCheckEnabled: Bool = true,
        webSearchEnabled: Bool = true,
        memoryEnabled: Bool = true,
        defaultRegister: Register = .formal
    ) {
        self.cloudEnabled = cloudEnabled
        self.redactionPolicyIsStrict = redactionPolicyIsStrict
        self.cacheEnabled = cacheEnabled
        self.showSourceText = showSourceText
        self.riskCheckEnabled = riskCheckEnabled
        self.webSearchEnabled = webSearchEnabled
        self.memoryEnabled = memoryEnabled
        self.defaultRegister = defaultRegister
    }

    public var redactionPolicy: Redactor.Policy {
        redactionPolicyIsStrict ? .strict : .standard
    }

    public static let `default` = AppSettings()
}
