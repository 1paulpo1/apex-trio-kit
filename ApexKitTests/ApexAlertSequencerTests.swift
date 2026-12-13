import Foundation
import LoopKit
import XCTest
@testable import ApexKit

final class ApexAlertSequencerTests: XCTestCase {

    private func alert(_ identifier: LoopKit.Alert.Identifier) -> LoopKit.Alert {
        let content = LoopKit.Alert.Content(title: "Apex test", body: "body", acknowledgeActionButtonLabel: "OK")
        return LoopKit.Alert(
            identifier: identifier, foregroundContent: content, backgroundContent: content,
            trigger: .immediate, interruptionLevel: .critical
        )
    }

    @MainActor
    private func deliverExpectation(recorder: RecordingPumpManagerDelegate, count: Int) -> XCTestExpectation {
        let delivered = expectation(description: "\(count) alerts delivered")
        recorder.onAlert = { [weak recorder] in
            guard let recorder, recorder.recordedKinds.count == count else { return }
            delivered.fulfill()
        }
        return delivered
    }

    /// Let anything already dispatched to the main queue run its course, briefly: a delivery that
    /// (wrongly) does not wait its turn lands inside this window.
    private func pumpMainQueue(for seconds: TimeInterval = 0.3) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    @MainActor
    func testRetractSubmittedWhileIssueIsSuspendedWaitsForIssueToComplete() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        let recorder = RecordingPumpManagerDelegate()
        let gate = AlertIssueGate()
        recorder.issueGate = gate
        manager.pumpManagerDelegate = recorder
        let identifier = ApexAlerts.identifier("pumpAlarm-11")

        let entered = expectation(description: "issue suspended at the gate")
        gate.onEnter = { entered.fulfill() }
        manager.alerts.issue?(alert(identifier))
        waitForExpectations(timeout: 5)
        XCTAssertTrue(recorder.recordedKinds.isEmpty, "the suspended issue is not recorded yet")

        _ = deliverExpectation(recorder: recorder, count: 2)
        manager.alerts.retract?(identifier)
        pumpMainQueue()
        XCTAssertTrue(
            recorder.recordedKinds.isEmpty,
            "the retract must not be delivered while the issue ahead of it is still completing"
        )

        gate.open()
        waitForExpectations(timeout: 5)
        XCTAssertEqual(recorder.recordedKinds, [.issue, .retract])
        XCTAssertEqual(recorder.recordedAlerts.map(\.identifier), [identifier, identifier])
    }

    @MainActor
    func testSecondAlertIsCapturedFromTheDelegateAtItsTurnNotAtSubmission() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        let first = RecordingPumpManagerDelegate()
        let second = RecordingPumpManagerDelegate()
        let gate = AlertIssueGate()
        first.issueGate = gate
        manager.pumpManagerDelegate = first
        let firstIdentifier = ApexAlerts.identifier("pumpAlarm-12")
        let secondIdentifier = ApexAlerts.identifier("pumpAlarm-13")

        let entered = expectation(description: "first issue suspended at the gate")
        gate.onEnter = { entered.fulfill() }
        manager.alerts.issue?(alert(firstIdentifier))
        waitForExpectations(timeout: 5)

        let bothDelivered = expectation(description: "both alerts delivered")
        let checkDelivered = {
            if first.recordedAlerts.count + second.recordedAlerts.count == 2 {
                bothDelivered.fulfill()
            }
        }
        first.onAlert = checkDelivered
        second.onAlert = checkDelivered

        // Submitted while the first issue is completing: its delegate is taken only at its turn,
        // after the swap below and after the gate opens.
        manager.alerts.retract?(secondIdentifier)
        pumpMainQueue()
        manager.pumpManagerDelegate = second
        gate.open()

        waitForExpectations(timeout: 5)
        XCTAssertEqual(first.recordedKinds, [.issue])
        XCTAssertEqual(first.recordedAlerts.map(\.identifier), [firstIdentifier])
        XCTAssertEqual(second.recordedKinds, [.retract])
        XCTAssertEqual(second.recordedAlerts.map(\.identifier), [secondIdentifier])
    }

    @MainActor
    func testIssueRetractLandInSubmissionOrder() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        let recorder = RecordingPumpManagerDelegate()
        manager.pumpManagerDelegate = recorder
        let identifier = ApexAlerts.identifier("pumpAlarm-7")
        _ = deliverExpectation(recorder: recorder, count: 2)

        // Submitted sequentially on the test thread, so submission order is issue, then retract.
        manager.alerts.issue?(alert(identifier))
        manager.alerts.retract?(identifier)

        waitForExpectations(timeout: 5)
        XCTAssertEqual(recorder.recordedKinds, [.issue, .retract])
        XCTAssertEqual(recorder.recordedAlerts.map(\.identifier), [identifier, identifier])
    }

    @MainActor
    func testForgetDropsPendingIssuesButDeliversPendingRetracts() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        let recorder = RecordingPumpManagerDelegate()
        manager.pumpManagerDelegate = recorder
        let before = ApexAlerts.identifier("pumpAlarm-9")
        let after = ApexAlerts.identifier("pumpAlarm-10")
        _ = deliverExpectation(recorder: recorder, count: 2)

        // `forgetPump` sets the forgotten flag synchronously in teardown, so the issue submitted
        // just before it — still pending — drops too, as does one submitted after; retracts are
        // exempt and still deliver, in submission order.
        manager.alerts.issue?(alert(before))
        manager.forgetPump()
        manager.alerts.issue?(alert(after))
        manager.alerts.retract?(after)
        manager.alerts.retract?(before)

        waitForExpectations(timeout: 5)
        XCTAssertEqual(recorder.recordedKinds, [.retract, .retract])
        XCTAssertEqual(recorder.recordedAlerts.map(\.identifier), [after, before])
    }
}
