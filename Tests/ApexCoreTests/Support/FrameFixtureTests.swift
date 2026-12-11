import XCTest
@testable import ApexCore

final class FrameFixtureTests: XCTestCase {

    func testBolusRecordFixtureCarriesAValidCrc() {
        let frame = BolusRecordFrames.frame(
            minuteKey: 1_793_714_400, requestedRaw: 40, deliveredRaw: 40
        )
        XCTAssertTrue(CrcUtil.isFrameValid(frame.raw))
    }

    func testBolusRecordFixtureSurvivesTheRealParser() {
        let frame = BolusRecordFrames.frame(
            minuteKey: 1_793_714_400, requestedRaw: 40, deliveredRaw: 40
        )
        let parsed = ApexResponseParser().feed(frame.raw)
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed[0].raw, frame.raw)
        XCTAssertEqual(parsed[0].frameId, 0xA3)
    }
}
