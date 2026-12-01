import XCTest
@testable import ApexCore

/// Decodes a basal profile frame and checks the rates and the daily total it carries.
final class ApexBasalProfileTests: XCTestCase {

    /// Profile B read back: basal rates only, no device identifiers. 15.0 U per day, and
    /// 0.500 U/h at 19:00.
    private let profileBFrame = """
        AA 68 08 A3 08 01 0C 00 0C 00 14 00 14 00 18 00
        18 00 1C 00 1C 00 2C 00 2C 00 30 00 30 00 28 00
        28 00 20 00 20 00 18 00 18 00 18 00 18 00 18 00
        18 00 14 00 14 00 14 00 14 00 14 00 14 00 14 00
        14 00 1C 00 1C 00 20 00 20 00 20 00 20 00 18 00
        18 00 14 00 14 00 14 00 14 00 14 00 14 00 10 00
        10 00 08 00 08 00 4C 25
        """

    private func profileB() throws -> ApexBasalProfile {
        try XCTUnwrap(ApexBasalProfile.decode(singleFrame(hexToBytes(profileBFrame))))
    }

    func testAProfileFrameHasTheExpectedSize() {
        XCTAssertEqual(hexToBytes(profileBFrame).count, ApexBasalProfile.frameSize)
        XCTAssertEqual(ApexBasalProfile.frameSize, 104)
    }

    func testFrameCarriesItsRecordCountAndIndex() {
        let frame = singleFrame(hexToBytes(profileBFrame))
        XCTAssertEqual(frame.recordCount, 8) // the pump sends all eight stored profiles
        XCTAssertEqual(frame.recordIndex, 1) // this is profile B
    }

    func testProfileIndexIsDecoded() throws {
        XCTAssertEqual(try profileB().index, 1)
    }

    func testAll48HalfHourSlotsAreDecoded() throws {
        XCTAssertEqual(try profileB().rates.count, ApexProtocol.basalSlots)
    }

    func testDailyTotalIsTheSumOfTheHalfHourRates() throws {
        // Raw 1200 over half hour slots is 15.0 U per day.
        XCTAssertEqual(try profileB().dailyUnits, 15.0, accuracy: 1e-9)
    }

    func testSlot38MatchesTheRateThePumpShowedAt1900() throws {
        // Raw 20 at 0.025 U/h per raw unit.
        XCTAssertEqual(try profileB().rates[38], 0.500, accuracy: 1e-9)
    }

    func testSlot0StartsAtMidnight() throws {
        // First two raw values are 0x000C, that is 12, so 0.300 U/h.
        XCTAssertEqual(try profileB().rates[0], 0.300, accuracy: 1e-9)
    }

    func testEveryRateIsAWholeNumberOfPumpSteps() throws {
        for rate in try profileB().rates {
            let steps = rate / ApexProtocol.doseScale
            XCTAssertLessThan(abs(steps - steps.rounded()), 1e-9, "rate \(rate) is not a whole step")
        }
    }

    func testAFrameOfAnotherObjectTypeIsNotDecodedAsAProfile() {
        XCTAssertNil(ApexBasalProfile.decode(singleFrame(hexToBytes(Frames.ack))))
    }
}
