import XCTest
@testable import ApexCore

final class ApexPayloadTests: XCTestCase {

    func testTheDeliveryCommandIsStopOrStartInOneByte() {
        XCTAssertEqual(ApexProtocol.ControlOpcode.setDelivery, 0x21)
        XCTAssertEqual(ApexPayload.delivery(stopped: true), [0x01])
        XCTAssertEqual(ApexPayload.delivery(stopped: false), [0x00])
    }

    func testABolusIsItsAmountInPumpStepsLittleEndianAndAZero() throws {
        // 2.5 U is 100 steps of 0.025 U.
        XCTAssertEqual(try XCTUnwrap(ApexPayload.bolus(2.5)), [100, 0, 0])
        // 10 U is 400 steps: 0x0190.
        XCTAssertEqual(try XCTUnwrap(ApexPayload.bolus(10.0)), [0x90, 0x01, 0])
    }

    func testAnAbsoluteTemporaryBasalIsTheModeTheQuarterHoursAndTheRate() throws {
        // 1.2 U/h is 48 steps, for two quarter hours.
        XCTAssertEqual(try XCTUnwrap(ApexPayload.absoluteTbr(rate: 1.2, quarterHours: 2)), [ApexProtocol.TbrPayload.modeAbsolute, 2, 48, 0])
    }

    func testABasalProfileIsEveryRateInTurn() throws {
        let rates = (0..<ApexProtocol.basalSlots).map { $0 == 1 ? 6.4 : 0.5 }
        let payload = try XCTUnwrap(ApexPayload.basalProfile(rates))
        XCTAssertEqual(payload.count, 2 * ApexProtocol.basalSlots)
        XCTAssertEqual(Array(payload[0..<4]), [20, 0, 0x00, 0x01])
    }

    func testAPayloadRefusesWhatTheProtocolCannotCarry() {
        XCTAssertNil(ApexPayload.bolus(.nan))
        XCTAssertNil(ApexPayload.bolus(.infinity))
        XCTAssertNil(ApexPayload.bolus(ApexProtocol.maximumBolusUnits + ApexProtocol.doseScale))
        XCTAssertNil(ApexPayload.absoluteTbr(rate: .nan, quarterHours: 1))
        XCTAssertNil(ApexPayload.absoluteTbr(rate: ApexProtocol.maximumTbrRate + ApexProtocol.doseScale, quarterHours: 1))
        XCTAssertNil(ApexPayload.absoluteTbr(rate: 1.0, quarterHours: ApexProtocol.maximumTbrQuarterHours + 1))
        XCTAssertNil(ApexPayload.basalProfile([0.5, .infinity]))
        XCTAssertNil(ApexPayload.basalProfile([ApexProtocol.maximumBolusUnits + ApexProtocol.doseScale]))
    }

    func testTheLargestPayloadsStillFit() throws {
        XCTAssertEqual(try XCTUnwrap(ApexPayload.bolus(ApexProtocol.maximumBolusUnits)), [0xFF, 0xFF, 0])
        XCTAssertEqual(
            try XCTUnwrap(ApexPayload.absoluteTbr(
                rate: ApexProtocol.maximumTbrRate, quarterHours: ApexProtocol.maximumTbrQuarterHours
            )),
            [ApexProtocol.TbrPayload.modeAbsolute, 0xFF, 0xFF, 0xFF]
        )
    }
}

final class ApexProtocolTests: XCTestCase {

    func testADoseReadFromStepsIsTheSameAsTheOneAskedANeighbourStepIsNot() {
        // 40 steps of 0.025 U do not make exactly 1.0 in a Double.
        XCTAssertTrue(ApexProtocol.sameDose(40 * ApexProtocol.doseScale, 1.0))
        XCTAssertTrue(ApexProtocol.sameDose(0.1 + 0.2, 0.3))
        XCTAssertFalse(ApexProtocol.sameDose(1.025, 1.0))
        XCTAssertFalse(ApexProtocol.sameDose(0.975, 1.0))
    }

    func testADoseIsRoundedToThePumpsStep() {
        XCTAssertEqual(ApexProtocol.onStep(1.15), 46 * ApexProtocol.doseScale, accuracy: 1e-9)
        XCTAssertEqual(ApexProtocol.onStep(1.16), 46 * ApexProtocol.doseScale, accuracy: 1e-9)
        XCTAssertEqual(ApexProtocol.onStep(1.17), 47 * ApexProtocol.doseScale, accuracy: 1e-9)
    }

    func testEveryRateOnThePumpsStepComesBackExactly() {
        for steps in 0...1000 {
            let rate = ApexProtocol.rate(steps: steps)
            XCTAssertEqual(ApexProtocol.onStep(rate), rate, "step \(steps)")
        }
    }

    func testTheTemporaryBasalPayloadKeepsEveryStepOnThePumpsScale() throws {
        for steps in 0...1000 {
            let rate = ApexProtocol.onStep(ApexProtocol.rate(steps: steps))
            let payload = try XCTUnwrap(ApexPayload.absoluteTbr(rate: rate, quarterHours: 1))
            XCTAssertEqual(Int(payload[2]) | Int(payload[3]) << 8, steps, "step \(steps)")
        }
    }
}
