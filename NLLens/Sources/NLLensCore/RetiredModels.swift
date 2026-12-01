import Foundation

/// Models Nebius has retired, and what answers in their place.
///
/// Nebius retires models from its serverless tier every month or two, and a
/// retired id is not rerouted: it answers 404, model not found, until the app
/// stops asking for it. On November 9, 2026 that took out both of this app's
/// text models at once — DeepSeek-V4.1-Flash and its Qwen backup — so every
/// translation failed.
///
/// Every `ModelChain` is built through `current`, so a retired id chosen in
/// Settings or left in an old default is asked under its successor's name —
/// at once, offline, before any call fails.
public enum RetiredModels {
    /// Retired id → the replacement Nebius named for it, from its notices.
    public static let replacements: [String: String] = [
        // Removed from serverless on November 9, 2026.
        "zai-org/GLM-5.1": "zai-org/GLM-5.3",
        "deepseek-ai/DeepSeek-V4-Pro": "deepseek-ai/DeepSeek-V4-Pro-0813",
        "deepseek-ai/DeepSeek-V4-Flash-0731": "deepseek-ai/DeepSeek-V4.1-Flash-1017",
        "deepseek-ai/DeepSeek-V4.1-Flash": "deepseek-ai/DeepSeek-V4.1-Flash-1017",
        "Qwen/Qwen3.5-397B-A17B": "Qwen/Qwen3.8-27B",
        "Qwen/Qwen3-235B-A22B-Instruct-2507": "Qwen/Qwen3-30B-A3B-Instruct-2507",
        "moonshotai/Kimi-K2.6": "moonshotai/Kimi-K3",
        "moonshotai/Kimi-K2.7-Code": "moonshotai/Kimi-K3",
        "openbmb/MiniCPM-V-4_5": "nvidia/Nemotron-3.5-Super-VL",
    ]

    /// The model to ask for `id` now: its replacement — followed through any
    /// later retirement — or `id` itself.
    public static func current(_ id: String) -> String {
        var model = id.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen: Set<String> = [model]
        while let next = replacements[model], seen.insert(next).inserted {
            model = next
        }
        return model
    }
}

/// A model that is gone, and the one asked instead.
public struct ModelSwap: Sendable, Hashable {
    public let from: String
    public let to: String

    public init(from: String, to: String) {
        self.from = from
        self.to = to
    }

    /// "DeepSeek-V4.1-Flash-1017", for a line on screen.
    public static func shortName(_ id: String) -> String {
        id.split(separator: "/").last.map(String.init) ?? id
    }
}

/// For the next retirement, which no table here knows about yet: what to ask
/// instead of a model that has vanished from the account's list.
public enum ModelRepair {

    /// The replacement Nebius named, if it is listed; else the newest dated
    /// release of the same model ("Model-1017" for "Model"), which is how
    /// Nebius has replaced every DeepSeek it retired so far. Nil when nothing
    /// listed is plainly the same model: a guessed model is a fallback that
    /// always fails.
    public static func successor(of missing: String, in available: Set<String>) -> String? {
        let named = RetiredModels.current(missing)
        if named != missing, available.contains(named) { return named }

        // A variant with more after the date ("-1017-fast") is a different
        // offer, priced differently, and only taken when it is all there is.
        let prefix = missing + "-"
        let candidates = available.filter { $0.hasPrefix(prefix) }
        let dated = candidates.filter { !$0.dropFirst(prefix.count).contains("-") }
        return (dated.isEmpty ? candidates : dated).max()
    }
}

/// Successors this phone found for models that vanished from the account's
/// list — remembered, so every chain asks the successor from then on.
public struct LearnedModels: Sendable, Equatable, Codable {
    public private(set) var replacements: [String: String]

    public init(_ replacements: [String: String] = [:]) {
        self.replacements = replacements
    }

    /// The model to ask for `id`: Nebius's named replacement, or the
    /// successor learned from the list.
    public func resolve(_ id: String) -> String {
        var model = RetiredModels.current(id)
        var seen: Set<String> = [model]
        while let next = replacements[model].map(RetiredModels.current), seen.insert(next).inserted {
            model = next
        }
        return model
    }

    /// Takes in the account's model list: each model in use that is no
    /// longer on it gets its successor, when one is there. An empty list says
    /// nothing about any model and changes nothing.
    @discardableResult
    public mutating func learn(available: Set<String>, inUse: [String]) -> [ModelSwap] {
        guard !available.isEmpty else { return [] }
        var swaps: [ModelSwap] = []
        var seen = Set<String>()
        for model in inUse.map(resolve) where !model.isEmpty {
            guard seen.insert(model).inserted, !available.contains(model),
                  let next = ModelRepair.successor(of: model, in: available), next != model
            else { continue }
            replacements[model] = next
            swaps.append(ModelSwap(from: model, to: next))
        }
        return swaps
    }
}
