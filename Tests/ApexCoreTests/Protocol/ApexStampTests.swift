import XCTest
@testable import ApexCore

/// The form of a stamp is the pump's protocol: decimal digits on 4.10, plain bytes on a newer one.
final class ApexStampTests: XCTestCase {

    private func frame(_ hex: String) -> ApexResponseFrame {
        ApexResponseFrame(hexToBytes(hex))
    }

    override func tearDown() {
        ApexStamp.digits = false
        super.tearDown()
    }

    func testTheProtocolSetsTheForm() {
        XCTAssertTrue(ApexVersion(firmware: [6, 25], protocolMajor: 4, protocolMinor: 10, unknown: [0, 0]).stampsInDigits)
        XCTAssertFalse(ApexVersion(firmware: [6, 28], protocolMajor: 4, protocolMinor: 11, unknown: [0, 0]).stampsInDigits)
        XCTAssertFalse(ApexVersion(firmware: [1, 1, 1], protocolMajor: 4, protocolMinor: 12, unknown: [0, 0]).stampsInDigits)
    }

    func testARecordOfA410PumpReadsInDecimalDigits() throws {
        ApexStamp.digits = true
        // Every byte of the stamp is two decimal digits: 0x25 is the year 25, 0x13 the hour 13.
        let record = try XCTUnwrap(ApexBolusRecord.decode(frame("aa 16 80 a3 21 00 25 01 21 13 08 59 00 00 00 00 68 00 68 00 34 b5")))
        XCTAssertEqual(record.clockSeconds, utcKey(2025, 1, 21, 13, 8, 59))
        XCTAssertFalse(record.dateBroken)
        XCTAssertEqual(record.extendedDeliveredUnits, 2.6, accuracy: 1e-9)
    }

    func testARecordOfANewerPumpReadsPlain() throws {
        // Every byte of the stamp is the number itself: 0x1a is the year 26, 0x0f the minute 15.
        let record = try XCTUnwrap(ApexBolusRecord.decode(frame("aa 16 80 a3 21 00 1a 0b 0b 08 0f 3b 14 00 14 00 00 00 00 00 cb 30")))
        XCTAssertEqual(record.clockSeconds, utcKey(2026, 11, 11, 8, 15, 59))
    }

    func testTheSameBytesReadByTheFormNotByWhichReadingIsNearerToNow() {
        // 0x19 0x01 0x15 0x10 0x08 0x30: plain 21.01.2025 16:08:48, in digits 15.01.2019 10:08:30.
        let bytes = frame("aa 16 80 a3 21 00 19 01 15 10 08 30 00 00 00 00 00 00 00 00 00 00")
        XCTAssertEqual(ApexStamp.clockSeconds(bytes, 2), utcKey(2025, 1, 21, 16, 8, 48))
        ApexStamp.digits = true
        XCTAssertEqual(ApexStamp.clockSeconds(bytes, 2), utcKey(2019, 1, 15, 10, 8, 30))
    }

    func testAStampThatDoesNotReadInTheFormStaysAsItStands() throws {
        ApexStamp.digits = true
        // 0x1a is not two digits: read plain, as it stands.
        let notDigits = frame("aa 16 80 a3 21 00 1a 0b 0b 08 0f 3b 00 00 00 00 00 00 00 00 00 00")
        XCTAssertEqual(ApexStamp.clockSeconds(notDigits, 2), utcKey(2026, 11, 11, 8, 15, 59))
        // No month and no day: the blank cell, and the day the pump keeps with no date.
        let blank = frame("aa 16 80 a3 21 00 00 00 00 00 00 3b 00 00 00 00 00 00 00 00 36 01")
        XCTAssertTrue(try XCTUnwrap(ApexBolusRecord.decode(blank)).dateBroken)
        XCTAssertLessThan(ApexStamp.daySeconds(blank, 2), utcKey(2000, 1, 1))
    }

    func testADateOfThreeBytesReadsInBothForms() {
        let plain = frame("aa 12 80 a3 26 00 00 00 00 00 00 00 1a 0b 0b 00 00 00")
        XCTAssertEqual(ApexStamp.daySeconds(plain, 8), utcKey(2026, 11, 11))
        ApexStamp.digits = true
        let digits = frame("aa 12 80 a3 26 00 00 00 00 00 00 00 25 01 21 00 00 00")
        XCTAssertEqual(ApexStamp.daySeconds(digits, 8), utcKey(2025, 1, 21))
    }
}
