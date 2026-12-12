import XCTest
import ApexCore
@testable import ApexKit

final class ApexManagerStateTests: XCTestCase {

    func testLegacyJSONWithoutSchemaVersionDecodesWithDefaults() throws {
        let json = """
        {"serialNumber":"12345678","pumpAddress":"PUMP-1","btPassword":"000000",
         "heartbeatPeriod":5,"alarmDuration":60,"traceEnabled":true,"pumpRegisteredAtMs":10,
         "maxBolusUnits":6.0,"maxBasalRate":2.5,"onboarded":true}
        """
        let state = try XCTUnwrap(managerState(rawJSON: json))
        XCTAssertEqual(state.schemaVersion, ApexManagerState.currentSchemaVersion)
        XCTAssertEqual(state.serialNumber, "12345678")
        XCTAssertEqual(state.pumpAddress, "PUMP-1")
        XCTAssertTrue(state.onboarded)
        XCTAssertEqual(state.rows, [])
        XCTAssertNil(state.runningTbr)
        XCTAssertFalse(state.accountOpen)
        XCTAssertNil(state.insulinType)
    }

    func testLegacyRowsWithoutKeyOrWaitsDecode() throws {
        let json = """
        {"serialNumber":"12345678","rows":[{"syncId":"a","atMs":10,"units":1.25}]}
        """
        let state = try XCTUnwrap(managerState(rawJSON: json))
        XCTAssertEqual(state.rows.count, 1)
        XCTAssertEqual(state.rows[0].syncId, "a")
        XCTAssertEqual(state.rows[0].units, 1.25)
        XCTAssertNil(state.rows[0].key)
        XCTAssertFalse(state.rows[0].waits)
    }

    func testLegacyStateHasUnknownLimits() throws {
        let state = try XCTUnwrap(managerState(rawJSON: #"{"serialNumber":"12345678"}"#))
        XCTAssertFalse(state.limitsKnown)
    }

    func testApplyLimitsNeedsTwoPositiveFiniteValues() {
        let settings = ApexManagerSettings(ApexManagerState())

        XCTAssertFalse(settings.applyLimits(maxBolusUnits: 6.0, maxBasalRate: nil))
        XCTAssertFalse(settings.limitsKnown)

        XCTAssertFalse(settings.applyLimits(maxBolusUnits: .nan, maxBasalRate: 2.5))
        XCTAssertFalse(settings.limitsKnown)

        XCTAssertTrue(settings.applyLimits(maxBolusUnits: 6.0, maxBasalRate: 2.5))
        XCTAssertTrue(settings.limitsKnown)

        XCTAssertTrue(settings.applyLimits(maxBolusUnits: .infinity, maxBasalRate: nil))
        XCTAssertTrue(settings.limitsKnown)
        XCTAssertEqual(settings.maxBolusUnits, 6.0)
        XCTAssertEqual(settings.maxBasalRate, 2.5)

        XCTAssertTrue(settings.applyLimits(maxBolusUnits: .greatestFiniteMagnitude, maxBasalRate: 2.5))
        XCTAssertTrue(settings.limitsKnown)
        XCTAssertEqual(settings.maxBolusUnits, 6.0)
        XCTAssertEqual(settings.maxBasalRate, 2.5)
    }

    func testApplyLimitsNeedsAWholeStep() {
        let settings = ApexManagerSettings(ApexManagerState())

        XCTAssertFalse(settings.applyLimits(maxBolusUnits: ApexProtocol.doseScale / 4, maxBasalRate: 2.5))
        XCTAssertFalse(settings.limitsKnown)

        XCTAssertFalse(settings.applyLimits(maxBolusUnits: 6.0, maxBasalRate: ApexProtocol.doseScale / 4))
        XCTAssertFalse(settings.limitsKnown)
    }

    func testARoundTripPreservesEveryField() throws {
        var state = ApexManagerState()
        state.schemaVersion = ApexManagerState.currentSchemaVersion
        state.serialNumber = "12345678"
        state.pumpAddress = "PUMP-1"
        state.btPassword = "123456"
        state.btPasswordAlternate = "654321"
        state.heartbeatPeriod = 7
        state.alarmDuration = 90
        state.traceEnabled = false
        state.pumpRegisteredAtMs = 42
        state.maxBolusUnits = 6.5
        state.maxBasalRate = 2.75
        state.limitsKnown = true
        state.insulinType = 3
        state.onboarded = true
        state.rows = [.init(syncId: "a", atMs: 10, units: 1.25, key: 9, waits: true)]
        state.runningTbr = .init(syncId: "t", startMs: 20, rate: 0.5, endMs: 30)
        state.accountOpen = true
        state.activePumpAlarmCodes = [1, 2]

        let raw = state.rawState
        let decoded = try XCTUnwrap(ApexManagerState(rawState: raw))
        XCTAssertTrue(decoded.limitsKnown)
        XCTAssertEqual(decoded, state)
    }

    func testAFutureSchemaIsRejectedRatherThanOverwritten() {
        let json = #"{"schemaVersion":99,"serialNumber":"12345678"}"#
        XCTAssertNil(managerState(rawJSON: json))
    }
}
