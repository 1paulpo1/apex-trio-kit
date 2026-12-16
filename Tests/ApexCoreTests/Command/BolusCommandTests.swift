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
    lazy var command: BolusCommand = BolusCommand(
        log, delivery, store, carrier, state, heartbeat, ApexTrace(log, preferences, time),
        readStatus: { [self] in
            if let scriptedFresh { return scriptedFresh() }
            return state.statusCard
        }
    )
    var scriptedFresh: (() -> ApexPumpState.StatusCard?)?

    init() {
        state.serialNumber = "12345678"
        delivery = ApexBolusDelivery(log, time, port)
        state.applyStatus(
            deliveryStatus(), raw: [], readAtMs: 1_000,
            settings: Self.settings(lowBolusSpeed: false)
        )
    }

    static func settings(lowBolusSpeed: Bool) -> ApexSettings {
        ApexSettings(
            lowBolusSpeed: lowBolusSpeed,
            keypadLock: false,
            autoOff: true,
            basalPatterns: false,
            dailyLimitEnabled: false,
            english: true,
            alarmSignalType: ApexSettings.alarmTypeSound,
            brightnessLevel: 0,
            autoOffHours: 4,
            lowInsulinUnits: 20,
            lowInsulinHalfHours: 8,
            extendedBolusAllowed: false,
            bgReminder: false,
            alarmDuration: ApexSettings.alarmDurationNormal,
            screenTimeoutRaw: 150,
            dailyLimitUnits: 100,
            maxBasalRaw: 100,
            maxBolusRaw: 240
        )
    }

    func applyFresh(locked: Bool = false, lowBolusSpeed: Bool = false) {
        state.applyStatus(
            deliveryStatus(locked: locked), raw: [], readAtMs: 2_000,
            settings: Self.settings(lowBolusSpeed: lowBolusSpeed)
        )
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

    func testACancelBeforeTheQueuedBolusStartsSendsNothing() {
        let bench = BolusCommandBench()
        XCTAssertFalse(bench.delivery.requestStop())

        let result = bench.command.deliver(asked: 1.0, type: "NORMAL", serial: "12345678")

        XCTAssertEqual(result.failure, .bolusCancelled)
        XCTAssertFalse(result.enacted)
        XCTAssertTrue(result.cancelPressed)
        XCTAssertTrue(result.cancelWasConfirmed)
        XCTAssertTrue(bench.port.commands.isEmpty)
        XCTAssertTrue(bench.store.cells("12345678").isEmpty)
    }

    func testANilFreshReadSendsNothingAndOpensNoAction() {
        let bench = BolusCommandBench()
        bench.scriptedFresh = { nil }

        let result = bench.command.deliver(asked: 0.1, type: "NORMAL", serial: "12345678")

        XCTAssertEqual(result.failure, .notConnected)
        XCTAssertFalse(result.enacted)
        XCTAssertTrue(bench.port.commands.isEmpty)
        XCTAssertTrue(bench.store.cells("12345678").isEmpty)
    }

    func testAFreshLockedStatusRefusesBeforeAnyCommandFrame() {
        let bench = BolusCommandBench()
        bench.scriptedFresh = {
            bench.applyFresh(locked: true)
            return bench.state.statusCard
        }

        let result = bench.command.deliver(asked: 0.1, type: "NORMAL", serial: "12345678")

        XCTAssertEqual(result.failure, .pumpNotTakingCommands)
        XCTAssertFalse(result.enacted)
        XCTAssertTrue(bench.port.commands.isEmpty)
    }

    func testAFreshSlowStatusLatchesSlowSpeed() throws {
        let bench = BolusCommandBench()
        bench.scriptedFresh = {
            bench.applyFresh(lowBolusSpeed: true)
            return bench.state.statusCard
        }
        bench.port.answerForOpcode = { _ in .accepted }

        let result = bench.command.deliver(asked: 0.1, type: "NORMAL", serial: "12345678")

        XCTAssertTrue(result.enacted)
        let action = try XCTUnwrap(bench.store.cells("12345678").first?.action)
        XCTAssertTrue(action.slowSpeed)
    }

    func testACancelAcceptedByThePumpIsReportedAsConfirmed() {
        let bench = BolusCommandBench()
        bench.port.answerForOpcode = { _ in .accepted }
        bench.port.onSendOpcode = { opcode in
            if opcode == ApexProtocol.ControlOpcode.bolus { bench.delivery.requestStop() }
        }

        let result = bench.command.deliver(asked: 1.0, type: "NORMAL", serial: "12345678")

        XCTAssertTrue(result.cancelPressed)
        XCTAssertTrue(result.cancelAccepted)
        XCTAssertTrue(result.cancelWasConfirmed)
        XCTAssertTrue(result.enacted)
    }

    func testSilenceOpensAnUncertainActionAndDoesNotSignalAcceptance() throws {
        let bench = BolusCommandBench()
        bench.port.answerForOpcode = { opcode in
            opcode == ApexProtocol.ControlOpcode.cancelBolus ? .accepted : .none
        }

        let result = bench.command.deliver(asked: 1.0, type: "NORMAL", serial: "12345678")

        XCTAssertTrue(result.uncertain)
        XCTAssertEqual(result.failure, .deliveryUncertain)
        XCTAssertTrue(result.enacted)
        XCTAssertEqual(bench.store.cells("12345678").count, 1)
        let action = try XCTUnwrap(bench.store.cells("12345678").first?.action)
        XCTAssertTrue(action.uncertain)
        XCTAssertEqual(action.amount, 1.0)
        XCTAssertEqual(action.seenUnits, 0.0)
        XCTAssertNil(BolusAccount(bench.store, "12345678").seenRow(action))
        guard case let .earlyBolus(row) = bench.carrier.written.first else { return XCTFail("no early row") }
        XCTAssertTrue(row.uncertain)
        XCTAssertEqual(row.amountUnits, 1.0)
    }

    func testALateCompletionDoesNotShortenTheUncertainRow() throws {
        let bench = BolusCommandBench()
        bench.port.answerForOpcode = { opcode in
            opcode == ApexProtocol.ControlOpcode.cancelBolus ? .accepted : .none
        }
        bench.port.onSendOpcode = { opcode in
            if opcode == ApexProtocol.ControlOpcode.cancelBolus {
                bench.delivery.onCompleted(ApexResponseFrame(pumpFrame(
                    object: ApexProtocol.ObjectType.bolusCompleted, payload: [20, 0]
                )))
            }
        }

        let result = bench.command.deliver(asked: 1.0, type: "NORMAL", serial: "12345678")

        XCTAssertTrue(result.uncertain)
        XCTAssertFalse(result.success)
        XCTAssertEqual(result.failure, .deliveryUncertain)
        let action = try XCTUnwrap(bench.store.cells("12345678").first?.action)
        XCTAssertTrue(action.uncertain)
        XCTAssertEqual(action.seenUnits, 0.5)
        XCTAssertNil(BolusAccount(bench.store, "12345678").seenRow(action))
        XCTAssertFalse(bench.carrier.written.contains { if case .bolus = $0 { return true }; return false })
    }

    func testACancelIsConfirmedOnlyByThePumpOrTheEndOfTheBolus() {
        XCTAssertTrue(BolusCommand.Result(
            success: false, enacted: false, deliveredUnits: 0, failure: .bolusCancelled, cancelPressed: true
        ).cancelWasConfirmed)
        XCTAssertTrue(BolusCommand.Result(
            success: false, enacted: true, deliveredUnits: 0, failure: .bolusShort,
            cancelPressed: true, cancelAccepted: true
        ).cancelWasConfirmed)
        XCTAssertTrue(BolusCommand.Result(
            success: true, enacted: true, deliveredUnits: 1, failure: nil,
            cancelPressed: true, completed: true
        ).cancelWasConfirmed)
        XCTAssertFalse(BolusCommand.Result(
            success: false, enacted: true, deliveredUnits: 0, failure: .bolusShort,
            cancelPressed: true
        ).cancelWasConfirmed)
        XCTAssertTrue(BolusCommand.Result(
            success: true, enacted: true, deliveredUnits: 1, failure: nil
        ).cancelWasConfirmed)
    }
}
