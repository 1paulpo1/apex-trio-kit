import XCTest
@testable import ApexCore

private final class FakeHeartbeat: ApexHeartbeatAnswering {
    private(set) var beats: [Int] = []
    func run(heartbeatAtMs: Int) -> Bool {
        beats.append(heartbeatAtMs)
        return true
    }
}

private final class BolusCommandBench {
    let store = MemoryStore()
    let carrier = CollectingCarrier()
    let state = ApexPumpState()
    let port = ScriptedCommandPort()
    let time = TestTime()
    let log = CollectingLog()
    let preferences = TestPreferences()
    let heartbeat = FakeHeartbeat()
    let delivery: ApexBolusDelivery
    let command: BolusCommand

    init() {
        state.serialNumber = "12345678"
        delivery = ApexBolusDelivery(log, time, port)
        command = BolusCommand(log, delivery, store, carrier, state, heartbeat, ApexTrace(log, preferences, time))
    }
}

final class BolusCommandTests: XCTestCase {

    /// The 7 Dec 20:03 SMB: the completion frame was lost, the last progress was 0.075 U of 0.2 U,
    /// and the row was later settled at 0.2 U from the pump's record. A missing last word is not a shortfall.
    func testABolusWithoutItsLastWordIsNotReportedShort() {
        XCTAssertFalse(BolusCommand.reportsShort(ordered: 0.2, reported: 0.075, completed: false, cancelled: false))
    }

    func testACompletedBolusThatGaveLessIsReportedShort() {
        XCTAssertTrue(BolusCommand.reportsShort(ordered: 0.2, reported: 0.075, completed: true, cancelled: false))
    }

    func testAnAcceptedCancelIsNotReportedShort() {
        XCTAssertFalse(BolusCommand.reportsShort(ordered: 0.2, reported: 0.075, completed: false, cancelled: true))
    }

    func testACompletedBolusAtTheOrderIsNotShort() {
        XCTAssertFalse(BolusCommand.reportsShort(ordered: 0.2, reported: 0.2, completed: true, cancelled: false))
    }

    func testTheShortfallIsOneWholePumpStep() {
        XCTAssertFalse(BolusCommand.reportsShort(ordered: 0.2, reported: 0.18, completed: true, cancelled: false))
        XCTAssertTrue(BolusCommand.reportsShort(ordered: 0.2, reported: 0.175, completed: true, cancelled: false))
    }

    func testANonFiniteDoseIsRefusedBeforeAnythingIsSent() {
        let bench = BolusCommandBench()
        let result = bench.command.deliver(asked: .nan, type: "NORMAL", serial: "12345678")
        XCTAssertEqual(result.failure, .bolusInvalid)
        XCTAssertFalse(result.enacted)
        XCTAssertTrue(bench.port.commands.isEmpty)
        XCTAssertTrue(bench.store.cells("12345678").isEmpty)
    }

    func testAnOversizedDoseIsRefusedBeforeAnythingIsSent() {
        let bench = BolusCommandBench()
        let result = bench.command.deliver(
            asked: ApexProtocol.maximumBolusUnits + ApexProtocol.doseScale, type: "NORMAL", serial: "12345678"
        )
        XCTAssertEqual(result.failure, .bolusTooLarge)
        XCTAssertEqual(result.deliveredUnits, 0)
        XCTAssertTrue(bench.port.commands.isEmpty)
    }
}
