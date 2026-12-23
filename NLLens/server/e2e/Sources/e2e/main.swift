import Crypto
import Foundation
import NLLensCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

// Everything a phone does with the server, in order, over real HTTP. The key
// is in memory here instead of in a Secure Enclave, and the dev server stands
// in for Apple; the rest is what ships.

let server = URL(string: CommandLine.arguments[1])!

struct TestPhone: PhoneIdentity {
    let key = P256.Signing.PrivateKey()
    var genuine = true

    func publicKey() throws -> Data { key.publicKey.x963Representation }
    func signature(for message: Data) throws -> Data { try key.signature(for: message).rawRepresentation }
    func sha256(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }

    func attest(_ clientDataHash: Data) async throws -> Attestation {
        guard genuine else { throw RelayError.openAppFirst }
        struct Made: Decodable { let keyID, attestation: String }
        let response = try await URLSessionTransport().send(HTTPRequest(
            url: server.appendingPathComponent("dev/attest"),
            headers: ["Content-Type": "application/json"],
            body: try JSONEncoder().encode(["clientDataHash": clientDataHash.base64EncodedString()])
        ))
        let made = try JSONDecoder().decode(Made.self, from: response.body)
        return Attestation(keyID: made.keyID, object: Data(base64Encoded: made.attestation)!)
    }
}

func check(_ what: String, _ passed: Bool, _ detail: @autoclosure () -> String = "") {
    print(passed ? "  ok    \(what)" : "  FAIL  \(what)  \(detail())")
    if !passed { exit(1) }
}

func pipeline(_ transport: RelayTransport, settings: AppSettings = .default) -> TranslationPipeline {
    TranslationPipeline(
        client: NebiusClient(configuration: .relay(server: server), transport: transport),
        cache: nil, settings: settings, textModel: .relayText,
        search: TavilyClient(relay: server, transport: transport)
    )
}

let phone = TestPhone()
let transport = RelayTransport(server: server, identity: phone, app: "1.0 (1)")
let blocks = [
    TextBlock(id: 0, text: "Uw rekening is NL91 ABNA 0417 1643 00", box: BoundingBox(x: 0.1, y: 0.1, width: 0.8, height: 0.03), confidence: 1),
    TextBlock(id: 1, text: "Betalen", box: BoundingBox(x: 0.1, y: 0.5, width: 0.3, height: 0.03), confidence: 1),
]

// A new phone: the first request enrols it without anyone asking.
let outcome = try await pipeline(transport).translate(blocks: blocks)
check("a new phone enrols and translates", outcome.blocks.map(\.translatedText) == ["EN Uw rekening is NL91 ABNA 0417 1643 00", "EN Betalen"],
      "\(outcome.blocks.map(\.translatedText))")
check("the first text model answered", outcome.modelUsed == "text-1" && outcome.skippedModels.isEmpty, "\(outcome)")

let picture = Data(repeating: 7, count: 300_000).base64EncodedString()
let explained = try await pipeline(transport).explain(imageBase64: picture, visionModel: .relayVision)
check("a picture gets there and back", explained.model == "vision-1" && explained.value.summary == "A picture of 400000 characters.",
      "\(explained)")

let conversation = ScreenConversation(screenText: "Tarief 0,34 per kWh", termGrounding: "")
var asked = conversation
asked.append(role: .user, text: "Is that a good rate?")
let answer = try await pipeline(transport).answer(in: asked, forceSearch: true)
check("a question is looked up and answered", answer.text == "A stand-in reply." && answer.sources.count == 1, "\(answer)")

let account = try await transport.account()
check("the day's use is counted", account.limited && account.used > 0 && account.used < 0.2, "\(account)")

// The extension: same key, cannot enrol, does not need to.
var shared = phone
shared.genuine = false
let fromExtension = RelayTransport(server: server, identity: shared, app: "1.0 (1)")
let again = try await pipeline(fromExtension).translate(blocks: blocks)
check("the extension uses the app's enrolment", again.blocks.count == 2)

// Another phone that nobody vouched for.
do {
    _ = try await pipeline(RelayTransport(server: server, identity: TestPhone(genuine: false), app: "1.0 (1)")).translate(blocks: blocks)
    check("an unknown phone is refused", false)
} catch {
    check("an unknown phone is refused", error as? RelayError == .openAppFirst, "\(error)")
}

// A clock an hour off is put right by the server.
let slow = RelayTransport(server: server, identity: phone, app: "1.0 (1)", now: { Date().addingTimeInterval(-3600) })
let late = try await slow.account()
check("a wrong clock is corrected", late.support == account.support)

try await transport.forget()
do {
    _ = try await fromExtension.account()
    check("a forgotten phone is forgotten", false)
} catch {
    check("a forgotten phone is forgotten", error as? RelayError == .openAppFirst, "\(error)")
}
let back = try await transport.account()
check("and comes back with the same day's count", back.used >= account.used, "\(back) \(account)")
print("End to end: passed")
