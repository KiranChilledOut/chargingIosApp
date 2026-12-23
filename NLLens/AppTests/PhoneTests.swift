import CryptoKit
import NLLensCore
import Security
import UIKit
import XCTest
@testable import NLLens

/// What only a real iPhone system can answer: does the masking work on pixels,
/// does the key sign, and can the extension reach what the app keeps.
final class PictureTests: XCTestCase {

    private func example() throws -> UIImage { try XCTUnwrap(UIImage(named: "Example")) }

    private func read(_ image: UIImage) throws -> String {
        try VisionOCR.recognize(cgImage: XCTUnwrap(image.cgImage)).map(\.text).joined(separator: "\n")
    }

    func testPersonalDetailsAreCoveredInThePictureThatIsSent() throws {
        let original = try read(example())
        XCTAssertTrue(original.contains("0417"), "the example shows an account number:\n\(original)")

        let sent = try Picture.forAI(example(), policy: .standard)
        let picture = try XCTUnwrap(Data(base64Encoded: sent).flatMap(UIImage.init(data:)))
        let text = try read(picture)

        for part in ["NL91", "ABNA", "0417", "1643"] { XCTAssertFalse(text.contains(part), "\(part) still shows:\n\(text)") }
        XCTAssertTrue(text.contains("IBAN"), "it says what was there:\n\(text)")
        for rest in ["Akkoord", "176,00", "contract"] { XCTAssertTrue(text.contains(rest), "\(rest) was covered too:\n\(text)") }
        XCTAssertLessThanOrEqual(max(picture.size.width, picture.size.height), 2000)
        attach(picture, "what is sent")
    }

