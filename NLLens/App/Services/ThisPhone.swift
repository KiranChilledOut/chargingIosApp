import CryptoKit
import DeviceCheck
import Foundation
import NLLensCore

/// This phone, as the server knows it.
///
/// Its key is made inside the Secure Enclave and cannot be read out of it, by
/// this app or anything else: the Enclave signs, and only the signature comes
/// back. That is why there is nothing in the app worth taking. Apple vouches
/// for the key once, and from then on the app and its extension both sign
/// with it.
final class ThisPhone: PhoneIdentity, @unchecked Sendable {

    static let shared = ThisPhone()

    private let lock = NSLock()
    private var loaded: Key?

    private init() {}

    // MARK: - The key

    func publicKey() throws -> Data { try key().publicPoint }

    func signature(for message: Data) throws -> Data {
        do {
            return try key().sign(message)
        } catch let error as RelayError {
            throw error
        } catch {
            // Only the app replaces the key. The extension borrows it, and
            // must not throw it away because of trouble of its own.
            guard !BuildSettings.isExtension else { throw RelayError.openAppFirst }
            // A key this Enclave cannot use, from a phone that was restored or
            // repaired. A new one takes its place and enrols itself.
            lock.withLock {
                loaded = nil
                Keychain.delete(.phoneKey)
            }
            throw RelayError.unavailable
        }
    }

    func sha256(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }

    private func key() throws -> Key {
        try lock.withLock {
            if let loaded { return loaded }
            if let saved = Keychain.data(for: .phoneKey) {
                if let key = try? Key(saved) {
                    loaded = key
                    return key
                }
                guard !BuildSettings.isExtension else { throw RelayError.openAppFirst }
                Keychain.delete(.phoneKey)
            }
            // Whichever of the app and the extension stores one first, both
            // go on with that one.
            guard let made = try? Key(), let stored = Keychain.dataOnce(made.saved, for: .phoneKey) else {
                throw RelayError.unavailable
            }
            let key = try Key(stored)
            loaded = key
            return key
        }
    }

    // MARK: - Apple's word

    func attest(_ clientDataHash: Data) async throws -> Attestation {
        // Apple's service belongs to the app itself. The extension uses what
        // the app has arranged, and until then asks for it to be opened.
        guard !BuildSettings.isExtension else { throw RelayError.openAppFirst }
        let service = DCAppAttestService.shared
        guard service.isSupported else { throw RelayError.notGenuine }

        do {
            // A key Apple could not get to last time is used again: making a
            // new one for every attempt looks like abuse, and Apple counts.
            let waiting = Self.waitingKeyID
            let keyID: String
            if let waiting { keyID = waiting } else { keyID = try await service.generateKey() }
            Self.waitingKeyID = keyID
            let object = try await service.attestKey(keyID, clientDataHash: clientDataHash)
            Self.waitingKeyID = nil
            return Attestation(keyID: keyID, object: object)
        } catch let error as DCError where error.code == .serverUnavailable {
            throw RelayError.unavailable
        } catch let error as DCError {
            Self.waitingKeyID = nil
            throw error.code == .featureUnsupported ? RelayError.notGenuine : RelayError.unavailable
        }
    }

    private static var waitingKeyID: String? {
        get { UserDefaults.standard.string(forKey: "nllens.attestKey") }
        set { UserDefaults.standard.set(newValue, forKey: "nllens.attestKey") }
    }
}

// MARK: - Where the key lives

private extension ThisPhone {

    struct Key {
        private enum Home {
            case enclave(SecureEnclave.P256.Signing.PrivateKey)
            #if targetEnvironment(simulator)
            /// Some simulators have no Enclave. No phone compiles this.
            case memory(P256.Signing.PrivateKey)
            #endif
        }

        private let home: Home

        init() throws {
            #if targetEnvironment(simulator)
            guard SecureEnclave.isAvailable else {
                home = .memory(P256.Signing.PrivateKey())
                return
            }
            #endif
            var problem: Unmanaged<CFError>?
            guard let access = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, .privateKeyUsage, &problem
            ) else {
                throw problem?.takeRetainedValue() ?? CocoaError(.featureUnsupported)
            }
            home = .enclave(try SecureEnclave.P256.Signing.PrivateKey(accessControl: access))
        }

        init(_ saved: Data) throws {
            #if targetEnvironment(simulator)
            if let key = try? P256.Signing.PrivateKey(rawRepresentation: saved) {
                home = .memory(key)
                return
            }
            #endif
            home = .enclave(try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: saved))
        }

        /// From an Enclave this is not the key but a sealed note about it,
        /// which only the same Enclave can open.
        var saved: Data {
            switch home {
            case .enclave(let key): return key.dataRepresentation
            #if targetEnvironment(simulator)
            case .memory(let key): return key.rawRepresentation
            #endif
            }
        }

        var publicPoint: Data {
            switch home {
            case .enclave(let key): return key.publicKey.x963Representation
            #if targetEnvironment(simulator)
            case .memory(let key): return key.publicKey.x963Representation
            #endif
            }
        }

        func sign(_ message: Data) throws -> Data {
            switch home {
            case .enclave(let key): return try key.signature(for: message).rawRepresentation
            #if targetEnvironment(simulator)
            case .memory(let key): return try key.signature(for: message).rawRepresentation
            #endif
            }
        }
    }
}
