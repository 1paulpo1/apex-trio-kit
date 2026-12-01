import XCTest
@testable import ApexCore

/// The battery is the one figure a user asks about first, so both the voltage and the percentage
/// derived from it are pinned here. Active insulin is pinned across a bolus and its decay.
final class ApexStatusV2Tests: XCTestCase {

    private func decode(_ hex: String) -> ApexStatusV2? {
        ApexStatusV2.decode(singleFrame(hexToBytes(hex)))
    }

    func testTheVoltageIsReadInHundredthsOfAVolt() throws {
        // Raw 0x8A, 138, is 1.38 V.
        let status = try XCTUnwrap(decode("AA 1C 01 A3 0C AA 01 00 00 8A 01 03 00 00 00 00 00 00 00 00 00 00 00 00 00 00 AC 4F"))
        XCTAssertEqual(status.batteryVolts, 1.38, accuracy: 1e-9)
    }

    func testActiveInsulinIsReadAcrossABolusAndItsDecay() throws {
        // Three frames: idle at 1.450 U carried over from an earlier bolus, jumping to 2.425 U three
        // minutes after a fresh 1.000 U bolus, then decaying to 2.325 U twelve minutes later.
        let before = try XCTUnwrap(decode("AA 1C 01 A3 0C AA 3A 00 00 8A 00 03 00 00 00 00 00 00 00 00 00 00 00 00 00 00 8D 51"))
        let afterBolus = try XCTUnwrap(decode("AA 1C 01 A3 0C AA 61 00 00 8A 00 03 00 00 00 00 00 00 00 00 00 00 00 00 00 00 E4 77"))
        let decayed = try XCTUnwrap(decode("AA 1C 01 A3 0C AA 5D 00 00 8A 00 03 00 00 00 00 00 00 00 00 00 00 00 00 00 00 B1 4E"))
        XCTAssertEqual(before.activeInsulinUnits, 1.450, accuracy: 1e-9)
        XCTAssertEqual(afterBolus.activeInsulinUnits, 2.425, accuracy: 1e-9)
        XCTAssertEqual(decayed.activeInsulinUnits, 2.325, accuracy: 1e-9)
    }

    func testTheChargeFollowsTheVoltageScale() {
        // 3.5 % per hundredth of a volt, 52 % at 1.38 V.
        XCTAssertEqual(ApexStatusV2(activeInsulinUnits: 0.0, batteryVolts: 1.39).batteryPercent, 56)
        XCTAssertEqual(ApexStatusV2(activeInsulinUnits: 0.0, batteryVolts: 1.38).batteryPercent, 52)
        XCTAssertEqual(ApexStatusV2(activeInsulinUnits: 0.0, batteryVolts: 1.37).batteryPercent, 49)
    }

    func testTheChargeStaysAPercentageFarOutsideTheReadingsWeHave() {
        XCTAssertEqual(ApexStatusV2(activeInsulinUnits: 0.0, batteryVolts: 1.60).batteryPercent, 100)
        XCTAssertEqual(ApexStatusV2(activeInsulinUnits: 0.0, batteryVolts: 1.00).batteryPercent, 0)
        XCTAssertEqual(ApexStatusV2(activeInsulinUnits: 0.0, batteryVolts: 0.0).batteryPercent, 0)
    }

    func testAnotherObjectIsNotAStatusV2() {
        XCTAssertNil(decode(Frames.ack))
    }
}
