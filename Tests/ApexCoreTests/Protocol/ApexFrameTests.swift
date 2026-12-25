import XCTest
@testable import ApexCore

final class ApexFrameTests: XCTestCase {

    /// Placeholder serial, not a real device.
    private let serial = "12345678"

    /// A serial of the expected shape: the identity prefix then eight digits.
    private var identity: [UInt8] { try! ApexFrame.identityOf(serial) }

    func testIdentityIsThePrefixFollowedByTheSerialNumber() {
        XCTAssertEqual(identity.count, 12)
        XCTAssertEqual(String(decoding: identity, as: UTF8.self), ApexFrame.identityPrefix + serial)
    }

    func testASerialOfTheWrongLengthIsRejected() {
        XCTAssertThrowsError(try ApexFrame.identityOf("1234567"))
        XCTAssertThrowsError(try ApexFrame.identityOf("123456789"))
    }

    func testANonNumericSerialIsRejected() {
        XCTAssertThrowsError(try ApexFrame.identityOf("1234567X"))
    }

    func testOnlyAnEightDigitSerialIsUsable() {
        XCTAssertTrue(ApexFrame.isValidSerial(serial))
        XCTAssertTrue(ApexFrame.isValidSerial(" \(serial) "))
        XCTAssertFalse(ApexFrame.isValidSerial("1234567"))
        XCTAssertFalse(ApexFrame.isValidSerial("123456789"))
        XCTAssertFalse(ApexFrame.isValidSerial("1234567X"))
        XCTAssertFalse(ApexFrame.isValidSerial(""))
    }

    func testAReadRequestHasTheLayoutSeenOnTheWire() throws {
        // Status read: 35 14 00 A3 00 AA <identity> <CRC>
        let frame = try ApexFrame.buildRequest(
            group: ApexProtocol.groupControl,
            mode: ApexProtocol.modeHistory,
            opcode: ApexProtocol.ReadOpcode.statusV1,
            identity: identity
        )
        XCTAssertEqual(frame.count, 20)
        XCTAssertEqual(frame[0], 0x35)
        XCTAssertEqual(frame[1], 0x14) // declared length 20, low byte
        XCTAssertEqual(frame[2], 0x00)
        XCTAssertEqual(frame[3], 0xA3)
        XCTAssertEqual(frame[4], 0x00)
        XCTAssertEqual(frame[5], 0xAA) // no parameter
        XCTAssertEqual(Array(frame[6..<18]), identity)
        XCTAssertTrue(CrcUtil.isFrameValid(frame))
    }

    func testTheDeclaredLengthAlwaysEqualsTheRealFrameLength() throws {
        for payloadSize in [0, 1, 4, 96] {
            let frame = try ApexFrame.buildRequest(
                group: ApexProtocol.groupControl,
                mode: ApexProtocol.modeControl,
                opcode: ApexProtocol.ControlOpcode.writeBasalProfile,
                identity: identity,
                payload: [UInt8](repeating: 0, count: payloadSize)
            )
            let declared = Int(frame[1]) | (Int(frame[2]) << 8)
            XCTAssertEqual(declared, frame.count)
            XCTAssertTrue(CrcUtil.isFrameValid(frame))
        }
    }

    func testAProfileSwitchRequestHasTheExpectedShape() throws {
        // 35 15 00 A1 04 AA <identity> 01 <CRC>, total 21 bytes.
        let frame = try ApexFrame.buildRequest(
            group: ApexProtocol.groupControl,
            mode: ApexProtocol.modeControl,
            opcode: ApexProtocol.ControlOpcode.switchProfile,
            identity: identity,
            payload: [0x01]
        )
        XCTAssertEqual(frame.count, 21)
        XCTAssertEqual(frame[1], 0x15)
        XCTAssertEqual(frame[3], 0xA1)
        XCTAssertEqual(frame[4], 0x04)
        XCTAssertEqual(frame[18], 0x01)
        XCTAssertTrue(CrcUtil.isFrameValid(frame))
    }

    func testTheParameterByteIsCarriedWhenAnOpcodeTakesOne() throws {
        // The latest bolus read carries 0x01 at offset 5: 35/A3/21/01.
        let frame = try ApexFrame.buildRequest(
            group: ApexProtocol.groupControl,
            mode: ApexProtocol.modeHistory,
            opcode: ApexProtocol.HistoryOpcode.latestBolus,
            identity: identity,
            parameter: ApexProtocol.parameterLatest
        )
        XCTAssertEqual(frame.count, 20)
        XCTAssertEqual(frame[4], 0x21)
        XCTAssertEqual(frame[5], 0x01)
        XCTAssertTrue(CrcUtil.isFrameValid(frame))
    }

    func testABolusRequestCarriesTheRawAmountLittleEndian() throws {
        // Payload 2E 00 00, raw 46, exactly 1.15 U.
        // Doses must be rounded, never truncated: 1.15 / 0.025 evaluates to 45.999... in binary
        // floating point, so cutting it would send 1.125 U instead of the requested 1.15 U.
        XCTAssertEqual(Int(1.15 / ApexProtocol.doseScale), 45, "truncation is wrong here, kept as a warning")
        let frame = try ApexFrame.buildRequest(
            group: ApexProtocol.groupControl,
            mode: ApexProtocol.modeControl,
            opcode: ApexProtocol.ControlOpcode.bolus,
            identity: identity,
            payload: try XCTUnwrap(ApexPayload.bolus(1.15))
        )
        XCTAssertEqual(Array(frame[18..<21]), [0x2E, 0x00, 0x00])
        XCTAssertTrue(CrcUtil.isFrameValid(frame))
    }

    func testAnIdentityOfTheWrongSizeIsRejected() {
        XCTAssertThrowsError(
            try ApexFrame.buildRequest(
                group: ApexProtocol.groupControl,
                mode: ApexProtocol.modeHistory,
                opcode: ApexProtocol.ReadOpcode.statusV1,
                identity: [UInt8](repeating: 0, count: 11)
            )
        )
    }

    func testTheLogShowsAFrameAsLowerCaseHex() {
        XCTAssertEqual(ApexFrame.hex([0xAA, 0x06, 0x00, 0xA5]), "aa 06 00 a5")
    }
}
