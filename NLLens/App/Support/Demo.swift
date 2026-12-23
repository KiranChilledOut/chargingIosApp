#if DEBUG
import NLLensCore
import UIKit

/// The app with its answers written down in advance, for the simulator.
///
/// `-demo` as a launch argument. A simulator has no App Attest and the build
/// machine has no key, so this stands in for the AI and only for the AI: the
/// text is really read from the picture, really masked, grouped, drawn and
/// signed. It is how the app is tested before a release and where the App
/// Store pictures come from. Not in any build that is not a debug build.
enum Demo {

    static private(set) var isOn = false

    static func prepareIfAsked() {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-demo") else {
            shared?.removeObject(forKey: flag)
            return
        }
        isOn = true
        shared?.set(true, forKey: flag)

        if !arguments.contains("-keep") { forgetEverything() }
        let environment = AppEnvironment.shared
        if arguments.contains("-ask") {
            environment.hasBeenIntroduced = false
            environment.hasAgreedToCloudAI = false
        } else {
            environment.choose(cloudAI: !arguments.contains("-offline"))
        }
    }

    /// With `-files`, two pictures as files, the way screenshots are shared.
    /// Without, the example goes out as a picture in memory, which is the
    /// other way apps do it.
    static func filesToShare() -> [URL]? {
        guard ProcessInfo.processInfo.arguments.contains("-files"),
              let picture = UIImage(named: "Example")?.pngData() else { return nil }
        return (1...2).compactMap { number in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("Schermafbeelding \(number).png")
            return (try? picture.write(to: file)) == nil ? nil : file
        }
    }

    /// The extension is started by iOS, without arguments.
    static func continueInExtension() { isOn = shared?.bool(forKey: flag) ?? false }

    private static let flag = "nllens.demo"
    private static var shared: UserDefaults? { BuildSettings.appGroup.flatMap { UserDefaults(suiteName: $0) } }

    private static func forgetEverything() {
        LastResultStore.clear()
        ArchiveStore.deleteAll()
        try? FileManager.default.removeItem(at: AppEnvironment.cacheFileURL())
        try? FileManager.default.removeItem(at: AppEnvironment.memoryFileURL())
        AppEnvironment.shared.settings = .default
    }
}

/// Answers like the server, for the example picture.
///
/// It refuses what the server would refuse: a request that is not signed, that
/// carries a key, or that contains the account number in the picture.
struct DemoServer: HTTPTransport {

    static let url = URL(string: "https://demo.invalid")!

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        // Long enough to see the wait, short enough not to mind.
        try await Task.sleep(for: .milliseconds(500))

        let body = String(decoding: request.body ?? Data(), as: UTF8.self)
        guard request.headers["X-NLLens-Signature"]?.count == 86,
              request.headers["X-NLLens-Device"]?.count == 43,
              request.headers["Authorization"] == nil,
              !body.contains("0417 1643")
        else { return reply(["code": "signature", "detail": "refused"], status: 401) }

