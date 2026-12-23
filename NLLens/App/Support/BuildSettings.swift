import Foundation

/// What this copy was built with.
///
/// The values come from `Config/NLLens.xcconfig` by way of Info.plist. None of
/// them is a secret: an API key is never among them, in any build.
enum BuildSettings {

    /// The server that holds the keys. Nil in a build made without one.
    static let relay: URL? = value("NLLensRelayHost").flatMap { URL(string: "https://\($0)") }

    /// What the app and its share-sheet extension both read and write.
    static let appGroup = value("NLLensAppGroup")

    /// "1.0 (5)"
    static let version: String = {
        let version = value("CFBundleShortVersionString") ?? "?"
        let build = value("CFBundleVersion") ?? "0"
        return "\(version) (\(build))"
    }()

    static let isExtension = Bundle.main.bundlePath.hasSuffix(".appex")

    static var privacyPolicy: URL? { relay?.appendingPathComponent("privacy") }
    static var support: URL? { relay?.appendingPathComponent("support") }

    private static func value(_ key: String) -> String? {
        guard let text = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }
}