    func testAPhotoLyingOnItsSideIsTurnedBeforeItIsRead() throws {
        // As a camera stores a portrait photo: sideways, with a note.
        let upright = try example()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: upright.size.height, height: upright.size.width)
        let sideways = UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.cgContext.translateBy(x: 0, y: size.height)
            context.cgContext.rotate(by: -.pi / 2)
            upright.draw(at: .zero)
        }
        let photo = UIImage(cgImage: try XCTUnwrap(sideways.cgImage), scale: 1, orientation: .right)

        let turned = Picture.upright(photo)

        XCTAssertEqual(turned.imageOrientation, .up)
        XCTAssertEqual(turned.size, upright.size)
        XCTAssertTrue(try read(turned).contains("Akkoord"))

        // The same for one that arrives as a file, with the note inside it.
        let file = try XCTUnwrap(photo.jpegData(compressionQuality: 0.9))
        let loaded = try XCTUnwrap(Picture.load(file))
        XCTAssertEqual(loaded.size, upright.size)
        XCTAssertTrue(try read(loaded).contains("Akkoord"))
    }

    func testALargePhotoIsMadeSmaller() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let large = UIGraphicsImageRenderer(size: CGSize(width: 6000, height: 4000), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 6000, height: 4000))
        }
        XCTAssertEqual(Picture.upright(large).size, CGSize(width: 4243, height: 2828))
    }

    func testATallPageStaysLegible() throws {
        // Four screens joined into one: long, but no larger than a photo.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 1206, height: 9000)
        let tall = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        XCTAssertEqual(Picture.upright(tall).size, size)
    }

    /// The share sheet's pictures wait as files and are opened one by one.
    func testAFileIsOpenedAsThePictureItWas() throws {
        let original = try example()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }

        try XCTUnwrap(original.pngData()).write(to: file)
        XCTAssertTrue(Picture.isOne(at: file))
        let opened = try XCTUnwrap(IncomingPicture.file(file).open())
        XCTAssertEqual(opened.size, CGSize(width: original.size.width * original.scale, height: original.size.height * original.scale))
        XCTAssertTrue(try read(opened).contains("Akkoord"))

        try Data("geen plaatje".utf8).write(to: file)
        XCTAssertFalse(Picture.isOne(at: file))
        XCTAssertNil(IncomingPicture.file(file).open())
    }

    /// Everything the example says, and where. The positions are kept with
    /// the pictures: they are what the drawing starts from.
    func testTheExampleIsReadWhole() throws {
        let found = try VisionOCR.recognize(cgImage: XCTUnwrap(example().cgImage))
        let text = found.map(\.text).joined(separator: "\n")
        for line in ["Voorbeeld Energie", "termijnbedrag", "februari 2027", "Huidig bedrag", "176,00", "januari 2027", "Akkoord", "Bedrag aanpassen", "Facturen"] {
            XCTAssertTrue(text.contains(line), "\(line) is missing:\n\(text)")
        }
        let attachment = XCTAttachment(data: try JSONEncoder().encode(found), uniformTypeIdentifier: "public.json")
        attachment.name = "reading"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func attach(_ image: UIImage, _ name: String) {
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

/// The English drawn over the Dutch, with the phone's own recogniser and fonts.
final class OverlayTests: XCTestCase {

    func testTheEnglishIsThereToReadAndTheDutchIsGone() throws {
        try check(Picture.upright(XCTUnwrap(UIImage(named: "Example"))), "drawn")
    }

    /// As it reaches the share sheet from an app that has it in memory. The
    /// recogniser then takes the tick box for part of the line beside it, and
    /// "one year" once stayed in Dutch.
    func testAJPEGOfItComesOutTheSame() throws {
        let jpeg = try XCTUnwrap(XCTUnwrap(UIImage(named: "Example")).jpegData(compressionQuality: 0.95))
        try check(XCTUnwrap(Picture.load(jpeg)), "drawn from a JPEG")
    }

    private func check(_ dutch: UIImage, _ name: String) throws {
        let before = try XCTUnwrap(dutch.cgImage)
        let found = try VisionOCR.recognize(cgImage: before)
        let reading = XCTAttachment(data: try JSONEncoder().encode(found), uniformTypeIdentifier: "public.json")
        reading.name = "\(name), read"
        reading.lifetime = .keepAlways
        add(reading)

        let blocks = BlockGrouping.group(found).map {
            TranslatedBlock(id: $0.id, sourceText: $0.text, translatedText: DemoServer.english(for: $0.text), box: $0.box, lines: $0.lines)
        }
        let after = try XCTUnwrap(OverlayRenderer.render(image: dutch, blocks: blocks).cgImage)

        let attachment = XCTAttachment(image: UIImage(cgImage: after))
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)

        // Read back by the same recogniser: nothing cut off, nothing on top of
        // anything else.
        let text = try VisionOCR.recognize(cgImage: after).map(\.text).joined(separator: " ")
        for english in ["Example Energy", "Your monthly payment", "going up", "so we are raising", "February 2027", "Current amount", "176,00", "Account", "Let us know before 15 January", "extend my contract", "one year", "Agree", "Change the amount", "Usage", "Bills"] {
            XCTAssertTrue(text.contains(english), "\(english) is missing:\n\(text)")
        }
        for word in ["termijnbedrag", "omhoog", "Huidig", "Rekening", "verleng", "jaar", "Akkoord", "aanpassen", "Verbruik"] {
            XCTAssertFalse(text.contains(word), "\(word) still shows:\n\(text)")
        }

        // The tick box is untouched: it is what the text next to it is about.
        let rows = 1634..<1698
        let was = try XCTUnwrap(Pixels(rows: rows, of: before)), now = try XCTUnwrap(Pixels(rows: rows, of: after))
        let changed = (0..<rows.count * was.width * 4).filter { (60..<132).contains($0 / 4 % was.width) && abs(Int(was.bytes[$0]) - Int(now.bytes[$0])) > 3 }
        XCTAssertTrue(changed.isEmpty, "\(changed.count) values differ")
    }

    /// Set in the size, weight and colour it had, whatever the box says.
    func testTheRecognisersLinesAreMeasured() throws {
        let picture = try XCTUnwrap(Picture.upright(XCTUnwrap(UIImage(named: "Example"))).cgImage)
        let found = try VisionOCR.recognize(cgImage: picture)
        XCTAssertEqual(found.filter { $0.look?.slope != 0 }.map(\.text), [], "every line on a screen is level")

        let looks = Dictionary(found.map { ($0.text, $0.look) }, uniquingKeysWith: { first, _ in first })
        func look(_ text: String) throws -> LineLook { try XCTUnwrap(looks[text] ?? nil, "\(looks.keys)") }

        let expected: [(String, Double, LineLook.Weight)] = [
            ("Voorbeeld Energie", 66, .bold), ("Akkoord", 51, .bold), ("Huidig bedrag", 46.5, .regular), ("Rekening", 46.5, .regular),
        ]
        for (text, size, weight) in expected {
            XCTAssertEqual(try look(text).fontSize / size, 1.03, accuracy: 0.08, text)
            XCTAssertEqual(try look(text).weight, weight, text)
        }
        XCTAssertLessThan(try look("Bedrag aanpassen").ink.distance(to: RGB(red: 15, green: 90, blue: 67)), 24)
        XCTAssertEqual(try look("Huidig bedrag").left, try look("Rekening").left, accuracy: 2)
    }
}

final class PhoneKeyTests: XCTestCase {

    func testTheKeySignsTheWayTheServerChecks() throws {
        let phone = ThisPhone.shared
        let message = Data("nllens-v1\nPOST\n/v1/search".utf8)
        let point = try phone.publicKey()
        XCTAssertEqual(point.count, 65)

        let signature = try phone.signature(for: message)
        XCTAssertEqual(signature.count, 64)
        XCTAssertTrue(try P256.Signing.PublicKey(x963Representation: point).isValidSignature(
            P256.Signing.ECDSASignature(rawRepresentation: signature), for: message
        ))
        XCTAssertEqual(try phone.publicKey(), point, "the same key every time")
    }

    func testTheKeyIsWhereTheExtensionCanReachIt() throws {
        _ = try ThisPhone.shared.publicKey()
        let group = try XCTUnwrap(BuildSettings.appGroup)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.nllens.keys",
            kSecAttrAccount as String: Keychain.Item.phoneKey.rawValue,
            kSecAttrAccessGroup as String: group,
        ]
        XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, nil), errSecSuccess)
    }

    func testOfTwoWhoComeFirstBothGoOnWithOneKey() throws {
        _ = try ThisPhone.shared.publicKey()
        let kept = try XCTUnwrap(Keychain.data(for: .phoneKey))
        XCTAssertEqual(Keychain.dataOnce(Data("another".utf8), for: .phoneKey), kept)
        XCTAssertEqual(Keychain.data(for: .phoneKey), kept)
    }
}

