import XCTest
@testable import ApexCore

/// The handshake answer, object `0x31`: the firmware in the order the pump shows it, and the protocol.
final class ApexVersionTests: XCTestCase {

    private func decode(_ hex: String) -> ApexVersion? {
        ApexVersion.decode(singleFrame(hexToBytes(hex)))
    }

    func testTheFirmwareReadsInTheOrderThePumpShowsItEmptyLeadingPartsLeftOut() throws {
        let version = try XCTUnwrap(decode("AA 10 00 A3 31 00 00 00 00 01 01 01 04 0C 0C 7E"))
        XCTAssertEqual(version.firmwareText, "1.1.1")
        XCTAssertEqual(version.protocolText, "4.12")
        XCTAssertEqual(version.unknown, [0, 0])
    }

    func testAFirmwareOfTwoPartsReadsAsThePumpNamesIt() throws {
        // A firmware of two parts: the two bytes before them are empty.
        let version = try XCTUnwrap(decode("AA 10 00 A3 31 00 00 00 00 00 06 19 04 0A 30 CF"))
        XCTAssertEqual(version.firmwareText, "6.25")
        XCTAssertEqual(version.protocolText, "4.10")
    }

    func testAFrameThatIsNotTheHandshakeIsNotDecodedAsOne() {
        // Status V2, which has its own decoder and no version in it.
        XCTAssertNil(decode("AA 1C 01 A3 0C AA 01 00 00 8A 01 03 00 00 00 00 00 00 00 00 00 00 00 00 00 00 AC 4F"))
    }

    private func versionOf(_ major: Int, _ minor: Int) -> ApexVersion {
        ApexVersion(firmware: [1, 1, 1], protocolMajor: major, protocolMinor: minor, unknown: [0, 0])
    }

    func testTheProtocolIsAtLeastItself() {
        XCTAssertTrue(versionOf(4, 12).protocolAtLeast(4, 12))
    }

    func testAHigherMinorOfTheSameMajorIsAtLeast() {
        XCTAssertTrue(versionOf(4, 13).protocolAtLeast(4, 12))
    }

    func testAHigherMajorIsAtLeastWhateverTheMinor() {
        XCTAssertTrue(versionOf(5, 0).protocolAtLeast(4, 12))
    }

    func testALowerMinorOfTheSameMajorIsNotAtLeast() {
        XCTAssertFalse(versionOf(4, 11).protocolAtLeast(4, 12))
    }

    func testALowerMajorIsNotAtLeastWhateverTheMinor() {
        XCTAssertFalse(versionOf(3, 99).protocolAtLeast(4, 12))
    }

    // All the driver takes from the version is the protocol: whether it works with the pump, and where the battery comes from.

    func testTheDriverWorksFrom410Through412() {
        XCTAssertEqual(ApexVersion.minimumProtocolMinor, 10)
        XCTAssertEqual(ApexVersion.maximumProtocolMinor, 12)
        XCTAssertTrue(versionOf(4, 10).supported)
        XCTAssertTrue(versionOf(4, 11).supported)
        XCTAssertTrue(versionOf(4, 12).supported)
        XCTAssertFalse(versionOf(4, 9).supported)
        XCTAssertFalse(versionOf(4, 13).supported)
        XCTAssertFalse(versionOf(5, 0).supported)
        XCTAssertFalse(versionOf(3, 20).supported)
    }

    func testStatusV2From411() {
        XCTAssertFalse(versionOf(4, 10).hasStatusV2)
        XCTAssertTrue(versionOf(4, 11).hasStatusV2)
        XCTAssertTrue(versionOf(5, 0).hasStatusV2)
    }
}
