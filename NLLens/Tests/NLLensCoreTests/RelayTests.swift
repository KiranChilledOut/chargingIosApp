import XCTest
@testable import NLLensCore

/// The app's side of the conversation with the server that holds the keys.
/// `server/test` covers the other side, and `server/e2e` runs the two together.
final class RelayTests: XCTestCase {

    // MARK: - What is sent

    func testTheAppAndTheServerSignTheSameText() throws {
        struct Vector: Decodable {
            let method, path, time, nonce, bodySHA256, signedText: String
        }
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("server/test/signing-vector.json")
        let vector = try JSONDecoder().decode(Vector.self, from: Data(contentsOf: file))

        XCTAssertEqual(
            RelayTransport.signedText(
                method: vector.method, path: vector.path, time: vector.time,
                nonce: vector.nonce, bodyHash: vector.bodySHA256
            ),
            vector.signedText
        )
    }

    func testARequestIsSignedAndCarriesNoKey() async throws {
        let relay = FakeRelay()
        let client = relay.client(for: FakePhone(enrolled: relay))

        _ = try await client.complete(messages: [.user("Dag")], model: "text-1")

        let request = try XCTUnwrap(relay.requests.first)
        XCTAssertEqual(request.url.absoluteString, "https://relay.test/v1/chat/completions")
        XCTAssertNil(request.headers["Authorization"])
        XCTAssertEqual(request.headers["X-NLLens-App"], "1.0 (5)")
        XCTAssertEqual(request.headers["X-NLLens-Time"], "1000000")
        let signed = RelayTransport.signedText(
            method: "POST", path: "/v1/chat/completions", time: "1000000",
            nonce: try XCTUnwrap(request.headers["X-NLLens-Nonce"]),
            bodyHash: FakePhone.digest(request.body!).hexadecimal
        )
        XCTAssertEqual(
            request.headers["X-NLLens-Signature"],
            FakePhone.sign(Data(signed.utf8)).base64URL
        )
    }

    func testTwoIdenticalRequestsAreNotSignedAlike() async throws {
        let relay = FakeRelay()
        let client = relay.client(for: FakePhone(enrolled: relay))
        for _ in 0..<2 { _ = try await client.complete(messages: [.user("Dag")], model: "text-1") }
        XCTAssertNotEqual(
            relay.requests[0].headers["X-NLLens-Nonce"], relay.requests[1].headers["X-NLLens-Nonce"]
        )
    }

    func testSearchGoesThroughTheServerWithoutAKeyToo() async throws {
        let relay = FakeRelay()
        let search = TavilyClient(relay: relay.url, transport: relay.transport(for: FakePhone(enrolled: relay)))
        XCTAssertTrue(search.isUsable)

        let found = try await search.search("energietarief 2026")

        XCTAssertEqual(found.answer, "found")
        XCTAssertEqual(relay.requests.first?.url.path, "/v1/search")
        XCTAssertNil(relay.requests.first?.headers["Authorization"])
    }

    // MARK: - Enrolling

    func testANewPhoneEnrolsAndTheRequestThenGoesThrough() async throws {
        let relay = FakeRelay()
        let phone = FakePhone()

        let answer = try await relay.client(for: phone).complete(messages: [.user("Dag")], model: "text-1")

        XCTAssertEqual(answer, "hello")
        XCTAssertEqual(relay.paths, [
            "/v1/chat/completions", "/v1/challenge", "/v1/devices", "/v1/chat/completions",
        ])
        let key = try phone.publicKey().base64URL
        XCTAssertEqual(
            phone.attested, [FakePhone.digest(Data("nllens-enrol-v1\nfresh\n\(key)".utf8))],
            "Apple has to sign for this phone's key, not just for the challenge"
        )
        let sent = try XCTUnwrap(relay.requests[2].body)
        let body = try JSONDecoder().decode([String: String].self, from: sent)
        XCTAssertEqual(body, [
            "challenge": "fresh", "publicKey": key, "keyID": "a2V5",
            "attestation": Data("statement".utf8).base64EncodedString(),
        ])
    }

