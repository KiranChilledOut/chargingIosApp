import Foundation
import Security

/// The keychain, as this app uses it.
///
/// Items go in the App Group's part of it when there is one, because the
/// share-sheet extension needs the same key the app has. Nothing here moves to
/// another device: not through iCloud, and not from a backup.
enum Keychain {

    private static let service = "com.nllens.keys"

    enum Item: String {
        /// This phone's key for the server. Useless anywhere else: what is
        /// stored is wrapped for this phone's own Secure Enclave.
        case phoneKey = "phone-key"
        #if OWNER_BUILD
        case nebius = "nebius-api-key"
        case tavily = "tavily-api-key"
        #endif
    }

    // MARK: - Data

    static func data(for item: Item) -> Data? {
        // No group named, so an item from before there was one is found too.
        var query = base(item)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess else { return nil }
        return found as? Data
    }

    /// Returns whether it was actually stored.
    ///
    /// A keychain write can fail, and the interface once said "Saved" while
    /// the old value stayed in place. A silent failure here looks exactly like
    /// a rejected key later.
    @discardableResult
    static func set(_ data: Data, for item: Item) -> Bool {
        delete(item)
        return add(data, for: item) == errSecSuccess
    }

    /// Stores `data` unless something is there already, and returns what is
    /// there afterwards. The app and the extension can both be first.
    static func dataOnce(_ data: Data, for item: Item) -> Data? {
        switch add(data, for: item) {
        case errSecSuccess: return data
        case errSecDuplicateItem: return self.data(for: item)
        default: return nil
        }
    }

    static func delete(_ item: Item) {
        SecItemDelete(base(item) as CFDictionary)
    }

    private static func add(_ data: Data, for item: Item) -> OSStatus {
        var attributes = base(item)
        attributes[kSecValueData as String] = data
        // After the first unlock, so a shortcut can run while the app is in
        // the background; this device only, so it is not in any backup.
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        if let group = sharedGroup {
            var shared = attributes
            shared[kSecAttrAccessGroup as String] = group
            let status = SecItemAdd(shared as CFDictionary, nil)
            // A build signed without the App Group cannot use its keychain.
            // The app then keeps the item to itself and works as before.
            if status != errSecMissingEntitlement { return status }
        }
        return SecItemAdd(attributes as CFDictionary, nil)
    }

    private static func base(_ item: Item) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: item.rawValue,
        ]
    }

    /// An App Group's name doubles as the name of a keychain group.
    private static var sharedGroup: String? { BuildSettings.appGroup }

    // MARK: - The developer's own keys

    // Typed into Settings, in builds run from Xcode only. Not in a build
    // setting, which would put a key in a file, and not in `UserDefaults`,
    // which is one.

    #if OWNER_BUILD
    @discardableResult
    static func set(_ key: String, for item: Item) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            delete(item)
            return true
        }
        return set(Data(trimmed.utf8), for: item)
    }

    /// The key, or an empty string when none has been set.
    static func key(for item: Item) -> String {
        data(for: item).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
    #endif
}
