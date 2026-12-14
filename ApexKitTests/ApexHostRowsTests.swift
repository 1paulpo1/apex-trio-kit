import ApexCore
import LoopKit
import XCTest
@testable import ApexKit

final class ApexHostRowsTests: XCTestCase {

    private func rows() -> ApexHostRows {
        ApexHostRows(ApexManagerSettings(ApexManagerState()), TestLog())
    }

    private func earlyRow(slow: Bool) throws -> DoseEntry {
        let rows = rows()
        var events: [NewPumpEvent] = []
        rows.emit = { events.append(contentsOf: $0) }
        rows.bolusIsSlow = { slow }
        rows.carry(
            .earlyBolus(HostWrite.EarlyBolus(tempId: 1, timestampMs: 0, amountUnits: 1.0, type: "NORMAL")),
            serial: "12345678"
        )
        return try XCTUnwrap(events.first?.dose)
    }

    func testTheEarlyRowUsesTheSlowDurationWhenTheSourceSaysSlow() throws {
        let dose = try earlyRow(slow: true)
        XCTAssertEqual(dose.endDate.timeIntervalSince(dose.startDate), 100.2, accuracy: 0.001)
    }

    func testAnUncertainEarlyRowIsNotAnAcceptance() {
        let rows = rows()
        var accepted = 0
        rows.onBolusAccepted = { accepted += 1 }

        rows.carry(
            .earlyBolus(HostWrite.EarlyBolus(
                tempId: 1, timestampMs: 0, amountUnits: 1.0, type: "NORMAL", uncertain: true
            )),
            serial: "12345678"
        )

        XCTAssertEqual(accepted, 0)
    }

    func testACertainEarlyRowIsAnAcceptance() {
        let rows = rows()
        var accepted = 0
        rows.onBolusAccepted = { accepted += 1 }

        rows.carry(
            .earlyBolus(HostWrite.EarlyBolus(
                tempId: 1, timestampMs: 0, amountUnits: 1.0, type: "NORMAL", uncertain: false
            )),
            serial: "12345678"
        )

        XCTAssertEqual(accepted, 1)
    }

    func testTheEarlyRowUsesTheFastDurationWhenTheSourceSaysFast() throws {
        let dose = try earlyRow(slow: false)
        XCTAssertEqual(dose.endDate.timeIntervalSince(dose.startDate), 19.8, accuracy: 0.001)
    }

    func testTheEarlyRowUsesTheSlowDurationWhenTheSlowFlagWasNeverSet() throws {
        let rows = rows()
        var events: [NewPumpEvent] = []
        rows.emit = { events.append(contentsOf: $0) }
        rows.carry(
            .earlyBolus(HostWrite.EarlyBolus(tempId: 1, timestampMs: 0, amountUnits: 1.0, type: "NORMAL")),
            serial: "12345678"
        )
        let dose = try XCTUnwrap(events.first?.dose)
        XCTAssertEqual(dose.endDate.timeIntervalSince(dose.startDate), 100.2, accuracy: 0.001)
    }

    private func finalRow(slow: Bool) throws -> DoseEntry {
        let rows = rows()
        var events: [NewPumpEvent] = []
        rows.emit = { events.append(contentsOf: $0) }
        rows.bolusIsSlow = { slow }
        rows.carry(
            .bolus(HostWrite.Bolus(pumpId: 9, timestampMs: 0, amountUnits: 1.0, type: "NORMAL")),
            serial: "12345678"
        )
        return try XCTUnwrap(events.first?.dose)
    }

    func testTheFinalRowUsesTheSlowDurationWhenTheSourceSaysSlow() throws {
        let dose = try finalRow(slow: true)
        XCTAssertEqual(dose.endDate.timeIntervalSince(dose.startDate), 100.2, accuracy: 0.001)
    }

    func testTheFinalRowUsesTheFastDurationWhenTheSourceSaysFast() throws {
        let dose = try finalRow(slow: false)
        XCTAssertEqual(dose.endDate.timeIntervalSince(dose.startDate), 19.8, accuracy: 0.001)
    }

    func testTheEarlyRowUsesTheLatchedFastDurationWhenTheSourceSaysSlow() throws {
        let rows = rows()
        var events: [NewPumpEvent] = []
        rows.emit = { events.append(contentsOf: $0) }
        rows.bolusIsSlow = { true }
        rows.carry(
            .earlyBolus(HostWrite.EarlyBolus(tempId: 1, timestampMs: 0, amountUnits: 1.0, type: "NORMAL", slowSpeed: false)),
            serial: "12345678"
        )
        let dose = try XCTUnwrap(events.first?.dose)
        XCTAssertEqual(dose.endDate.timeIntervalSince(dose.startDate), 19.8, accuracy: 0.001)
    }

    func testTheFinalRowUsesTheLatchedFastDurationWhenTheSourceSaysSlow() throws {
        let rows = rows()
        var events: [NewPumpEvent] = []
        rows.emit = { events.append(contentsOf: $0) }
        rows.bolusIsSlow = { true }
        rows.carry(
            .bolus(HostWrite.Bolus(pumpId: 9, timestampMs: 0, amountUnits: 1.0, type: "NORMAL", slowSpeed: false)),
            serial: "12345678"
        )
        let dose = try XCTUnwrap(events.first?.dose)
        XCTAssertEqual(dose.endDate.timeIntervalSince(dose.startDate), 19.8, accuracy: 0.001)
    }

    func testAFreshManagerRowDefaultsToTheSlowSpeed() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        XCTAssertTrue(manager.rows.bolusIsSlow())
    }
}
