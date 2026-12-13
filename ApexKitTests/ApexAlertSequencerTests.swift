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