    func testSeveralRequestsAtOnceEnrolOnce() async throws {
        let relay = FakeRelay()
        let phone = FakePhone(attestationTakes: .milliseconds(80))
        let client = relay.client(for: phone)

        try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<6 { group.addTask { try await client.complete(messages: [.user("Dag")], model: "text-1") } }
            for try await answer in group { XCTAssertEqual(answer, "hello") }
        }
        XCTAssertEqual(phone.attested.count, 1)
    }

    func testAnExtensionAsksForTheAppToBeOpened() async {
        let relay = FakeRelay()
        let extensionPhone = FakePhone(canAttest: false)
        await assertThrows(.openAppFirst) {
            try await relay.client(for: extensionPhone).complete(messages: [.user("Dag")], model: "text-1")
        }
        // Once the app has enrolled the same key, the extension just works.
        relay.enrolledKeys.insert(try! extensionPhone.publicKey())
        let answer = try? await relay.client(for: extensionPhone).complete(messages: [.user("Dag")], model: "text-1")
        XCTAssertEqual(answer, "hello")
    }

    func testAPhoneTheServerKeepsRefusingIsNotAskedForever() async {
        let relay = FakeRelay()
        relay.answer = { _ in .refusal("not_enrolled", status: 401) }
        await assertThrows(.notGenuine) {
            try await relay.client(for: FakePhone(enrolled: relay)).complete(messages: [.user("Dag")], model: "text-1")
        }
        XCTAssertEqual(relay.paths.filter { $0 == "/v1/chat/completions" }.count, 2)
    }

    // MARK: - The clock

    func testAPhoneWithAWrongClockIsCorrectedAndStaysCorrected() async throws {
        let relay = FakeRelay(clock: 1_005_000)
        let client = relay.client(for: FakePhone(enrolled: relay))

        _ = try await client.complete(messages: [.user("Dag")], model: "text-1")
        _ = try await client.complete(messages: [.user("Hoi")], model: "text-1")

        XCTAssertEqual(
            relay.requests.map { $0.headers["X-NLLens-Time"] }, ["1000000", "1005000", "1005000"]
        )
    }

    func testEnrollingWithAWrongClockWorks() async throws {
        let relay = FakeRelay(clock: 900_000)
        let transport = relay.transport(for: FakePhone())
        try await transport.enrol()
        XCTAssertEqual(relay.enrolledKeys.count, 1)
    }

    // MARK: - When the server says no

    func testEachRefusalReachesThePersonAsWhatItIs() async throws {
        let midnight = Date(timeIntervalSince1970: 1_798_070_400)
        let expected: [(String, Int, RelayError)] = [
            ("daily_limit", 429, .dailyLimit(resets: midnight)),
            ("search_limit", 429, .searchLimit(resets: midnight)),
            ("busy", 503, .busy(resets: midnight)),
            ("too_fast", 429, .tooFast),
            ("too_long", 413, .tooLong),
            ("update_app", 426, .updateApp),
            ("blocked", 403, .blocked(support: "AB12-CD34")),
            ("not_genuine", 403, .notGenuine),
            ("signature", 401, .notGenuine),
            ("unavailable", 503, .unavailable),
            ("not_set_up", 503, .unavailable),
            ("internal", 500, .unavailable),
            ("something new", 418, .unavailable),
        ]
        for (code, status, error) in expected {
            let relay = FakeRelay()
            relay.answer = { _ in .refusal(code, status: status) }
            await assertThrows(error, code) {
                try await relay.client(for: FakePhone(enrolled: relay)).complete(messages: [.user("Dag")], model: "text-1")
            }
            XCTAssertEqual(relay.requests.count, 1, "\(code) is a decision, so it is not asked again")
        }
    }

    func testADecisionIsNotTriedOnTheOtherModels() async {
        let relay = FakeRelay()
        relay.answer = { _ in .refusal("daily_limit", status: 429) }
        let client = relay.client(for: FakePhone(enrolled: relay))
        do {
            _ = try await ModelFallback.run(chain: .relayText) { model in
                try await client.complete(messages: [.user("Dag")], model: model)
            }
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual(relay.requests.count, 1)
        }
    }

    func testAModelThatIsGoneIsReplacedByTheNext() async throws {
        let relay = FakeRelay()
        relay.answer = { request in
            String(decoding: request.body ?? Data(), as: UTF8.self).contains("text-1")
                ? .refusal("upstream", status: 404) : nil
        }
        let client = relay.client(for: FakePhone(enrolled: relay))
        let attempt = try await ModelFallback.run(chain: .relayText) { model in
            try await client.complete(messages: [.user("Dag")], model: model)
        }
        XCTAssertEqual(attempt.model, "text-2")
        XCTAssertEqual(attempt.value, "hello")
    }

    func testMessagesSayWhenItStartsAgainInLocalTime() {
        let midnightUTC = Date(timeIntervalSince1970: 1_798_070_400)
        let amsterdam = TimeZone(identifier: "Europe/Amsterdam")!
        let message = RelayError.dailyLimit(resets: midnightUTC)
            .userMessage(timeZone: amsterdam, locale: Locale(identifier: "nl_NL"))
        XCTAssertTrue(message.contains("01:00"), message)
        XCTAssertEqual(RelayError.updateApp.localizedDescription, RelayError.updateApp.userMessage,
                       "screens that only know Error still show the real reason")
    }

    // MARK: - The account

    func testTheAccountIsReadAsTheServerWritesIt() async throws {
        let relay = FakeRelay()
        let account = try await relay.transport(for: FakePhone(enrolled: relay)).account()
        XCTAssertEqual(account, RelayAccount(
            support: "AB12-CD34", limited: true, used: 0.35, resets: Date(timeIntervalSince1970: 1_798_070_400)
        ))
    }

    func testForgettingAPhoneTheServerDoesNotKnowDoesNotEnrolIt() async throws {
        let relay = FakeRelay()
        let phone = FakePhone()
        try await relay.transport(for: phone).forget()
        XCTAssertEqual(relay.paths, ["/v1/device"])
        XCTAssertTrue(phone.attested.isEmpty)
    }

    // MARK: -

    private func assertThrows<T>(
        _ expected: RelayError, _ note: String = "", line: UInt = #line, _ work: () async throws -> T
    ) async {
        do {
            _ = try await work()
            XCTFail("expected \(expected) \(note)", line: line)
        } catch {
            XCTAssertEqual(error as? RelayError, expected, note, line: line)
        }
    }
}

