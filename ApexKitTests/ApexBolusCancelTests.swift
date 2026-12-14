@testable import ApexCore
import Foundation
import LoopKit
import XCTest
@testable import ApexKit

/// What a pairing's `done` answered, kept off the test case: `done` arrives on the main
/// queue while the test waits for it.
private final class PairingOutcome {
    var calls = 0
    var message: String?
}

/// What the hook captured, kept off the test case so the hook stored on the driver does not
/// retain the manager (and the test) in a cycle.
private final class CancelWindow {
    var wrappedCompletion: ((BolusCommand.Result) -> Void)?
    var cancelWasActiveInWindow = true
    var cancelResults: [PumpManagerResult<DoseEntry?>] = []
    var startedError: PumpManagerError?
    var startedAnswered = false
}

final class ApexBolusCancelTests: XCTestCase {

    /// Regression: a cancel issued after `enactBolus` set the phase to `.initiating` but
    /// before `deliverBolus` set its running flag must still be forwarded to the delivery
    /// layer once the flag is set, not silently dropped while the full bolus runs.
    func testACancelIssuedWhileInitiatingIsForwardedOnceTheDriverFlagIsSet() {
        var state = ApexManagerState()
        state.serialNumber = "12345678"
        let manager = ApexPumpManager(state: state)
        // Onboarded after init, so the driver is not started against a real link in the test.
        manager.settings.update { $0.onboarded = true }

        let window = CancelWindow()
        manager.driver.deliverBolusHook = { [weak manager] complete in
            window.wrappedCompletion = complete
            guard let manager else { return }
            // Inside the window: the phase is already `.initiating`, the driver's running
            // flag is not set yet, so this cancel cannot be forwarded by `cancelBolus` itself.
            window.cancelWasActiveInWindow = manager.driver.bolusCommandActive
            manager.cancelBolus { result in window.cancelResults.append(result) }
        }
        defer { manager.driver.deliverBolusHook = nil }

        manager.enactBolus(units: 1.0, activationType: .manualNoRecommendation) { error in
            window.startedAnswered = true
            window.startedError = error
        }

        XCTAssertFalse(window.cancelWasActiveInWindow, "the hook must run before the driver flag is set")
        XCTAssertTrue(manager.driver.bolusCommandActive)
        XCTAssertTrue(window.cancelResults.isEmpty, "the cancel stays deferred until the bolus ends")
        XCTAssertFalse(window.startedAnswered)

        // The forwarded stop request reached the delivery layer: a bolus attempted now is
        // cancelled before anything is sent. Without the re-check in `enactBolus` the stop
        // was dropped in the window and this bolus would be sent.
        let outcome = manager.driver.bolusDelivery.bolus(
            units: 1.0, durationMs: 1,
            onAccepted: { _ in XCTFail("nothing was accepted") }, onProgress: { _ in }, onHeartbeat: { _ in }
        )
        XCTAssertEqual(outcome, .cancelledBeforeSend)

        // The driver finishes as it would for a bolus cancelled before it was sent: the
        // pending cancel is confirmed with nothing delivered, and the bolus command is
        // answered with the cancellation.
        window.wrappedCompletion?(BolusCommand.Result(
            success: false, enacted: false, deliveredUnits: 0, failure: .bolusCancelled,
            cancelPressed: true, cancelAccepted: true
        ))

        XCTAssertEqual(window.cancelResults.count, 1)
        if case .success = window.cancelResults.first {
            // Confirmed: nothing was enacted, so this success is not a false confirmation
            // over a full bolus.
        } else {
            XCTFail("expected the pending cancel to succeed, got \(String(describing: window.cancelResults.first))")
        }
        XCTAssertTrue(window.startedAnswered)
        XCTAssertNotNil(window.startedError)
        manager.lock.lock()
        let phase = manager.bolusPhase
        manager.lock.unlock()
        if case .none = phase {} else { XCTFail("the bolus phase must be settled") }
    }

    func testCancellingPairingRollsBackAndAnswersOnce() {
        var state = ApexManagerState()
        state.serialNumber = "87654321"
        let passwords = ApexMemoryPasswordStore()
        let manager = ApexPumpManager(state: state, passwords: passwords)
        manager.settings.btPassword = "111111"

        var doneCount = 0
        var doneMessage: String?
        manager.pair(address: "NEW-ADDR", serial: "12345678", password: "654321", insulin: nil) { failure in
            doneCount += 1
            doneMessage = failure
        }
        manager.cancelPairing()
        manager.cancelPairing()

        XCTAssertEqual(doneCount, 1)
        XCTAssertEqual(doneMessage, "Pairing was cancelled.")
        XCTAssertEqual(manager.settings.state.serialNumber, "87654321")
        XCTAssertEqual(manager.settings.state.pumpAddress, "")
        XCTAssertEqual(manager.settings.btPassword, "111111")
        XCTAssertFalse(manager.settings.state.onboarded)
        XCTAssertNil(passwords.password(forSerial: "12345678", alternate: false))
    }

