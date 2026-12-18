import Foundation
import LoopKit
import XCTest
@testable import ApexCore
@testable import ApexKit

/// The three-step onboarding model: the flow, the split search (scan, then password, then
/// connect), the mandatory setup step, and the rollback on cancel.
///
/// The scanner is not injectable, so the search's found and timeout transitions are driven
/// through the model's `#if DEBUG` entry points; the search timeout itself is swallowed so
/// no test waits 30 s.
final class ApexOnboardingModelTests: XCTestCase {

    /// A model with no events, no announcements, and a search timeout that never fires: the
    /// tests drive the search's found and timeout transitions through the model's test entry
    /// points instead.
    private func makeModel(
        manager: ApexPumpManager? = nil,
        insulinTypes: [InsulinType] = [],
        startAtSetup: Bool = false,
        events: ApexOnboardingModel.Events? = nil
    ) -> ApexOnboardingModel {
        let manager = manager ?? ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        let events = events ?? ApexOnboardingModel.Events(didCreate: { _ in }, didFinish: { _ in }, didCancel: { _ in })
        let model = ApexOnboardingModel(pumpManager: manager, insulinTypes: insulinTypes, startAtSetup: startAtSetup, events: events)
        model.announce = { _ in }
        model.scheduleSearchTimeout = { _, _ in }
        return model
    }

    /// A manager flagged for the mandatory setup step. Onboarded after init, so the driver is
    /// not started against a real link in the test.
    private func setupPendingManager() -> ApexPumpManager {
        var state = ApexManagerState()
        state.setupPending = true
        let manager = ApexPumpManager(state: state, passwords: ApexMemoryPasswordStore())
        manager.settings.update { $0.onboarded = true }
        return manager
    }

    /// Let the main queue settle: the pair and setup outcomes arrive through main-queue hops,
    /// and the assertions below must see the state after those hops have run.
    private func waitForMainQueueDrain(times: Int = 2, timeout: TimeInterval = 5) {
        for _ in 0..<times {
            let drained = expectation(description: "main queue drained")
            DispatchQueue.main.async { drained.fulfill() }
            waitForExpectations(timeout: timeout)
        }
    }

    // MARK: The flow

    func testFlowStartsAtIntroAndContinueMovesToPairing() {
        let model = makeModel()

        XCTAssertEqual(model.step, .intro)
        XCTAssertFalse(model.recovered)
        XCTAssertEqual(model.search, .idle)
        XCTAssertFalse(model.busy)

        model.continueToPairing()

        XCTAssertEqual(model.step, .pairing)
    }

    func testSearchConnectAndSetPumpRequireTheirStep() {
        let model = makeModel()
        model.serial = "12345678"
        XCTAssertTrue(model.canSearch)

        model.searchForPump()                              // intro: the step gate refuses
        XCTAssertEqual(model.search, .idle)
        XCTAssertFalse(model.busy)

        model.continueToPairing()
        model.searchForPump()
        model.foundForTesting(address: "ADDR")

        var writes = 0
        model.setupForApp = { completion in
            writes += 1
            completion(ApexPumpSetup.Outcome(failure: nil, enacted: true))
        }
        model.setPump()                                    // pairing: the step gate refuses
        waitForMainQueueDrain()

        XCTAssertEqual(writes, 0)
        XCTAssertFalse(model.busy)
        XCTAssertNil(model.setupError)
        XCTAssertEqual(model.step, .pairing)
    }

    // MARK: Search

    func testSearchFoundMovesToPasswordStepAndStopsScanning() {
        let model = makeModel()
        var announcements: [String] = []
        model.announce = { announcements.append($0) }
        model.continueToPairing()

        XCTAssertFalse(model.canSearch)                     // serial missing
        model.serial = "12345678"
        XCTAssertTrue(model.canSearch)

        model.searchForPump()
        XCTAssertEqual(model.search, .searching)
        XCTAssertTrue(model.busy)
        XCTAssertFalse(model.canSearch)                    // searching: not idle
        XCTAssertEqual(
            model.message,
            "Looking for APEX12345678..."
        )

        model.foundForTesting(address: "ADDR-1")

        XCTAssertEqual(model.search, .found(address: "ADDR-1", signal: nil))
        XCTAssertFalse(model.busy)
        XCTAssertEqual(model.step, .pairing)               // the password step, not the setup step
        XCTAssertFalse(model.canConnect)                   // the password is asked only after the find
        XCTAssertEqual(model.message, "Found. Enter the Bluetooth password.")
        XCTAssertEqual(announcements.last, "Found. Enter the Bluetooth password.")
        XCTAssertNil(model.pairingError)                   // an announcement, not an alert
    }

