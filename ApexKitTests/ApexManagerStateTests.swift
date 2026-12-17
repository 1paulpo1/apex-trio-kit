import Foundation
import LoopKit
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

    func testASanitizedToZeroPairIsNotKnownLimits() {
        var state = ApexManagerState()
        state.limitsKnown = true
        state.maxBolusUnits = 0
        state.maxBasalRate = 2.5

        XCTAssertFalse(ApexManagerSettings(state).limitsKnown)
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

    func testTracePublicInLogDefaultsToFalseWithoutTheKey() throws {
        let json = #"{"serialNumber":"12345678","traceEnabled":true}"#
        let state = try XCTUnwrap(managerState(rawJSON: json))
        XCTAssertFalse(state.tracePublicInLog)
    }

    func testTracePublicInLogRoundTrips() throws {
        var state = ApexManagerState()
        state.tracePublicInLog = true
        let decoded = try XCTUnwrap(ApexManagerState(rawState: state.rawState))
        XCTAssertTrue(decoded.tracePublicInLog)
    }

    func testDeepLoggingDefaultsFalseWithoutTheKeyAndRoundTrips() throws {
        let json = #"{"serialNumber":"12345678","traceEnabled":true}"#
        let legacy = try XCTUnwrap(managerState(rawJSON: json))
        XCTAssertFalse(legacy.deepLogging)

        var state = ApexManagerState()
        state.deepLogging = true
        let decoded = try XCTUnwrap(ApexManagerState(rawState: state.rawState))
        XCTAssertTrue(decoded.deepLogging)
    }

    func testDeepOverrideDoesNotTouchTheKeptLines() {
        let log = ApexManagerLog()
        var problemTold = false
        log.onProblem = { _ in problemTold = true }
        log.deep("DEEP|1|0|1|r0s0|RX|len=1|aa")
        XCTAssertTrue(log.lines.isEmpty)
        XCTAssertFalse(problemTold)
    }

    func testDeepLoggingGetterFollowsState() {
        let state = ApexManagerState()
        let settings = ApexManagerSettings(state)
        XCTAssertFalse(settings.deepLogging)
        settings.update { $0.deepLogging = true }
        XCTAssertTrue(settings.deepLogging)
    }

    func testManagerSeedsAndRefreshesLogTracePublicFromState() {
        var state = ApexManagerState()
        state.tracePublicInLog = true
        let manager = ApexPumpManager(state: state, passwords: ApexMemoryPasswordStore())
        XCTAssertTrue(manager.log.tracePublic)

        manager.settings.update { $0.tracePublicInLog = false }
        XCTAssertFalse(manager.log.tracePublic)
    }

    func testAFutureSchemaIsRejectedRatherThanOverwritten() {
        let json = #"{"schemaVersion":99,"serialNumber":"12345678"}"#
        XCTAssertNil(managerState(rawJSON: json))
    }

    func testTeardownIsIdempotentAndStopsTheWatch() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        manager.startDriver()

        manager.teardown()
        manager.teardown()
        manager.forgetPump()

        XCTAssertFalse(manager.settings.state.onboarded)
    }

    func testForgetPumpClearsSecretsAndIdentifiers() {
        let passwords = ApexMemoryPasswordStore()
        var state = ApexManagerState()
        state.serialNumber = "12345678"
        state.pumpAddress = "PUMP-UUID"
        state.insulinType = 1
        state.maxBolusUnits = 6.0
        state.maxBasalRate = 2.5
        state.limitsKnown = true
        state.accountOpen = true
        let manager = ApexPumpManager(state: state, passwords: passwords)
        manager.settings.btPassword = "654321"
        manager.settings.btPasswordAlternate = "111111"
        XCTAssertEqual(passwords.password(forSerial: "12345678", alternate: false), "654321")

        manager.forgetPump()

        XCTAssertNil(passwords.password(forSerial: "12345678", alternate: false))
        XCTAssertNil(passwords.password(forSerial: "12345678", alternate: true))
        let raw = manager.settings.state.rawState["state"] as? String ?? ""
        XCTAssertFalse(raw.contains("654321"), raw)
        XCTAssertFalse(raw.contains("12345678"), raw)
        XCTAssertFalse(raw.contains("PUMP-UUID"), raw)
        XCTAssertEqual(manager.settings.state.serialNumber, "")
        XCTAssertFalse(manager.settings.state.onboarded)
        XCTAssertFalse(manager.settings.state.limitsKnown)
        XCTAssertFalse(manager.settings.state.accountOpen)
    }

    func testSetupPendingDefaultsOffAndSurvivesARoundTrip() throws {
        // A state saved before the flag existed reads it as off.
        let legacy = try XCTUnwrap(managerState(rawJSON: #"{"serialNumber":"12345678","onboarded":true}"#))
        XCTAssertFalse(legacy.setupPending)

        // A state written with the flag on reads it back on, so a restart between
        // pair and Set pump keeps the mandatory setup step pending.
        var state = ApexManagerState()
        state.setupPending = true
        let decoded = try XCTUnwrap(ApexManagerState(rawState: state.rawState))
        XCTAssertTrue(decoded.setupPending)
    }

    func testForgetPumpClearsSetupPending() {
        var state = ApexManagerState()
        state.setupPending = true
        let manager = ApexPumpManager(state: state, passwords: ApexMemoryPasswordStore())

        manager.forgetPump()

        XCTAssertFalse(manager.settings.state.setupPending)
    }

    @MainActor
    func testWaitingEventsAreCappedAtTheKeptRows() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        // No delegate set: events wait. Emit more than the cap through the rows' emit path.
        let total = ApexManagerState.rowsKept + 50
        for index in 0..<total {
            let event = NewPumpEvent(date: Date(timeIntervalSince1970: Double(index)), dose: nil, raw: Data("\(index)".utf8), title: "t", type: .bolus)
            manager.rows.emit?([event])
        }

        XCTAssertEqual(manager.waitingEvents.count, ApexManagerState.rowsKept)
        XCTAssertEqual(manager.waitingEvents.first?.raw, Data("50".utf8)) // the newest events are kept
        XCTAssertEqual(manager.waitingEvents.last?.raw, Data("\(total - 1)".utf8))
        // One log line for the whole overflow episode, not one per trimmed append.
        XCTAssertEqual(manager.log.lines.filter { $0.contains("pump events while no delegate was set") }.count, 1)

        let fake = RecordingPumpManagerDelegate()
        let flushed = expectation(description: "waiting events flushed")
        fake.onEvents = { flushed.fulfill() }
        manager.pumpManagerDelegate = fake
        waitForExpectations(timeout: 5)

        XCTAssertEqual(fake.receivedEvents.count, ApexManagerState.rowsKept)
        XCTAssertEqual(fake.receivedEvents.first?.raw, Data("50".utf8))
        XCTAssertEqual(fake.receivedEvents.last?.raw, Data("\(total - 1)".utf8))
        XCTAssertEqual(manager.waitingEvents.count, 0)

        // The flush ended the episode: a second overflow with no delegate logs once again.
        manager.pumpManagerDelegate = nil
        let secondTotal = ApexManagerState.rowsKept + 10
        for offset in 0..<secondTotal {
            let index = total + offset
            let event = NewPumpEvent(date: Date(timeIntervalSince1970: Double(index)), dose: nil, raw: Data("\(index)".utf8), title: "t", type: .bolus)
            manager.rows.emit?([event])
        }
        XCTAssertEqual(manager.waitingEvents.count, ApexManagerState.rowsKept)
        XCTAssertEqual(manager.waitingEvents.first?.raw, Data("\(total + 10)".utf8))
        XCTAssertEqual(manager.log.lines.filter { $0.contains("pump events while no delegate was set") }.count, 2)
    }

    func testUncertaintyModelReadsDeliveryUncertaintyLiveFromTheStore() {
        let serial = "24681357"
        var state = ApexManagerState()
        state.serialNumber = serial
        let manager = ApexPumpManager(state: state, passwords: ApexMemoryPasswordStore())
        // Start empty for this serial (and clear any forgetting of it from an earlier run).
        manager.store.activatePump(serial)
        manager.driver.pumpState.serialNumber = serial

        let model = ApexUncertaintyModel(manager)
        XCTAssertFalse(model.uncertain)

        // An uncertain open action lands in the same store the driver reads: the model sees it
        // on its next read, without being recreated.
        let account = BolusAccount(manager.store, serial)
        let (action, _) = account.commandAccepted(
            acceptedAtMs: 1_700_000_000_000, units: 1.0, type: "NORMAL", uncertain: true
        )
        XCTAssertTrue(model.uncertain)

        // Settled, as the reconciliation settles it by filling the cell: uncertain reads false again.
        guard var cell = manager.store.cells(serial).first(where: { $0.id == action.id }) else {
            XCTFail("the uncertain action's cell must be in the store")
            return
        }
        cell.units = action.amount
        manager.store.putCell(serial, cell)
        XCTAssertFalse(model.uncertain)

        manager.store.forgetPump(serial)
    }

    @MainActor
    func testUICoordinatorDelegatesAreWeak() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        let coordinator = ApexUICoordinator(pumpManager: manager, setup: nil, insulinTypes: [])

        var mock: CoordinatorDelegateMock? = CoordinatorDelegateMock()
        coordinator.pumpManagerOnboardingDelegate = mock
        coordinator.completionDelegate = mock
        XCTAssertNotNil(coordinator.pumpManagerOnboardingDelegate)
        XCTAssertNotNil(coordinator.completionDelegate)

        mock = nil
        XCTAssertNil(coordinator.pumpManagerOnboardingDelegate)
        XCTAssertNil(coordinator.completionDelegate)
    }

    @MainActor
    func testUICoordinatorLoadsOneScreenForPendingAndFreshManagers() {
        let fresh = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        let freshCoordinator = ApexUICoordinator(pumpManager: fresh, setup: nil, insulinTypes: [])
        freshCoordinator.loadViewIfNeeded()
        XCTAssertEqual(freshCoordinator.viewControllers.count, 1)

        var pendingState = ApexManagerState()
        pendingState.serialNumber = "12345678"
        pendingState.onboarded = true
        pendingState.setupPending = true
        let pending = ApexPumpManager(state: pendingState, passwords: ApexMemoryPasswordStore())
        let pendingCoordinator = ApexUICoordinator(pumpManager: pending, setup: nil, insulinTypes: [])
        pendingCoordinator.loadViewIfNeeded()
        XCTAssertEqual(pendingCoordinator.viewControllers.count, 1)
    }

    func testLogLinesCarryAnISO8601Stamp() throws {
        let log = ApexManagerLog()
        log.info("stamp info message")
        log.warn("stamp warn message")

        let lines = log.lines
        guard lines.count == 2 else { return XCTFail("expected two log lines, got \(lines)") }
        let expected: [(line: String, level: String, message: String)] = [
            (lines[0], "I", "stamp info message"),
            (lines[1], "W", "stamp warn message"),
        ]
        for (line, level, message) in expected {
            let pattern = #"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(Z|[+-]\d{2}:\d{2}) \#(level) \#(NSRegularExpression.escapedPattern(for: message))$"#
            let regex = try NSRegularExpression(pattern: pattern)
            let range = NSRange(line.startIndex..., in: line)
            XCTAssertEqual(regex.numberOfMatches(in: line, range: range), 1, line)
            let stamp = line.split(separator: " ", maxSplits: 1).first.map(String.init)
            XCTAssertNotNil(stamp.flatMap { ISO8601DateFormatter().date(from: $0) }, line)
        }
    }

    @MainActor
    func testUncertaintyCoordinatorCompletionDelegateIsWeak() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        let coordinator = ApexUncertaintyCoordinator(pumpManager: manager)

        var mock: CoordinatorDelegateMock? = CoordinatorDelegateMock()
        coordinator.completionDelegate = mock
        XCTAssertNotNil(coordinator.completionDelegate)

        mock = nil
        XCTAssertNil(coordinator.completionDelegate)
    }
}