        switch request.url.path {
        case "/v1/device":
            return reply([
                "support": "NL12-DEMO", "limited": true, "used": 0.18,
                "resets": ISO8601DateFormatter.string(
                    from: Calendar.current.startOfDay(for: Date()).addingTimeInterval(90_000),
                    timeZone: .gmt, formatOptions: [.withInternetDateTime, .withFractionalSeconds]
                ),
            ])
        case "/v1/search":
            return reply(["answer": Self.found, "results": [[
                "title": "ConsuWijzer: het termijnbedrag van uw energie", "url": "https://www.consuwijzer.nl",
                "content": Self.found,
            ]]])
        default:
            let content = Self.answer(to: body)
            return reply(["choices": [["message": ["role": "assistant", "content": content], "finish_reason": "stop"]]])
        }
    }

    private func reply(_ value: [String: Any], status: Int = 200) -> HTTPResponse {
        HTTPResponse(statusCode: status, body: (try? JSONSerialization.data(withJSONObject: value)) ?? Data())
    }

    // MARK: - What it says

    private static let found = "Your supplier may propose a new monthly amount, but you can ask for a different one."

    private static func answer(to body: String) -> String {
        guard let root = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
              let messages = root["messages"] as? [[String: Any]], let last = messages.last
        else { return "" }

        let system = messages.first?["content"] as? String ?? ""
        if system == Prompts.explainSystem { return explanation }
        if system == Prompts.riskSystem {
            return ProcessInfo.processInfo.arguments.contains("-scam") ? warning : #"{"level":"fine","signals":[],"advice":""}"#
        }
        if system == Prompts.searchPlanSystem { return #"{"query":"termijnbedrag energie weigeren","needs_search":true,"reason":"rules"}"# }
        if system == Prompts.memorySystem { return #"{"facts":[{"key":"energy-amount","label":"Energy, per month","value":"€ 176 from February 2027"}]}"# }
        if system == Prompts.translateSystem, let text = last["content"] as? String, let runs = runs(in: text) {
            return translation(of: runs)
        }
        if system == Prompts.composeSystem(register: .formal) {
            return #"{"dutch":"Ik ga niet akkoord met het nieuwe termijnbedrag. Kunt u het verlagen naar €\u00a0155?","notes":["“Kunt u” is the polite form, right for a company."]}"#
        }
        return """
        No. They are proposing € 176 a month from 1 February, and you can say no before 15 January 2027.

        Tap Change the amount rather than Agree. Before you do, untick the box above it: it is already ticked, and it extends your contract by a year.
        """
    }

    private static let explanation = """
    {"summary":"Your energy company wants to raise your monthly payment from € 148 to € 176.",
     "actions":["Decide before 15 January 2027 whether you agree.","Tap Agree to accept, or Change the amount to ask for a different one."],
     "warnings":["A box is already ticked that extends your contract by one year. Untick it if you do not want that.","The new amount starts on 1 February 2027."]}
    """

    /// With `-scam`, to see what a warning does to the rest of the screen.
    private static let warning = """
    {"level":"danger","headline":"This looks like a scam",
     "signals":["It asks for your password and your PIN.","The address is not that of your energy company."],
     "advice":"Do not fill in anything. Open the company's own app instead."}
    """

    private static func runs(in text: String) -> [(id: Int, nl: String)]? {
        guard let start = text.firstIndex(of: "["),
              let list = try? JSONSerialization.jsonObject(with: Data(text[start...].utf8)) as? [[String: Any]]
        else { return nil }
        return list.compactMap { run in
            guard let id = run["id"] as? Int, let nl = run["text"] as? String else { return nil }
            return (id, nl)
        }
    }

    private static func translation(of runs: [(id: Int, nl: String)]) -> String {
        let units = runs.map { run -> [String: Any] in
            ["id": run.id, "nl": run.nl, "en": english(for: run.nl)]
        }
        return (try? JSONSerialization.data(withJSONObject: units)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }

    /// The closest line in the example. Close rather than equal, because the
    /// text was read from a picture and lines may have been joined.
    static func english(for nl: String) -> String {
        let wanted = words(nl)
        let best = lines.max { score($0.nl, wanted) < score($1.nl, wanted) }
        guard let best, score(best.nl, wanted) >= 0.5 else { return nl }
        return best.en
    }

    private static func score(_ line: String, _ wanted: Set<String>) -> Double {
        let have = words(line)
        guard !have.isEmpty, !wanted.isEmpty else { return 0 }
        return Double(have.intersection(wanted).count) / Double(have.union(wanted).count)
    }

    private static func words(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
    }

    private static let lines: [(nl: String, en: String)] = [
        ("Voorbeeld Energie", "Example Energy"),
        ("Berichten", "Messages"),
        ("Uw termijnbedrag gaat omhoog", "Your monthly payment is going up"),
        ("U heeft meer stroom gebruikt dan verwacht. Daarom verhogen wij uw maandbedrag vanaf 1 februari 2027.",
         "You used more electricity than expected, so we are raising your monthly payment from 1 February 2027."),
        ("Huidig bedrag", "Current amount"),
        ("Nieuw bedrag", "New amount"),
        ("Rekening", "Account"),
        ("Niet mee eens? Laat het ons weten voor 15 januari 2027.", "Don't agree? Let us know before 15 January 2027."),
        ("Ja, verleng mijn contract automatisch met één jaar", "Yes, extend my contract automatically by one year"),
        ("Akkoord", "Agree"),
        ("Bedrag aanpassen", "Change the amount"),
        ("Verbruik", "Usage"),
        ("Facturen", "Bills"),
        ("Contact", "Contact"),
    ]
}
#endif