// MARK: - Stand-ins

/// Enough of the server to have the conversation. It checks nothing it is not
/// asked to: `server/test` is where the checking is tested.
private final class FakeRelay: HTTPTransport, @unchecked Sendable {
    let url = URL(string: "https://relay.test")!
    private let lock = NSLock()
    private var recorded: [HTTPRequest] = []
    var enrolledKeys: Set<Data> = []
    /// Overrides the answer to a signed request.
    var answer: ((HTTPRequest) -> HTTPResponse?)?
    private let clock: Double

    init(clock: Double = 1_000_000) { self.clock = clock }

    var requests: [HTTPRequest] { lock.withLock { recorded } }
    var paths: [String] { requests.map(\.url.path) }

    func transport(for phone: FakePhone) -> RelayTransport {
        RelayTransport(server: url, identity: phone, app: "1.0 (5)", transport: self,
                       now: { Date(timeIntervalSince1970: 1_000_000) })
    }

    func client(for phone: FakePhone) -> NebiusClient {
        NebiusClient(configuration: .relay(server: url), transport: transport(for: phone), sleeper: { _ in })
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        lock.withLock { respond(to: request) }
    }

    private func respond(to request: HTTPRequest) -> HTTPResponse {
        recorded.append(request)
        if request.url.path == "/v1/challenge" { return .json(#"{"challenge":"fresh"}"#) }

        let known = enrolledKeys.contains { FakePhone.digest($0).base64URL == request.headers["X-NLLens-Device"] }
        let enrolling = request.url.path == "/v1/devices"
        if !known, !enrolling { return .refusal("not_enrolled", status: 401) }
        if abs(clock - Double(request.headers["X-NLLens-Time"] ?? "0")!) > 300 {
            return .json(#"{"code":"clock","now":\#(Int(clock))}"#, status: 401)
        }
        if enrolling {
            let body = try! JSONDecoder().decode([String: String].self, from: request.body!)
            let text = body["publicKey"]!.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            enrolledKeys.insert(Data(base64Encoded: text + String(repeating: "=", count: (4 - text.count % 4) % 4))!)
            return .json(#"{"device":"d","support":"AB12-CD34"}"#, status: 201)
        }
        if let given = answer?(request) { return given }
        switch request.url.path {
        case "/v1/search": return .json(#"{"answer":"found","results":[]}"#)
        case "/v1/device": return .json(#"{"support":"AB12-CD34","limited":true,"used":0.35,"resets":"2026-12-24T00:00:00.000Z"}"#)
        default: return .json(#"{"choices":[{"message":{"content":"hello"}}]}"#)
        }
    }
}

private extension HTTPResponse {
    static func json(_ text: String, status: Int = 200) -> HTTPResponse {
        HTTPResponse(statusCode: status, body: Data(text.utf8))
    }

    static func refusal(_ code: String, status: Int) -> HTTPResponse {
        .json(#"{"code":"\#(code)","detail":"d","support":"AB12-CD34","resets":"2026-12-24T00:00:00.000Z"}"#, status: status)
    }
}

private final class FakePhone: PhoneIdentity, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var made: UInt8 = 0

    private let key: Data
    private let canAttest: Bool
    private let attestationTakes: Duration
    private let lock = NSLock()
    private var asked: [Data] = []

    init(enrolled relay: FakeRelay? = nil, canAttest: Bool = true, attestationTakes: Duration = .zero) {
        let number = Self.lock.withLock { () -> UInt8 in Self.made &+= 1; return Self.made }
        key = Data([4]) + Data(repeating: number, count: 64)
        self.canAttest = canAttest
        self.attestationTakes = attestationTakes
        relay?.enrolledKeys.insert(key)
    }

    var attested: [Data] { lock.withLock { asked } }

    func publicKey() throws -> Data { key }
    func signature(for message: Data) throws -> Data { Self.sign(message) }
    func sha256(_ data: Data) -> Data { Self.digest(data) }

    func attest(_ clientDataHash: Data) async throws -> Attestation {
        guard canAttest else { throw RelayError.openAppFirst }
        lock.withLock { asked.append(clientDataHash) }
        try await Task.sleep(for: attestationTakes)
        return Attestation(keyID: "a2V5", object: Data("statement".utf8))
    }

    /// Not SHA-256: Core has none, and only that both sides agree matters.
    static func digest(_ data: Data) -> Data {
        var state = [UInt8](repeating: 7, count: 32)
        for (index, byte) in data.enumerated() { state[index % 32] = state[index % 32] &* 31 &+ byte &+ UInt8(index % 251) }
        return Data(state)
    }

    static func sign(_ message: Data) -> Data { digest(message) + digest(Data(message.reversed())) }
}
