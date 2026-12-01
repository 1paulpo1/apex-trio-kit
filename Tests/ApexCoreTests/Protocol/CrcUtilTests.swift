import XCTest
@testable import ApexCore

/// CRC-16/Modbus is a well known standard algorithm, so it can be checked against published test
/// vectors independently of anything Apex specific, and then against protocol frames.
final class CrcUtilTests: XCTestCase {

    func testStandardTestVector() {
        // The canonical CRC-16/Modbus check value for the ASCII string "123456789" is 0x4B37.
        XCTAssertEqual(CrcUtil.crc16Modbus(Array("123456789".utf8)), 0x4B37)
    }

    func testEmptyInputReturnsTheInitialValue() {
        XCTAssertEqual(CrcUtil.crc16Modbus([]), 0xFFFF)
    }

    func testLittleEndianBytesAreLowByteFirst() {
        let bytes = CrcUtil.crc16ModbusLeBytes(Array("123456789".utf8))
        XCTAssertEqual(bytes, [0x37, 0x4B])
    }

    func testAProfileSwitchAcknowledgementVerifies() {
        XCTAssertTrue(CrcUtil.isFrameValid(hexToBytes(Frames.ack)))
    }

    func testAStatusV2ResponseVerifies() {
        let statusV2 = hexToBytes("""
            AA 1C 01 A3 0C AA 11 00 01 95 00 00 00 00 00 00
            00 00 00 00 00 00 00 00 00 00 85 87
            """)
        XCTAssertTrue(CrcUtil.isFrameValid(statusV2))
    }

    func testAStatusV1ResponseVerifies() {
        XCTAssertTrue(CrcUtil.isFrameValid(hexToBytes(Frames.statusV1)))
    }

    func testACorruptedFrameIsRejected() {
        var ack = hexToBytes(Frames.ack)
        ack[6] = 0x01
        XCTAssertFalse(CrcUtil.isFrameValid(ack))
    }

    func testAFrameShorterThanACrcIsRejected() {
        XCTAssertFalse(CrcUtil.isFrameValid([0xAA, 0x01]))
    }
}
