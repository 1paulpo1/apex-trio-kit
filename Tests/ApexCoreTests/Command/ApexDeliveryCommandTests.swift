import XCTest
@testable import ApexCore

final class ApexDeliveryCommandTests: XCTestCase {

    func testSuspendCancelsATemporaryBasalThenStopsAndConfirms() {
        let fake = DeliveryFake(deliveryStatus(tbrActive: true))
        fake.onSend = { stopped in
            if stopped { fake.status = deliveryStatus(suspended: true) }
        }
        let outcome = makeCommand(fake).suspend("12345678")
        XCTAssertNil(outcome.failure)
        XCTAssertTrue(outcome.suspended)
        XCTAssertTrue(outcome.enacted)
        XCTAssertEqual(fake.cancels, 1)
        XCTAssertEqual(fake.sent, [true])
    }

    func testResumeStartsAndConfirms() {
        let fake = DeliveryFake(deliveryStatus(suspended: true))
        fake.onSend = { stopped in
            if !stopped { fake.status = deliveryStatus() }
        }
        let outcome = makeCommand(fake).resume("12345678")
        XCTAssertNil(outcome.failure)
        XCTAssertFalse(outcome.suspended)
        XCTAssertTrue(outcome.enacted)
        XCTAssertEqual(fake.cancels, 0)
        XCTAssertEqual(fake.sent, [false])
    }

    func testARefusedStopIsReportedAndNotConfirmed() {
        let fake = DeliveryFake(deliveryStatus())
        fake.answer = .refused
        let outcome = makeCommand(fake).suspend("12345678")
        XCTAssertEqual(outcome.failure, .refusedByPump)
        XCTAssertFalse(outcome.enacted)
        XCTAssertEqual(fake.sent, [true])
    }

    func testAStopTheStatusDoesNotShowIsNotReportedAsDone() {
        let fake = DeliveryFake(deliveryStatus())
        fake.answer = .accepted
        let outcome = makeCommand(fake).suspend("12345678")
        XCTAssertEqual(outcome.failure, .deliveryNotConfirmed)
        XCTAssertFalse(outcome.enacted)
        XCTAssertEqual(fake.sent, [true])
    }

    func testAlreadyStoppedSendsNothing() {
        let fake = DeliveryFake(deliveryStatus(suspended: true))
        let outcome = makeCommand(fake).suspend("12345678")
        XCTAssertNil(outcome.failure)
        XCTAssertTrue(outcome.suspended)
        XCTAssertFalse(outcome.enacted)
        XCTAssertTrue(fake.sent.isEmpty)
        XCTAssertEqual(fake.cancels, 0)
    }

    func testALockedPumpSendsNothing() {
        let fake = DeliveryFake(deliveryStatus(locked: true))
        let outcome = makeCommand(fake).suspend("12345678")
        XCTAssertEqual(outcome.failure, .pumpLocked)
        XCTAssertTrue(fake.sent.isEmpty)
    }
}

private final class DeliveryFake {

    var status: ApexStatusV1
    var answer: ApexAnswer = .accepted
    private(set) var reads = 0
    private(set) var sent: [Bool] = []
    private(set) var cancels = 0
    var onSend: ((Bool) -> Void)?

    init(_ status: ApexStatusV1) {
        self.status = status
    }

    func readStatus() -> ApexPumpState.StatusCard {
        reads += 1
        return ApexPumpState.StatusCard(status: status, raw: [], readAtMs: 1_000, settings: nil)
    }

    func sendDelivery(stopped: Bool) -> ApexAnswer {
        sent.append(stopped)
        if answer == .accepted { onSend?(stopped) }
        return answer
    }

    func cancelTemporaryBasal(_ serial: String) -> TbrCommand.Outcome {
        cancels += 1
        return TbrCommand.Outcome(failure: nil)
    }
}

private func makeCommand(
    _ fake: DeliveryFake,
    unsupported: Bool = false
) -> ApexDeliveryCommand {
    let time = TestTime()
    let log = CollectingLog()
    let trace = ApexTrace(log, TestPreferences(), time)
    return ApexDeliveryCommand(
        log,
        time,
        trace,
        readStatus: { fake.readStatus() },
        unsupported: { unsupported },
        cancelTemporaryBasal: { fake.cancelTemporaryBasal($0) },
        sendDelivery: { fake.sendDelivery(stopped: $0) }
    )
}
