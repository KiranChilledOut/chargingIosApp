import Foundation

// The app never holds an API key. It asks a server that does (`server/`), and
// this is its side of that conversation: proving once that it is a genuine
// copy on a real iPhone, then signing every request with a key that cannot
// leave the phone. There is nothing here to steal: no key, no password, no
// token, and copying the app copies none of it.

/// Apple's word, about one particular request, that the app asking is genuine.
public struct Attestation: Sendable, Equatable {
    /// App Attest's name for its key, in base64 as Apple hands it over.
    public let keyID: String
    public let object: Data

    public init(keyID: String, object: Data) {
        self.keyID = keyID
        self.object = object
    }
}

/// What this phone can prove about itself.
///
/// The app supplies the real one, from the Secure Enclave and App Attest. Core
/// keeps to Foundation, and tests bring their own.
public protocol PhoneIdentity: Sendable {
    /// 65 bytes: an uncompressed P-256 point. The key is made on first use.
    func publicKey() throws -> Data
    /// 64 bytes, r then s: ECDSA over P-256 with SHA-256.
    func signature(for message: Data) throws -> Data
    func sha256(_ data: Data) -> Data
    /// Throws `RelayError.openAppFirst` where Apple does not offer this,
    /// which is anywhere but in the app itself.
    func attest(_ clientDataHash: Data) async throws -> Attestation
}

/// Why the server would not help. Each one is a decision rather than a fault,
/// so none is worth asking again or asking another model.
public enum RelayError: Error, Equatable, LocalizedError {
    /// This phone's free AI for the day is used up.
    case dailyLimit(resets: Date?)
    case searchLimit(resets: Date?)
    /// The whole service has reached what a day may cost.
    case busy(resets: Date?)
    case tooFast
    case tooLong
    case unavailable
    case updateApp
    case blocked(support: String)
    case notGenuine
    /// Only the app can enrol a phone, and it has not been opened yet.
    case openAppFirst

    public var userMessage: String { userMessage(timeZone: .current) }

    public func userMessage(timeZone: TimeZone, locale: Locale = .current) -> String {
        func again(_ date: Date?) -> String {
            guard let date else { return "tomorrow" }
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.timeZone = timeZone
            formatter.dateStyle = .none
            formatter.timeStyle = .short
            return "at \(formatter.string(from: date))"
        }
        switch self {
        case .dailyLimit(let resets):
            return "Today's free AI is used up. It starts again \(again(resets)). "
                + "Screens you have translated before still open, and on-device translation has no limit."
        case .searchLimit(let resets):
            return "No web lookups left today. They start again \(again(resets))."
        case .busy(let resets):
            return "NL Lens has reached its limit for everyone today. It starts again \(again(resets))."
        case .tooFast:
            return "That was a lot at once. Try again in a minute."
        case .tooLong:
            return "That is too much text for one go. Try a shorter part."
        case .unavailable:
            return "NL Lens's service is not available right now. Try again later."
        case .updateApp:
            return "This version of NL Lens is too old. Update it in the App Store."
        case .blocked(let support):
            return "This copy of NL Lens can no longer use the service. Contact support and mention \(support)."
        case .notGenuine:
            // Reinstalling helps a changed copy. It does not help the few phones,
            // and every Mac, on which Apple's check never works.
            return "This copy of NL Lens could not be verified, so cloud AI does not work here. Reinstall it from "
                + "the App Store, or turn cloud AI off in NL Lens's Settings to translate on this iPhone."
        case .openAppFirst:
            return "Open NL Lens once to finish setting it up, then try again."
        }
    }

    public var errorDescription: String? { userMessage }
}

/// Where this phone stands with the server today.
public struct RelayAccount: Sendable, Equatable, Decodable {
    /// Short enough to read out to support. Says nothing about who you are.
    public let support: String
    /// False on the owner's own phone.
    public let limited: Bool
    /// How much of today is gone, 0 to 1. A share rather than a count: a
    /// screen, an explanation and a question each cost something different.
    public let used: Double
    public let resets: Date

