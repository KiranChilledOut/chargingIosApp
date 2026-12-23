import Foundation

/// What this copy was built with.
///
/// The values come from `Config/NLLens.xcconfig` by way of Info.plist. None of
/// them is a secret: an API key is never among them, in any build.
enum BuildSettings {

    /// Whether whoever runs this build can type in their own API keys.
    ///
    /// On for builds run from Xcode, which only reach the developer's own
    /// phone. Off in what goes to the App Store, where the key screens are not
    /// hidden but left out: `OWNER_BUILD` decides what is compiled at all.
    #if OWNER_BUILD
    static let isOwnerBuild = true
    #else
    static let isOwnerBuild = false
    #endif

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
