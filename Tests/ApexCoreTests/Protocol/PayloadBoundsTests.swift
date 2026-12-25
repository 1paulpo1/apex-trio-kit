import XCTest
@testable import ApexCore

final class RoundingBoundsTests: XCTestCase {
    func testInvalidNumbersHaveNoWholeNumber() {
        XCTAssertNil(Rounding.nearestChecked(.nan))
        XCTAssertNil(Rounding.nearestChecked(.infinity))
        XCTAssertNil(Rounding.nearestChecked(-.infinity))
        XCTAssertNil(Rounding.nearestChecked(1e300))
        XCTAssertNil(Rounding.nearestChecked(-1e300))
    }

    func testNearestCheckedKeepsValidWholeNumbers() {
        XCTAssertEqual(Rounding.nearestChecked(45.99999999999999), 46)
        XCTAssertEqual(Rounding.nearestChecked(-1.0), -1)
    }
}

final class ProtocolBoundsTests: XCTestCase {
    func testCheckedStepRefusesInvalidNumbers() {
        XCTAssertNil(ApexProtocol.checkedOnStep(.nan))
        XCTAssertNil(ApexProtocol.checkedOnStep(.infinity))
        XCTAssertNil(ApexProtocol.checkedOnStep(-1.0))
        XCTAssertNil(ApexProtocol.checkedOnStep(ApexProtocol.maximumBolusUnits + ApexProtocol.doseScale))
        XCTAssertEqual(ApexProtocol.checkedOnStep(1.15) ?? -1, 1.15, accuracy: 1e-12)
    }

    func testCheckedDialRefusesInvalidNumbersAndKeepsValidGrid() {
        XCTAssertNil(ApexProtocol.checkedOnDial(.nan))
        XCTAssertNil(ApexProtocol.checkedOnDial(.infinity))
        XCTAssertNil(ApexProtocol.checkedOnDial(-1.0))
        XCTAssertNil(ApexProtocol.checkedOnDial(ApexProtocol.maximumBolusUnits + ApexProtocol.doseScale))
        for value in [0.0, 0.025, 0.5, 1.0, 1.025, 2.0, 2.05, 6.4] {
            XCTAssertEqual(ApexProtocol.checkedOnDial(value), ApexProtocol.onDial(value))
        }
    }

    func testStepAndDialHelpersClampInvalidInputToZero() {
        XCTAssertEqual(ApexProtocol.onStep(.nan), 0)
        XCTAssertEqual(ApexProtocol.onStep(-1.0), 0)
        XCTAssertEqual(ApexProtocol.onStep(ApexProtocol.maximumBolusUnits + ApexProtocol.doseScale), 0)
        XCTAssertEqual(ApexProtocol.onDial(.nan), 0)
        XCTAssertEqual(ApexProtocol.onDial(-1.0), 0)
        XCTAssertEqual(ApexProtocol.onDial(ApexProtocol.maximumBolusUnits + ApexProtocol.doseScale), 0)
    }

    func testPayloadRefusesWhatTheProtocolCannotCarry() {
        XCTAssertNil(ApexPayload.bolus(.nan))
        XCTAssertNil(ApexPayload.bolus(.infinity))
        XCTAssertNil(ApexPayload.bolus(0))
        XCTAssertNil(ApexPayload.bolus(ApexProtocol.maximumBolusUnits + ApexProtocol.doseScale))
        XCTAssertNil(ApexPayload.absoluteTbr(rate: .nan, quarterHours: 1))
        XCTAssertNil(ApexPayload.absoluteTbr(rate: ApexProtocol.maximumTbrRate + ApexProtocol.doseScale, quarterHours: 1))
        XCTAssertNil(ApexPayload.absoluteTbr(rate: 1.0, quarterHours: ApexProtocol.maximumTbrQuarterHours + 1))
        XCTAssertNil(ApexPayload.basalProfile([0.5, .infinity]))
        XCTAssertNil(ApexPayload.basalProfile([ApexProtocol.maximumBolusUnits + ApexProtocol.doseScale]))
    }

    func testLargestPayloadsStillFit() throws {
        XCTAssertEqual(try XCTUnwrap(ApexPayload.bolus(ApexProtocol.maximumBolusUnits)), [0xFF, 0xFF, 0])
        XCTAssertEqual(
            try XCTUnwrap(ApexPayload.absoluteTbr(rate: ApexProtocol.maximumTbrRate, quarterHours: ApexProtocol.maximumTbrQuarterHours)),
            [ApexProtocol.TbrPayload.modeAbsolute, 0xFF, 0xFF, 0xFF]
        )
    }
}

final class BolusTimingBoundsTests: XCTestCase {
    func testNonFiniteOrEmptyDoseHasNoDuration() {
        XCTAssertEqual(BolusTiming.portions(.nan), 0)
        XCTAssertEqual(BolusTiming.portions(.infinity), 0)
        XCTAssertEqual(BolusTiming.durationMs(units: .nan, slowSpeed: true), 0)
        XCTAssertEqual(BolusTiming.durationMs(units: .infinity, slowSpeed: false), 0)
        XCTAssertEqual(BolusTiming.durationMs(units: 0, slowSpeed: true), 0)
    }
}