    public init(support: String, limited: Bool, used: Double, resets: Date) {
        self.support = support
        self.limited = limited
        self.used = used
        self.resets = resets
    }
}

/// Signs what goes to the server, and enrols the phone when it has to.
///
/// One of these serves the whole process. It keeps the clock correction and
/// makes sure that several requests finding the phone unknown lead to one
/// enrolment rather than several.
public struct RelayTransport: HTTPTransport {

    private let server: URL
    private let identity: any PhoneIdentity
    private let app: String
    private let transport: any HTTPTransport
    private let now: @Sendable () -> Date
    private let state = State()

    /// - Parameters:
    ///   - server: `https://host`, without a path.
    ///   - app: version and build, as "1.0 (5)".
    public init(
        server: URL,
        identity: any PhoneIdentity,
        app: String,
        transport: any HTTPTransport = URLSessionTransport(),
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.server = server
        self.identity = identity
        self.app = app
        self.transport = transport
        self.now = now
    }

    private actor State {
        /// Seconds to add to this phone's clock to get the server's.
        var clockOffset: TimeInterval = 0
        private var enrolment: Task<Void, Error>?

        func correctClock(by offset: TimeInterval) { clockOffset = offset }

        func enrolOnce(_ work: @escaping @Sendable () async throws -> Void) async throws {
            if let enrolment { return try await enrolment.value }
            let task = Task { try await work() }
            enrolment = task
            defer { enrolment = nil }
            try await task.value
        }
    }

    // MARK: - Sending

    /// A refusal the caller can do something about comes back as an ordinary
    /// response, so trying another model works as it does without a server in
    /// between. A decision of the server's is thrown as a `RelayError`.
    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        var clockCorrected = false
        var enrolled = false

        while true {
            let response = try await transport.send(try await signed(request))
            guard let refusal = Refusal(response) else { return response }

            if refusal.code == "clock", !clockCorrected, let time = refusal.now {
                clockCorrected = true
                await state.correctClock(by: time - now().timeIntervalSince1970)
            } else if refusal.code == "not_enrolled", !enrolled {
                enrolled = true
                try await enrol()
            } else if let error = refusal.error {
                throw error
            } else {
                return response
            }
        }
    }

    private func signed(_ request: HTTPRequest) async throws -> HTTPRequest {
        let time = String(Int(now().timeIntervalSince1970 + (await state.clockOffset)))
        let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let text = Self.signedText(
            method: request.method, path: request.url.path, time: time, nonce: nonce,
            bodyHash: identity.sha256(request.body ?? Data()).hexadecimal
        )

        var signed = request
        signed.headers["X-NLLens-App"] = app
        signed.headers["X-NLLens-Device"] = identity.sha256(try identity.publicKey()).base64URL
        signed.headers["X-NLLens-Time"] = time
        signed.headers["X-NLLens-Nonce"] = nonce
        signed.headers["X-NLLens-Signature"] = try identity.signature(for: Data(text.utf8)).base64URL
        return signed
    }

    /// What is signed. The server builds the same text from what it receives,
    /// so changing any part of a request breaks the signature.
    /// `server/test/signing-vector.json` holds both sides to it.
    static func signedText(
        method: String, path: String, time: String, nonce: String, bodyHash: String
    ) -> String {
        ["nllens-v1", method.uppercased(), path, time, nonce, bodyHash].joined(separator: "\n")
    }

    // MARK: - The phone and the server

    /// Introduces this phone to the server. Safe to repeat.
    public func enrol() async throws {
        try await state.enrolOnce { try await introduce() }
    }

    private func introduce() async throws {
        struct Challenge: Decodable { let challenge: String }
        let answer = try await transport.send(post("v1/challenge", Data("{}".utf8)))
        if let error = Refusal(answer)?.error { throw error }
        guard let challenge = try? JSONDecoder().decode(Challenge.self, from: answer.body).challenge else {
            throw RelayError.unavailable
        }

        // The phone's own key is part of what Apple signs, so nobody can take
        // the statement and put a different key next to it.
        let key = try identity.publicKey().base64URL
        let clientData = Data("nllens-enrol-v1\n\(challenge)\n\(key)".utf8)
        let proof = try await identity.attest(identity.sha256(clientData))

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let request = post("v1/devices", try encoder.encode([
            "challenge": challenge,
            "publicKey": key,
            "keyID": proof.keyID,
            "attestation": proof.object.base64EncodedString(),
        ]))

        var response = try await transport.send(try await signed(request))
        if let refusal = Refusal(response), refusal.code == "clock", let time = refusal.now {
            await state.correctClock(by: time - now().timeIntervalSince1970)
            response = try await transport.send(try await signed(request))
        }
        guard (200..<300).contains(response.statusCode) else {
            throw Refusal(response)?.error ?? RelayError.unavailable
        }
    }

    public func account() async throws -> RelayAccount {
        let response = try await send(HTTPRequest(
            url: server.appendingPathComponent("v1/device"), method: "GET", timeout: 15
        ))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = Date.fromServer(text) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: text))
            }
            return date
        }
        guard let account = try? decoder.decode(RelayAccount.self, from: response.body) else {
            throw RelayError.unavailable
        }
        return account
    }

    /// Has the server delete what it holds about this phone.
    ///
    /// A phone it does not know has nothing to delete, so this does not enrol
    /// one just to remove it again.
    public func forget() async throws {
        let request = HTTPRequest(url: server.appendingPathComponent("v1/device"), method: "DELETE", timeout: 15)
        let response = try await transport.send(try await signed(request))
        guard let refusal = Refusal(response), refusal.code != "not_enrolled" else { return }
        throw refusal.error ?? RelayError.unavailable
    }

    private func post(_ path: String, _ body: Data) -> HTTPRequest {
        HTTPRequest(
            url: server.appendingPathComponent(path), method: "POST",
            headers: ["Content-Type": "application/json"], body: body, timeout: 30
        )
    }
}

