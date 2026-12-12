import XCTest
@testable import ApexKit

final class ApexManagerStateEncodingTests: XCTestCase {

    func testNonFiniteLimitsAreSanitizedInsteadOfDroppingTheState() throws {
        var state = ApexManagerState()
        state.serialNumber = "12345678"
        state.maxBolusUnits = .nan
        state.maxBasalRate = .infinity

        let raw = state.rawState
        XCTAssertFalse(raw.isEmpty)
        let decoded = try XCTUnwrap(ApexManagerState(rawState: raw))
        XCTAssertEqual(decoded.serialNumber, "12345678")
        XCTAssertEqual(decoded.maxBolusUnits, 0)
        XCTAssertEqual(decoded.maxBasalRate, 0)
    }

    func testNonFiniteRowAndTbrValuesAreSanitized() throws {
        var state = ApexManagerState()
        state.rows = [.init(syncId: "a", atMs: 1, units: .nan, key: nil, waits: false)]
        state.runningTbr = .init(syncId: "t", startMs: 2, rate: .infinity, endMs: 3)

        let decoded = try XCTUnwrap(ApexManagerState(rawState: state.rawState))
        XCTAssertEqual(decoded.rows[0].units, 0)
        XCTAssertEqual(decoded.runningTbr?.rate, 0)
    }

    func testAFiniteStateIsUnchangedBySanitization() {
        var state = ApexManagerState()
        state.maxBolusUnits = 6.5
        state.maxBasalRate = 2.75
        XCTAssertEqual(state.sanitizedForStorage(), state)
    }
}
