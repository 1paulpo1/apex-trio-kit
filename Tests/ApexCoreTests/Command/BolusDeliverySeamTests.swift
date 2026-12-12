import XCTest
@testable import ApexCore

final class BolusDeliverySeamTests: XCTestCase {

    func testSilenceWithoutProgressUsesTheInjectedWaitAndIsNotSent() {
        let time = TestTime()
        let port = ScriptedCommandPort()
        port.answer = .none
        let delivery = ApexBolusDelivery(
            CollectingLog(), time, port,
            timing: ApexBolusTiming(firstProgressWaitMs: 100, pollMs: 10)
        )

        let outcome = delivery.bolus(
            units: 1.0, durationMs: 60_000,
            onAccepted: { _ in }, onProgress: { _ in }, onHeartbeat: { _ in }
        )

        XCTAssertEqual(outcome, .notSent)
        XCTAssertEqual(time.uptimeMs() - 1_000_000, 100, "the loop must use the injected wait, not five seconds")
        XCTAssertEqual(port.commands.map { $0.opcode }, [ApexProtocol.ControlOpcode.bolus])
    }

    func testProgressInsideTheSilenceWindowIsFollowedAsAccepted() {
        let time = TestTime()
        let port = ScriptedCommandPort()
        port.answer = .none
        let delivery = ApexBolusDelivery(
            CollectingLog(), time, port,
            timing: ApexBolusTiming(firstProgressWaitMs: 100, pollMs: 10)
        )
        // 40 raw steps at 0.025 U each: 1.0 U delivered and completed.
        let frame = ApexResponseFrame(pumpFrame(object: ApexProtocol.ObjectType.bolusProgress, payload: [40, 0]))
        port.onSend = {
            delivery.onProgress(frame)
            delivery.onCompleted(frame)
        }

        let outcome = delivery.bolus(
            units: 1.0, durationMs: 60_000,
            onAccepted: { _ in }, onProgress: { _ in }, onHeartbeat: { _ in }
        )

        XCTAssertEqual(outcome, .delivered(.init(reportedUnits: 1.0, completed: true, frames: 1)))
        XCTAssertEqual(time.uptimeMs(), 1_000_000, "a completion frame ends the watch at once")
    }
}
