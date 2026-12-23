import XCTest
@testable import NLLensCore

final class RedactionChecksumTests: XCTestCase {

    func testValidBSNsPassElfproef() {
        // Hand-computed against weights 9,8,7,6,5,4,3,2,-1.
        XCTAssertTrue(Redactor.isValidBSN("111222333"))
        XCTAssertTrue(Redactor.isValidBSN("123456782"))
    }

    func testInvalidBSNsRejected() {
        XCTAssertFalse(Redactor.isValidBSN("123456789"))
        XCTAssertFalse(Redactor.isValidBSN("000000000"), "all zeros is never a real BSN")
        XCTAssertFalse(Redactor.isValidBSN("12345678"), "too short")
        XCTAssertFalse(Redactor.isValidBSN("1234567890"), "too long")
    }

    func testOrderNumbersAreNotMistakenForBSN() {
        // The reason the checksum exists: most 9-digit runs on screen are
        // order numbers, and masking them would gut the translation.
        let nineDigitRuns = ["100000001", "202512345", "987654321"]
        let flagged = nineDigitRuns.filter { Redactor.isValidBSN($0) }
        XCTAssertTrue(
            flagged.count < nineDigitRuns.count,
            "checksum should reject at least some arbitrary 9-digit runs"
        )
    }

    func testValidIBAN() {
        XCTAssertTrue(Redactor.isValidIBAN("NL91ABNA0417164300"))
        XCTAssertTrue(Redactor.isValidIBAN("NL91 ABNA 0417 1643 00"), "spaced form")
        XCTAssertTrue(Redactor.isValidIBAN("DE89370400440532013000"))
    }

    func testInvalidIBAN() {
        XCTAssertFalse(Redactor.isValidIBAN("NL91ABNA0417164301"), "bad check digits")
        XCTAssertFalse(Redactor.isValidIBAN("NL91"), "too short")
    }

    func testLuhn() {
        XCTAssertTrue(Redactor.isValidLuhn("4111111111111111"))
        XCTAssertTrue(Redactor.isValidLuhn("4539 5787 6362 1486"))
        XCTAssertFalse(Redactor.isValidLuhn("4111111111111112"))
    }
}

/// A picture shows what the text would have hidden, so it is covered in the
/// picture as well before one is sent.
final class LookalikeTests: XCTestCase {

    private func found(_ text: String, _ policy: Redactor.Policy = .standard) -> [String] {
        Redactor.lookalikes(in: text, policy: policy).map { "\($0.kind.rawValue):\(text[$0.range])" }
    }

    func testFindsWhereEachDetailIs() {
        XCTAssertEqual(found("Rekening NL91 ABNA 0417 1643 00 op naam van"), ["IBAN:NL91 ABNA 0417 1643 00"])
        XCTAssertEqual(found("Mail anna@example.nl of bel 0612345678"), ["EMAIL:anna@example.nl", "PHONE:0612345678"])
        XCTAssertEqual(found("Bedrag € 214,60 voor 15 januari"), [])
    }

    func testAMisreadDigitDoesNotLeaveTheNumberShowing() {
        // Both fail their check digits, as they would after one misread
        // character. In the picture the right number is still there.
        let iban = "NL91 ABNA 0417 1643 08"
        let bsn = "123456789"
        XCTAssertTrue(Redactor.redact(text: iban).map.isEmpty)
        XCTAssertEqual(found("IBAN \(iban)"), ["IBAN:\(iban)"])
        XCTAssertEqual(found("BSN: \(bsn)"), ["BSN:\(bsn)"])
    }

    func testFollowsThePostcodeSetting() {
        XCTAssertEqual(found("1012 AB Amsterdam"), [])
        XCTAssertEqual(found("1012 AB Amsterdam", .strict), ["POSTCODE:1012 AB"])
    }
}