/// The server's reason, as it says it.
private struct Refusal {
    let code: String
    let now: TimeInterval?
    private let resets: Date?
    private let support: String?

    init?(_ response: HTTPResponse) {
        guard !(200..<300).contains(response.statusCode),
              let root = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
              let code = root["code"] as? String
        else { return nil }
        self.code = code
        now = (root["now"] as? NSNumber)?.doubleValue
        resets = (root["resets"] as? String).flatMap(Date.fromServer)
        support = root["support"] as? String
    }

    /// Nil when it is about the request or the model rather than the phone.
    var error: RelayError? {
        switch code {
        case "upstream", "bad_request", "no_such_model": return nil
        case "daily_limit": return .dailyLimit(resets: resets)
        case "search_limit": return .searchLimit(resets: resets)
        case "busy": return .busy(resets: resets)
        case "too_fast": return .tooFast
        case "too_long": return .tooLong
        case "update_app": return .updateApp
        case "blocked": return .blocked(support: support ?? "the Support ID in Settings")
        case "not_genuine", "signature", "clock", "not_enrolled": return .notGenuine
        default: return .unavailable
        }
    }
}

// MARK: - Models

extension ModelChain {
    /// The server decides which models these are, so a retired one is replaced
    /// for everyone at once. Three, because it keeps three of each.
    public static let relayText = ModelChain(["text-1", "text-2", "text-3"])
    public static let relayVision = ModelChain(["vision-1", "vision-2", "vision-3"])
}

// MARK: - Bytes and dates

extension Data {
    var hexadecimal: String {
        map { byte in
            let digits = String(byte, radix: 16)
            return digits.count == 1 ? "0" + digits : digits
        }.joined()
    }

    var base64URL: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

extension Date {
    /// JavaScript's `toISOString`, which always has milliseconds.
    static func fromServer(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }
}