final class SharingTests: XCTestCase {

    func testHistoryAndSettingsAreInTheSharedFolder() throws {
        let group = try XCTUnwrap(BuildSettings.appGroup)
        let shared = try XCTUnwrap(FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group))
        XCTAssertEqual(AppEnvironment.containerURL(), shared)
    }

    func testTheExtensionIsInsideTheAppAndMatchesIt() throws {
        let folder = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let bundle = try XCTUnwrap(Bundle(url: folder.appendingPathComponent("NLLensTranslate.appex")))
        let app = try XCTUnwrap(Bundle.main.infoDictionary)
        let info = try XCTUnwrap(bundle.infoDictionary)

        XCTAssertEqual(bundle.bundleIdentifier, Bundle.main.bundleIdentifier.map { $0 + ".translate" })
        for key in ["CFBundleShortVersionString", "CFBundleVersion", "NLLensAppGroup"] {
            XCTAssertEqual(info[key] as? String, app[key] as? String, key)
        }
        XCTAssertEqual(info["CFBundleDisplayName"] as? String, "Translate to English")
    }

    func testDeletingAScreenDeletesEveryCopyOfIt() throws {
        let picture = try XCTUnwrap(UIImage(named: "Example"))
        let line = TranslatedBlock(id: 0, sourceText: "Geheim", translatedText: "Secret \(UUID())", box: BoundingBox(x: 0, y: 0, width: 1, height: 0.1))
        LastResultStore.store(original: picture, rendered: picture, outcome: TranslationOutcome(blocks: [line]))
        let entry = try XCTUnwrap(ArchiveStore.save(snapshot: XCTUnwrap(LastResultStore.load())))

        ArchiveStore.delete(entry)

        XCTAssertFalse(ArchiveStore.all().contains { $0.id == entry.id })
        XCTAssertNil(LastResultStore.load(), "the Screen tab would still have shown it")
    }

    /// Nothing may be sent before someone has agreed to it, whatever else is
    /// set up.
    func testNothingCanBeSentWithoutAYes() async throws {
        let environment = AppEnvironment.shared
        defer { environment.choose(cloudAI: true) }

        environment.choose(cloudAI: false)
        environment.settings.cloudEnabled = true
        XCTAssertFalse(environment.usesCloudAI)
        XCTAssertNotNil(environment.obstacle)
        XCTAssertTrue(environment.needsChoice)

        let block = TextBlock(id: 0, text: "Nooit eerder vertaald \(UUID())", box: BoundingBox(x: 0, y: 0, width: 1, height: 0.1), confidence: 1)
        do {
            _ = try await environment.pipeline().translate(blocks: [block])
            XCTFail("it was sent")
        } catch {
            XCTAssertEqual(error as? PipelineError, .cloudDisabled)
        }
    }
}