    func testStartingANewPairingCancelsThePreviousAttemptExactlyOnce() {
        var state = ApexManagerState()
        state.serialNumber = "87654321"
        let passwords = ApexMemoryPasswordStore()
        let manager = ApexPumpManager(state: state, passwords: passwords)
        manager.settings.btPassword = "111111"

        var doneACount = 0
        var doneAMessage: String?
        var doneBCount = 0
        var doneBMessage: String?

        // Pair A never answers in the test environment.
        manager.pair(address: "A-ADDR", serial: "11112222", password: "222222", insulin: nil) { failure in
            doneACount += 1
            doneAMessage = failure
        }
        XCTAssertEqual(manager.settings.state.serialNumber, "11112222")
        XCTAssertEqual(manager.settings.btPassword, "222222")

        // Starting pair B settles A at once: answered once, cancelled, and rolled back before
        // B's snapshot is taken, so B's attempt is what the settings now show.
        manager.pair(address: "B-ADDR", serial: "33334444", password: "444444", insulin: nil) { failure in
            doneBCount += 1
            doneBMessage = failure
        }
        XCTAssertEqual(doneACount, 1)
        XCTAssertEqual(doneAMessage, "Pairing was cancelled.")
        XCTAssertEqual(manager.settings.state.serialNumber, "33334444")
        XCTAssertEqual(manager.settings.state.pumpAddress, "B-ADDR")
        XCTAssertEqual(manager.settings.btPassword, "444444")
        XCTAssertNil(passwords.password(forSerial: "11112222", alternate: false))

        // Cancelling B answers it once and puts the original snapshot back.
        manager.cancelPairing()
        manager.cancelPairing()
        XCTAssertEqual(doneBCount, 1)
        XCTAssertEqual(doneBMessage, "Pairing was cancelled.")
        XCTAssertEqual(doneACount, 1)
        XCTAssertEqual(manager.settings.state.serialNumber, "87654321")
        XCTAssertEqual(manager.settings.state.pumpAddress, "")
        XCTAssertEqual(manager.settings.btPassword, "111111")
        XCTAssertFalse(manager.settings.state.onboarded)
        XCTAssertNil(passwords.password(forSerial: "33334444", alternate: false))
    }

    /// A manager with a pump already paired, as the pairing tests' pre-pair snapshot: serial
    /// `87654321` at `OLD-ADDR`, passwords `111111`/`222222`, not onboarded.
    private func pairingManager() -> (manager: ApexPumpManager, passwords: ApexMemoryPasswordStore) {
        var state = ApexManagerState()
        state.serialNumber = "87654321"
        state.pumpAddress = "OLD-ADDR"
        let passwords = ApexMemoryPasswordStore()
        let manager = ApexPumpManager(state: state, passwords: passwords)
        manager.settings.btPassword = "111111"
        manager.settings.btPasswordAlternate = "222222"
        return (manager, passwords)
    }

    /// The pre-pair snapshot after a failed pairing, no attempted password left behind, and the
    /// attempted serial's store bucket forgotten: seeded contents purged and tombstoned.
    private func assertPairingRolledBack(
        _ manager: ApexPumpManager, passwords: ApexMemoryPasswordStore, attemptedSerial: String
    ) {
        XCTAssertEqual(manager.settings.state.serialNumber, "87654321")
        XCTAssertEqual(manager.settings.state.pumpAddress, "OLD-ADDR")
        XCTAssertEqual(manager.settings.btPassword, "111111")
        XCTAssertEqual(manager.settings.btPasswordAlternate, "222222")
        XCTAssertFalse(manager.settings.state.onboarded)
        XCTAssertNil(passwords.password(forSerial: attemptedSerial, alternate: false))
        XCTAssertNil(passwords.password(forSerial: attemptedSerial, alternate: true))
        XCTAssertEqual(passwords.password(forSerial: "87654321", alternate: false), "111111")

        XCTAssertNil(manager.store.state(attemptedSerial, "k"))
        XCTAssertTrue(manager.store.cells(attemptedSerial).isEmpty)
        // Forgotten, not merely purged: a fresh write for the serial is dropped.
        manager.store.putState(attemptedSerial, "k", "fresh")
        XCTAssertNil(manager.store.state(attemptedSerial, "k"))
    }