    func testFoundCarriesTheAdvertisementSignalAndSearchAgainClearsIt() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        let model = makeModel(manager: manager)
        model.continueToPairing()
        model.serial = "12345678"
        model.searchForPump()

        model.foundForTesting(address: "ADDR-1", signal: -63)

        XCTAssertEqual(model.foundSignal, -63)

        model.searchAgain()

        XCTAssertNil(model.foundSignal)
        XCTAssertNil(model.foundAddress)
        XCTAssertEqual(model.search, .idle)
    }

    func testSearchTimeoutPublishesNotFoundAndStaysAtPairing() {
        let model = makeModel()
        model.continueToPairing()
        model.serial = "12345678"

        model.searchForPump()
        model.searchTimedOutForTesting()

        XCTAssertEqual(model.search, .idle)
        XCTAssertFalse(model.busy)
        XCTAssertEqual(model.step, .pairing)
        XCTAssertEqual(model.message, "APEX12345678 was not found nearby.")
        XCTAssertEqual(model.pairingError, "APEX12345678 was not found nearby.")
        XCTAssertTrue(model.canSearch)                     // a timed-out search can run again
    }

    func testChangingTheSerialInvalidatesTheFoundAddress() {
        let model = makeModel()
        model.continueToPairing()
        model.serial = "12345678"
        model.searchForPump()
        model.foundForTesting(address: "ADDR")
        model.password = "654321"
        XCTAssertTrue(model.canConnect)

        model.serial = "87654321"                          // a different pump: the address is stale

        XCTAssertEqual(model.search, .idle)
        XCTAssertFalse(model.canConnect)
        XCTAssertTrue(model.canSearch)                     // search the new serial instead
    }

    // MARK: Connect

    func testConnectSuccessEntersSetupAndSetsPending() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        manager.driver.pairHook = { complete in complete(true, false) }
        defer { manager.driver.pairHook = nil }
        var created = 0
        let model = makeModel(manager: manager, events: ApexOnboardingModel.Events(
            didCreate: { _ in created += 1 }, didFinish: { _ in }, didCancel: { _ in }
        ))
        model.continueToPairing()
        model.serial = "12345678"
        model.searchForPump()
        model.foundForTesting(address: "NEW-ADDR")
        model.password = "654321"
        XCTAssertTrue(model.canConnect)

        model.connect()
        waitForMainQueueDrain()

        XCTAssertEqual(model.step, .setup)
        XCTAssertTrue(manager.settings.state.setupPending) // Task 1: pair's success path set the flag
        XCTAssertEqual(created, 1)
        XCTAssertFalse(model.busy)

        // The write step is the only place Connect runs: a second call from setup does nothing.
        model.connect()
        waitForMainQueueDrain()
        XCTAssertEqual(created, 1)
        XCTAssertFalse(model.busy)
    }

    func testConnectFailureStaysAtPairingWithTheMessage() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        manager.driver.pairHook = { complete in complete(false, true) }
        defer { manager.driver.pairHook = nil }
        let model = makeModel(manager: manager)
        model.continueToPairing()
        model.serial = "12345678"
        model.searchForPump()
        model.foundForTesting(address: "NEW-ADDR")
        model.password = "654321"

        model.connect()
        waitForMainQueueDrain()

        XCTAssertEqual(model.step, .pairing)
        XCTAssertEqual(model.message, "The pump refused the password.")
        XCTAssertEqual(model.pairingError, "The pump refused the password.")
        XCTAssertFalse(manager.settings.state.setupPending)
        XCTAssertFalse(manager.settings.state.onboarded)
    }

    func testVanishedPumpAfterFindFailsOnConnectAndStays() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        manager.driver.pairHook = { complete in complete(false, false) }
        defer { manager.driver.pairHook = nil }
        let model = makeModel(manager: manager)
        model.continueToPairing()
        model.serial = "12345678"
        model.searchForPump()
        model.foundForTesting(address: "NEW-ADDR")
        model.password = "654321"

        model.connect()
        waitForMainQueueDrain()

        // The pump was found but is gone: the screen stays on the password step with the
        // pairing failure message, never silently proceeds.
        XCTAssertEqual(model.step, .pairing)
        XCTAssertEqual(model.search, .found(address: "NEW-ADDR", signal: nil))
        XCTAssertEqual(
            model.message,
            "The pump did not answer. Check the serial number and keep the pump near the phone."
        )
        XCTAssertEqual(
            model.pairingError,
            "The pump did not answer. Check the serial number and keep the pump near the phone."
        )
        XCTAssertFalse(manager.settings.state.setupPending)
    }

    // MARK: Setup

    func testSetPumpDisabledWithoutInsulinWhenTypesExist() {
        let manager = setupPendingManager()
        let model = makeModel(manager: manager, insulinTypes: [.novolog, .humalog], startAtSetup: true)

        model.insulin = nil
        XCTAssertFalse(model.canSetPump)

        model.insulin = .novolog
        XCTAssertTrue(model.canSetPump)

        model.heartbeat = 0                                   // a beat of zero is no heartbeat
        XCTAssertFalse(model.canSetPump)
        model.heartbeat = ApexConst.heartbeatPeriodDefault
        XCTAssertTrue(model.canSetPump)

        // An empty list from the app is not a missing choice: no requirement applies, as today.
        let model2 = makeModel(manager: manager, insulinTypes: [], startAtSetup: true)
        XCTAssertNil(model2.insulin)
        XCTAssertTrue(model2.canSetPump)
    }

    func testSetPumpWritesInsulinHeartbeatAndClearsPending() {
        let manager = setupPendingManager()
        var finished = 0
        let model = makeModel(manager: manager, insulinTypes: [.novolog, .humalog], startAtSetup: true,
                              events: ApexOnboardingModel.Events(
                                didCreate: { _ in }, didFinish: { _ in finished += 1 }, didCancel: { _ in }
                              ))
        model.setupForApp = { completion in completion(ApexPumpSetup.Outcome(failure: nil, enacted: true)) }
        model.insulin = .humalog
        model.heartbeat = 3
        XCTAssertTrue(model.canSetPump)

        model.setPump()
        waitForMainQueueDrain()

        XCTAssertEqual(manager.settings.state.insulinType, InsulinType.humalog.rawValue)
        XCTAssertEqual(manager.settings.state.heartbeatPeriod, 3)
        XCTAssertFalse(manager.settings.state.setupPending)
        XCTAssertEqual(finished, 1)
        XCTAssertFalse(model.busy)
        XCTAssertNil(model.setupError)
        XCTAssertEqual(model.message, "The pump is set up for the app.")
    }

    func testSetPumpFailureKeepsPendingAndShowsError() {
        let manager = setupPendingManager()
        var finished = 0
        let model = makeModel(manager: manager, startAtSetup: true,
                              events: ApexOnboardingModel.Events(
                                didCreate: { _ in }, didFinish: { _ in finished += 1 }, didCancel: { _ in }
                              ))
        model.setupForApp = { completion in completion(ApexPumpSetup.Outcome(failure: "The pump did not answer.", enacted: false)) }

        model.setPump()
        waitForMainQueueDrain()

        XCTAssertEqual(model.setupError, "The pump did not answer.")
        XCTAssertEqual(model.message, "The pump did not answer.")
        XCTAssertTrue(manager.settings.state.setupPending) // nothing persisted on a failed write
        XCTAssertEqual(finished, 0)
        XCTAssertEqual(model.step, .setup)
        XCTAssertFalse(model.busy)

        // Retry clears the alert and, with the write now succeeding, completes the setup.
        model.setupForApp = { completion in completion(ApexPumpSetup.Outcome(failure: nil, enacted: true)) }
        model.retry()
        XCTAssertNil(model.setupError)
        waitForMainQueueDrain()
        XCTAssertFalse(manager.settings.state.setupPending)
        XCTAssertEqual(finished, 1)
    }

    // MARK: Cancel

    func testCancelFromSetupForgetsPumpAndClearsPending() {
        let manager = setupPendingManager()
        var finished = 0
        var cancelled = 0
        let model = makeModel(manager: manager, startAtSetup: true,
                              events: ApexOnboardingModel.Events(
                                didCreate: { _ in }, didFinish: { _ in finished += 1 }, didCancel: { _ in cancelled += 1 }
                              ))

        model.cancel()

        XCTAssertEqual(cancelled, 1)
        XCTAssertEqual(finished, 0)                        // nothing was handed to Trio
        XCTAssertFalse(manager.settings.state.setupPending)
        XCTAssertFalse(manager.settings.state.onboarded)
        XCTAssertEqual(manager.settings.state.serialNumber, "")
    }

    func testCancelFromIntroFiresDidCancelAndLeavesTheManagerAlone() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        var cancelled = 0
        let model = makeModel(manager: manager, events: ApexOnboardingModel.Events(
            didCreate: { _ in }, didFinish: { _ in }, didCancel: { _ in cancelled += 1 }
        ))
        XCTAssertEqual(model.step, .intro)

        model.cancel()

        XCTAssertEqual(cancelled, 1)
        // Nothing was paired: the pairing cancel is a no-op and the manager keeps its (empty) state.
        XCTAssertFalse(manager.settings.state.onboarded)
        XCTAssertFalse(manager.settings.state.setupPending)
        XCTAssertEqual(manager.settings.state.serialNumber, "")
        XCTAssertEqual(manager.settings.state.pumpAddress, "")
    }

    func testCancelFromPairingCancelsThePairingAndRollsBack() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        // The pump never answers: the pairing stays in flight until the cancel rolls it back.
        manager.driver.pairHook = { _ in }
        defer { manager.driver.pairHook = nil }
        var cancelled = 0
        let model = makeModel(manager: manager, events: ApexOnboardingModel.Events(
            didCreate: { _ in }, didFinish: { _ in }, didCancel: { _ in cancelled += 1 }
        ))
        model.continueToPairing()
        model.serial = "12345678"
        model.searchForPump()
        model.foundForTesting(address: "NEW-ADDR")
        model.password = "654321"
        model.connect()
        waitForMainQueueDrain(times: 1)
        XCTAssertTrue(model.busy)
        XCTAssertEqual(manager.settings.state.serialNumber, "12345678") // the attempt wrote it

        model.cancel()
        waitForMainQueueDrain(times: 1)

        XCTAssertEqual(cancelled, 1)
        // The manager cancelled the attempt: `pair`'s transaction rolled the snapshot back and the
        // model got the cancellation through its completion.
        XCTAssertEqual(manager.settings.state.serialNumber, "")
        XCTAssertEqual(manager.settings.state.pumpAddress, "")
        XCTAssertNil(manager.settings.state.insulinType)
        XCTAssertFalse(manager.settings.state.onboarded)
        XCTAssertFalse(manager.settings.state.setupPending)
        XCTAssertEqual(model.message, "Pairing was cancelled.")
        XCTAssertNil(model.pairingError)                    // the cancellation is not an alert
        XCTAssertFalse(model.busy)
        XCTAssertEqual(model.step, .pairing)                // no nonsense step change on cancel
    }

    func testCancelAfterAPairForgottenByBackForgetsThePump() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        manager.driver.pairHook = { complete in complete(true, false) }
        defer { manager.driver.pairHook = nil }
        var finished = 0
        var cancelled = 0
        let model = makeModel(manager: manager, events: ApexOnboardingModel.Events(
            didCreate: { _ in }, didFinish: { _ in finished += 1 }, didCancel: { _ in cancelled += 1 }
        ))
        model.continueToPairing()
        model.serial = "12345678"
        model.searchForPump()
        model.foundForTesting(address: "ADDR")
        model.password = "654321"
        model.connect()
        waitForMainQueueDrain()
        XCTAssertEqual(model.step, .setup)

        // Back to pairing with the pair already done: nothing is in flight, so only the pump itself
        // can be rolled back from here.
        model.back()
        XCTAssertEqual(model.step, .pairing)
        XCTAssertTrue(manager.settings.state.onboarded)
        XCTAssertTrue(manager.settings.state.setupPending)

        model.cancel()

        // Cancel promises a rollback: the paired pump is forgotten and its pending step goes with
        // it, and nothing is handed to Trio.
        XCTAssertEqual(cancelled, 1)
        XCTAssertEqual(finished, 0)
        XCTAssertFalse(manager.settings.state.onboarded)
        XCTAssertFalse(manager.settings.state.setupPending)
        XCTAssertEqual(manager.settings.state.serialNumber, "")
        XCTAssertEqual(manager.settings.state.pumpAddress, "")
    }

    func testCancelFromPairingStopsTheScanItself() {
        let model = makeModel()
        model.continueToPairing()
        model.serial = "12345678"
        model.searchForPump()
        XCTAssertEqual(model.search, .searching)

        model.cancel()

        // The cancel invalidates the attempt: the scan and its late find cannot settle after it,
        // without waiting for the view's teardown.
        XCTAssertEqual(model.search, .idle)
        XCTAssertFalse(model.busy)
        model.foundForTesting(address: "LATE")
        XCTAssertEqual(model.search, .idle)
    }

    func testClearPairingErrorDismissesTheAlert() {
        let model = makeModel()
        model.continueToPairing()
        model.serial = "12345678"
        model.searchForPump()
        model.searchTimedOutForTesting()
        XCTAssertEqual(model.pairingError, "APEX12345678 was not found nearby.")

        model.clearPairingError()

        XCTAssertNil(model.pairingError)
        XCTAssertEqual(model.step, .pairing)
        XCTAssertEqual(model.search, .idle)
    }

    func testCancelBeforeScheduledSetPumpWriteInvokesNothing() {
        let manager = setupPendingManager()
        var writes = 0
        let model = makeModel(manager: manager, startAtSetup: true)
        model.setupForApp = { completion in
            writes += 1
            completion(ApexPumpSetup.Outcome(failure: nil, enacted: true))
        }

        model.setPump()
        model.cancel()                                    // before the scheduled write runs
        waitForMainQueueDrain()

        XCTAssertEqual(writes, 0)                         // the stale write never ran
        XCTAssertNil(model.setupError)
        XCTAssertNil(model.pairingError)
        XCTAssertFalse(manager.settings.state.onboarded)
        XCTAssertFalse(manager.settings.state.setupPending)
    }

    func testClearSetupErrorDismissesTheAlertWithoutRerunningTheWrite() {
        let manager = setupPendingManager()
        var writes = 0
        var finished = 0
        let model = makeModel(manager: manager, startAtSetup: true,
                              events: ApexOnboardingModel.Events(
                                didCreate: { _ in }, didFinish: { _ in finished += 1 }, didCancel: { _ in }
                              ))
        model.setupForApp = { completion in
            writes += 1
            completion(ApexPumpSetup.Outcome(failure: "The pump did not answer.", enacted: false))
        }

        model.setPump()
        waitForMainQueueDrain()
        XCTAssertEqual(model.setupError, "The pump did not answer.")

        model.clearSetupError()
        waitForMainQueueDrain()

        XCTAssertNil(model.setupError)
        XCTAssertEqual(writes, 1)                           // dismissing the alert reruns nothing
        XCTAssertTrue(manager.settings.state.setupPending)
        XCTAssertEqual(finished, 0)
        XCTAssertFalse(model.busy)
    }

    func testLateSetPumpOutcomeAfterCancelIsIgnored() {
        let manager = setupPendingManager()
        var finished = 0
        var cancelled = 0
        let model = makeModel(manager: manager, insulinTypes: [.humalog], startAtSetup: true,
                              events: ApexOnboardingModel.Events(
                                didCreate: { _ in }, didFinish: { _ in finished += 1 }, didCancel: { _ in cancelled += 1 }
                              ))
        var outcome: ((ApexPumpSetup.Outcome) -> Void)?
        model.setupForApp = { completion in outcome = completion }
        model.insulin = .humalog
        model.heartbeat = 3
        model.setPump()
        waitForMainQueueDrain(times: 1)         // the seam now holds the completion: the write is in flight
        XCTAssertNotNil(outcome)
        XCTAssertTrue(model.busy)

        // Cancel while the write is in flight: the generation is bumped and the pump forgotten.
        model.cancel()
        XCTAssertEqual(cancelled, 1)

        // The late success must neither persist anything nor complete onboarding.
        outcome?(ApexPumpSetup.Outcome(failure: nil, enacted: true))
        waitForMainQueueDrain()

        XCTAssertEqual(finished, 0)
        XCTAssertNil(manager.settings.state.insulinType)
        XCTAssertEqual(manager.settings.state.heartbeatPeriod, ApexConst.heartbeatPeriodDefault)
        XCTAssertFalse(manager.settings.state.onboarded)
        XCTAssertFalse(manager.settings.state.setupPending) // cleared by forgetPump, not by the late write
        XCTAssertNil(model.setupError)
    }

    func testStopInvalidatesAnInFlightSetPumpOutcomeWithoutForgettingThePump() {
        let manager = setupPendingManager()
        var finished = 0
        let model = makeModel(manager: manager, insulinTypes: [.humalog], startAtSetup: true,
                              events: ApexOnboardingModel.Events(
                                didCreate: { _ in }, didFinish: { _ in finished += 1 }, didCancel: { _ in }
                              ))
        var outcome: ((ApexPumpSetup.Outcome) -> Void)?
        model.setupForApp = { completion in outcome = completion }
        model.insulin = .humalog
        model.heartbeat = 3
        model.setPump()
        waitForMainQueueDrain(times: 1)
        XCTAssertNotNil(outcome)
        XCTAssertTrue(model.busy)

        // Teardown while the write is in flight: the generation moves on, but nothing is forgotten.
        model.stop()
        outcome?(ApexPumpSetup.Outcome(failure: nil, enacted: true))
        waitForMainQueueDrain()

        XCTAssertEqual(finished, 0)
        XCTAssertNil(manager.settings.state.insulinType)
        XCTAssertEqual(manager.settings.state.heartbeatPeriod, ApexConst.heartbeatPeriodDefault)
        XCTAssertTrue(manager.settings.state.setupPending)  // still awaiting Set pump, not forgotten
        XCTAssertTrue(manager.settings.state.onboarded)
        XCTAssertNil(model.setupError)
    }

    // MARK: Recovered start

    func testStartAtSetupWhenPendingAndIsOnboarded() {
        let manager = setupPendingManager()
        let model = makeModel(manager: manager, startAtSetup: true)

        XCTAssertEqual(model.step, .setup)
        XCTAssertTrue(model.recovered)
        XCTAssertEqual(model.serial, "")                   // recovered: no pairing inputs to go back to
        XCTAssertNil(model.insulin)
    }

    // MARK: Back

    func testBackFromPairingReturnsToIntroAndStopsTheSearch() {
        let model = makeModel()
        model.continueToPairing()
        model.serial = "12345678"
        model.searchForPump()
        XCTAssertEqual(model.search, .searching)

        model.back()

        XCTAssertEqual(model.step, .intro)
        XCTAssertEqual(model.search, .idle)
        XCTAssertFalse(model.busy)
        model.foundForTesting(address: "LATE")             // the abandoned scan cannot settle
        XCTAssertEqual(model.search, .idle)
        XCTAssertTrue(model.canSearch)
    }

    func testBackFromSetupReturnsToPairingAndKeepsTheInputs() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        manager.driver.pairHook = { complete in complete(true, false) }
        defer { manager.driver.pairHook = nil }
        let model = makeModel(manager: manager, insulinTypes: [.novolog])
        model.continueToPairing()
        model.serial = "12345678"
        model.searchForPump()
        model.foundForTesting(address: "ADDR")
        model.password = "654321"
        model.connect()
        waitForMainQueueDrain()
        XCTAssertEqual(model.step, .setup)

        model.back()

        XCTAssertEqual(model.step, .pairing)
        XCTAssertEqual(model.serial, "12345678")           // the pairing inputs are still filled
        XCTAssertEqual(model.password, "654321")
        XCTAssertEqual(model.search, .found(address: "ADDR", signal: nil))
        // Back does not roll the pump back: it stays paired and flagged; Cancel is what forgets it.
        XCTAssertTrue(manager.settings.state.onboarded)
        XCTAssertTrue(manager.settings.state.setupPending)
    }

    func testBackFromSetupIsRefusedOnTheRecoveredPath() {
        let model = makeModel(manager: setupPendingManager(), startAtSetup: true)

        model.back()

        XCTAssertEqual(model.step, .setup)                 // no pairing inputs to go back to
    }

    func testBackFromSetupIsRefusedWhileSetPumpIsInFlight() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        manager.driver.pairHook = { complete in complete(true, false) }
        defer { manager.driver.pairHook = nil }
        let model = makeModel(manager: manager, insulinTypes: [.humalog])
        model.continueToPairing()
        model.serial = "12345678"
        model.searchForPump()
        model.foundForTesting(address: "ADDR")
        model.password = "654321"
        model.connect()
        waitForMainQueueDrain()
        XCTAssertEqual(model.step, .setup)
        XCTAssertFalse(model.recovered)                    // the in-session path offers Back

        var outcome: ((ApexPumpSetup.Outcome) -> Void)?
        model.setupForApp = { completion in outcome = completion }
        model.insulin = .humalog
        model.setPump()
        waitForMainQueueDrain(times: 1)         // the write is in flight, its outcome still held
        XCTAssertTrue(model.busy)

        model.back()

        XCTAssertEqual(model.step, .setup)                 // the write owns the screen while it runs
        outcome?(ApexPumpSetup.Outcome(failure: nil, enacted: true))
        waitForMainQueueDrain()
        XCTAssertFalse(manager.settings.state.setupPending) // the refused Back left the write alone
        XCTAssertNil(model.setupError)
    }

    // MARK: Serial edits

    func testSerialKeepsOnlyDigitsAndStopsAtEight() {
        let model = makeModel()
        model.continueToPairing()

        model.serial = " 12-34ab56 7890"
        XCTAssertEqual(model.serial, "12345678")
        XCTAssertTrue(model.serialComplete)
        XCTAssertNil(model.serialHint)

        model.serial = "abc"
        XCTAssertEqual(model.serial, "")
        XCTAssertFalse(model.serialComplete)
        XCTAssertEqual(model.serialHint, "Enter the 8-digit serial number.")
        XCTAssertFalse(model.canSearch)
    }

    func testSearchAgainResetsTheFoundPumpSoAnotherSerialCanBeTried() {
        let model = makeModel()
        model.continueToPairing()
        model.serial = "12345678"
        model.searchForPump()
        model.foundForTesting(address: "ADDR")
        model.password = "654321"
        XCTAssertEqual(model.foundAddress, "ADDR")
        XCTAssertEqual(model.foundPumpName, "APEX12345678")
        XCTAssertTrue(model.canConnect)

        model.searchAgain()

        XCTAssertEqual(model.search, .idle)
        XCTAssertNil(model.foundAddress)
        XCTAssertNil(model.foundPumpName)
        XCTAssertEqual(model.password, "")                  // the old pump's password goes with it
        XCTAssertFalse(model.acknowledgeNoPassword)
        XCTAssertEqual(model.step, .pairing)
        XCTAssertTrue(model.canSearch)                      // a different serial can be searched
        XCTAssertFalse(model.canConnect)
    }

    func testSearchAgainDoesNothingWhileBusy() {
        let model = makeModel()
        model.continueToPairing()
        model.serial = "12345678"
        model.searchForPump()

        model.searchAgain()

        XCTAssertEqual(model.search, .searching)            // the running scan is left alone
        XCTAssertTrue(model.busy)
    }

    func testChangingTheSerialWhileSearchingInvalidatesTheScan() {
        let model = makeModel()
        model.continueToPairing()
        model.serial = "12345678"
        model.searchForPump()
        XCTAssertEqual(model.search, .searching)

        model.serial = "87654321"

        XCTAssertEqual(model.search, .idle)
        XCTAssertFalse(model.busy)
        model.foundForTesting(address: "OLD")              // the scan for the old serial cannot settle
        XCTAssertEqual(model.search, .idle)
        XCTAssertTrue(model.canSearch)
    }

    func testSettingTheSerialToItsOwnValueKeepsTheFoundPump() {
        let model = makeModel()
        model.continueToPairing()
        model.serial = "12345678"
        model.searchForPump()
        model.foundForTesting(address: "ADDR")
        XCTAssertEqual(model.search, .found(address: "ADDR", signal: nil))

        model.serial = "12345678"                          // a same-value commit is not an edit

        XCTAssertEqual(model.search, .found(address: "ADDR", signal: nil))
    }

    // MARK: Highlight

    func testPendingSetupHighlightYieldsToARealAlarm() {
        let manager = setupPendingManager()
        let status = ApexStatusV1(
            activeProfileIndex: 0, clockSeconds: 0, reservoirUnits: 100, deliveredTodayUnits: 0,
            lastStop: nil, tbrElapsedMinutes: 0, scheduledBasalRate: 0.65, suspended: false,
            locked: false, tbrActive: false, tbrRate: 0, tbrMode: 0, activeAlarmCodes: [42],
            tbrDurationMinutes: 0, batteryBars: 2
        )
        manager.driver.pumpState.applyStatus(status, raw: [], readAtMs: 1_000)

        let highlight = manager.pumpStatusHighlight

        XCTAssertEqual(highlight?.localizedMessage, "Pump alarm")
        XCTAssertEqual(highlight?.state, .critical)
    }

    func testPendingSetupHighlightShowsWhenNoAlarmAndAccountClosed() {
        let manager = setupPendingManager()
        XCTAssertFalse(manager.settings.state.accountOpen)
        XCTAssertTrue(manager.driver.pumpState.activeAlarmCodes.isEmpty)

        let highlight = manager.pumpStatusHighlight

        XCTAssertEqual(highlight?.localizedMessage, "Pump setup incomplete")
        XCTAssertEqual(highlight?.imageName, "exclamationmark.triangle.fill")
        XCTAssertEqual(highlight?.state, .critical)
    }

    // MARK: No-password toggle

    func testNoPasswordToggleSetsTheSentinelAndGatesConnect() {
        let model = makeModel()
        model.continueToPairing()
        model.serial = "12345678"
        model.searchForPump()
        model.foundForTesting(address: "ADDR")

        XCTAssertFalse(model.canConnect)               // empty password: no silent default

        model.setNoPassword(true)                      // the toggle on: sentinel password, acknowledged
        XCTAssertTrue(model.acknowledgeNoPassword)
        XCTAssertEqual(model.password, ApexBtPassword.none)
        XCTAssertTrue(model.canConnect)

        model.setNoPassword(false)                     // the toggle off: field cleared for a real password
        XCTAssertFalse(model.acknowledgeNoPassword)
        XCTAssertEqual(model.password, "")
        XCTAssertFalse(model.canConnect)

        model.password = "654321"                      // a real password needs no toggle
        XCTAssertTrue(model.canConnect)
        XCTAssertFalse(model.acknowledgeNoPassword)

        model.setNoPassword(true)
        model.password = "123456"                      // editing manually turns the toggle off
        XCTAssertFalse(model.acknowledgeNoPassword)
        XCTAssertTrue(model.canConnect)

        model.password = ApexBtPassword.none           // the sentinel typed by hand is not acknowledged
        XCTAssertFalse(model.acknowledgeNoPassword)
        XCTAssertFalse(model.canConnect)
    }

    // MARK: Cancel enablement

    func testCancelStaysAvailableWhileSearchingAndConnecting() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        manager.driver.pairHook = { _ in }             // the pair hangs: Busy for the whole attempt
        defer { manager.driver.pairHook = nil }
        let model = makeModel(manager: manager)
        model.continueToPairing()
        XCTAssertTrue(model.canCancel)

        model.serial = "12345678"
        model.searchForPump()
        XCTAssertTrue(model.busy)
        XCTAssertTrue(model.canCancel)                 // a 30 s scan never traps the user

        model.foundForTesting(address: "ADDR")
        model.password = "654321"
        model.connect()
        waitForMainQueueDrain(times: 1)
        XCTAssertTrue(model.busy)
        XCTAssertTrue(model.canCancel)                 // cancel rolls the pair back safely
    }

    func testCancelIsDisabledOnlyWhileSetPumpRuns() {
        let manager = setupPendingManager()
        let model = makeModel(manager: manager, insulinTypes: [.humalog], startAtSetup: true)
        var outcome: ((ApexPumpSetup.Outcome) -> Void)?
        model.setupForApp = { completion in outcome = completion }
        model.insulin = .humalog
        XCTAssertTrue(model.canCancel)                 // idle on setup: nothing in flight

        model.setPump()
        waitForMainQueueDrain(times: 1)
        XCTAssertTrue(model.busy)
        XCTAssertFalse(model.canCancel)                // the write owns the pump while it runs

        outcome?(ApexPumpSetup.Outcome(failure: nil, enacted: true))
        waitForMainQueueDrain()
        XCTAssertFalse(model.busy)
        XCTAssertTrue(model.canCancel)                 // back once the write is done
    }

    // MARK: Ported from ApexPairingModelTests

    func testAnnouncesMessageTransitionsOnce() {
        let model = makeModel()
        var announcements: [String] = []
        model.announce = { announcements.append($0) }

        model.message = "Looking for the pump."
        XCTAssertEqual(announcements, ["Looking for the pump."])

        model.message = "Looking for the pump."         // re-setting the same message posts nothing
        XCTAssertEqual(announcements, ["Looking for the pump."])

        model.message = ""                              // clearing the message posts nothing
        XCTAssertEqual(announcements, ["Looking for the pump."])

        model.message = "Found. Connecting."
        model.message = "Connected."
        XCTAssertEqual(announcements, ["Looking for the pump.", "Found. Connecting.", "Connected."])

        model.message = "Connected."                    // repeat is silent again
        XCTAssertEqual(announcements, ["Looking for the pump.", "Found. Connecting.", "Connected."])

        model.message = ""                              // a transition back in posts again:
        model.message = "Connected."                    // the rule is new != old, not ever-announced
        XCTAssertEqual(announcements, ["Looking for the pump.", "Found. Connecting.", "Connected.", "Connected."])
    }

    func testFindHintExplainsDisabledSearchAndConnect() {
        let model = makeModel()
        model.continueToPairing()

        XCTAssertEqual(model.serialHint, "Enter the 8-digit serial number.")  // the pairing status section
        XCTAssertEqual(model.findHint, "Enter the 8-digit serial number.")
        XCTAssertFalse(model.canSearch)
        XCTAssertFalse(model.canConnect)

        model.serial = "12345678"
        XCTAssertNil(model.serialHint)
        XCTAssertNil(model.findHint)                                        // search can run
        XCTAssertTrue(model.canSearch)

        model.searchForPump()
        XCTAssertNil(model.findHint)                                        // while busy, the progress label speaks
        XCTAssertFalse(model.canSearch)

        model.foundForTesting(address: "ADDR")
        XCTAssertEqual(model.findHint, "Enter the Bluetooth password.")     // password missing
        XCTAssertFalse(model.canConnect)

        model.password = "123"                                              // partial password is still missing
        XCTAssertEqual(model.findHint, "Enter the Bluetooth password.")
        XCTAssertFalse(model.canConnect)

        model.password = "000000"
        XCTAssertEqual(model.findHint, "Confirm this pump has no Bluetooth password.")  // sentinel not acknowledged
        XCTAssertFalse(model.canConnect)

        model.setNoPassword(true)
        XCTAssertNil(model.findHint)
        XCTAssertTrue(model.canConnect)

        model.setNoPassword(false)
        model.password = "654321"                                           // a real password needs no toggle
        XCTAssertNil(model.findHint)
        XCTAssertTrue(model.canConnect)
    }
}