    @MainActor
    func testPairingAnsweredCommitsSerialPasswordOnboardingAndPurgesTheStore() {
        let (manager, passwords) = pairingManager()
        let attemptedSerial = "13572468"
        // Stale contents under the attempted serial, as a pump paired long ago left behind:
        // a successful pairing activates the serial, which purges them.
        manager.store.activatePump(attemptedSerial)
        manager.store.putState(attemptedSerial, "k", "stale")
        _ = manager.store.putCell(attemptedSerial, BolusCell(seq: 7))
        XCTAssertEqual(manager.store.state(attemptedSerial, "k"), "stale")
        XCTAssertEqual(manager.store.cells(attemptedSerial).count, 1)

        manager.driver.pairHook = { complete in complete(true, false) }
        defer { manager.driver.pairHook = nil }

        let outcome = PairingOutcome()
        let doneFired = expectation(description: "pairing done")
        manager.pair(address: "NEW-ADDR", serial: attemptedSerial, password: "654321", insulin: nil) { failure in
            outcome.calls += 1
            outcome.message = failure
            doneFired.fulfill()
        }
        waitForExpectations(timeout: 5)

        XCTAssertEqual(outcome.calls, 1)
        XCTAssertNil(outcome.message)
        XCTAssertTrue(manager.settings.state.onboarded)
        XCTAssertEqual(manager.settings.state.serialNumber, attemptedSerial)
        XCTAssertEqual(manager.settings.state.pumpAddress, "NEW-ADDR")
        XCTAssertEqual(manager.settings.btPassword, "654321")
        XCTAssertEqual(passwords.password(forSerial: attemptedSerial, alternate: false), "654321")

        XCTAssertNil(manager.store.state(attemptedSerial, "k"))
        XCTAssertTrue(manager.store.cells(attemptedSerial).isEmpty)
        // Activated, not forgotten: the serial takes writes again.
        manager.store.putState(attemptedSerial, "k", "fresh")
        XCTAssertEqual(manager.store.state(attemptedSerial, "k"), "fresh")
    }

    @MainActor
    func testPairingRefusedByThePumpRollsBackAndDropsTheAttemptedPassword() {
        let (manager, passwords) = pairingManager()
        let attemptedSerial = "10293847"
        // Stale contents under the attempted serial: rollback must forget the bucket.
        manager.store.activatePump(attemptedSerial)
        manager.store.putState(attemptedSerial, "k", "stale")
        _ = manager.store.putCell(attemptedSerial, BolusCell(seq: 7))
        XCTAssertEqual(manager.store.state(attemptedSerial, "k"), "stale")
        XCTAssertEqual(manager.store.cells(attemptedSerial).count, 1)

        manager.driver.pairHook = { complete in complete(false, true) }
        defer { manager.driver.pairHook = nil }

        let outcome = PairingOutcome()
        let doneFired = expectation(description: "pairing done")
        manager.pair(address: "NEW-ADDR", serial: attemptedSerial, password: "654321", insulin: nil) { failure in
            outcome.calls += 1
            outcome.message = failure
            doneFired.fulfill()
        }
        waitForExpectations(timeout: 5)

        XCTAssertEqual(outcome.calls, 1)
        XCTAssertEqual(outcome.message, "The pump refused the password.")
        assertPairingRolledBack(manager, passwords: passwords, attemptedSerial: attemptedSerial)
    }

    @MainActor
    func testPairingUnansweredByThePumpRollsBackAndDropsTheAttemptedPassword() {
        let (manager, passwords) = pairingManager()
        let attemptedSerial = "57483920"
        // Stale contents under the attempted serial: rollback must forget the bucket.
        manager.store.activatePump(attemptedSerial)
        manager.store.putState(attemptedSerial, "k", "stale")
        _ = manager.store.putCell(attemptedSerial, BolusCell(seq: 7))
        XCTAssertEqual(manager.store.state(attemptedSerial, "k"), "stale")
        XCTAssertEqual(manager.store.cells(attemptedSerial).count, 1)

        manager.driver.pairHook = { complete in complete(false, false) }
        defer { manager.driver.pairHook = nil }

        let outcome = PairingOutcome()
        let doneFired = expectation(description: "pairing done")
        manager.pair(address: "NEW-ADDR", serial: attemptedSerial, password: "654321", insulin: nil) { failure in
            outcome.calls += 1
            outcome.message = failure
            doneFired.fulfill()
        }
        waitForExpectations(timeout: 5)

        XCTAssertEqual(outcome.calls, 1)
        XCTAssertEqual(
            outcome.message,
            "The pump did not answer. Check the serial number and keep the pump near the phone."
        )
        assertPairingRolledBack(manager, passwords: passwords, attemptedSerial: attemptedSerial)
    }
}
