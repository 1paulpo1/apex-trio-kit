import XCTest
@testable import ApexCore

final class BolusDeliverySeamTests: XCTestCase {

    func testSilenceWithoutProgressIsUncertainAtTheOrderedDose() {
        let time = TestTime()
        let port = ScriptedCommandPort()
        port.answerForOpcode = { opcode in
            opcode == ApexProtocol.ControlOpcode.cancelBolus ? .accepted : .none
        }
        let delivery = ApexBolusDelivery(
            CollectingLog(), time, port,
            timing: ApexBolusTiming(firstProgressWaitMs: 100, pollMs: 10)
        )
        var uncertainAt: [Int] = []
        let sentAt = time.nowMs()

        let outcome = delivery.bolus(
            units: 1.0, durationMs: 60_000,
            onAccepted: { _ in XCTFail("silence is not acceptance") },
            onUncertain: { uncertainAt.append($0) },
            onProgress: { _ in XCTFail("nothing was reported") },
            onHeartbeat: { _ in }
        )

        XCTAssertEqual(uncertainAt, [sentAt])
        guard case let .uncertain(delivered) = outcome else { return XCTFail("expected uncertainty") }
        XCTAssertTrue(delivered.cancelled)
        XCTAssertFalse(delivered.completed)
        XCTAssertEqual(time.uptimeMs() - 1_000_000, 100)
        XCTAssertEqual(
            port.commands.map { $0.opcode },
            [ApexProtocol.ControlOpcode.bolus, ApexProtocol.ControlOpcode.cancelBolus]
        )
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
            onAccepted: { _ in },
            onUncertain: { _ in XCTFail("progress is acceptance") },
            onProgress: { _ in }, onHeartbeat: { _ in }
        )

        XCTAssertEqual(outcome, .delivered(.init(reportedUnits: 1.0, completed: true, frames: 1)))
        XCTAssertEqual(time.uptimeMs(), 1_000_000, "a completion frame ends the watch at once")
    }

    func testAStopRequestSendsTheCancelFromTheLoopAndEndsOnItsAcceptance() {
        let time = TestTime()
        let port = ScriptedCommandPort()
        port.answerForOpcode = { opcode in
            opcode == ApexProtocol.ControlOpcode.cancelBolus ? .accepted : .accepted
        }
        let delivery = ApexBolusDelivery(
            CollectingLog(), time, port,
            timing: ApexBolusTiming(firstProgressWaitMs: 100, pollMs: 10)
        )
        port.onSendOpcode = { opcode in
            if opcode == ApexProtocol.ControlOpcode.bolus { delivery.requestStop() }
        }

        let outcome = delivery.bolus(
            units: 1.0, durationMs: 60_000,
            onAccepted: { _ in }, onProgress: { _ in }, onHeartbeat: { _ in }
        )

        XCTAssertEqual(
            port.commands.map { $0.opcode },
            [ApexProtocol.ControlOpcode.bolus, ApexProtocol.ControlOpcode.cancelBolus]
        )
        guard case let .delivered(delivered) = outcome else { return XCTFail("expected a delivered bolus") }
        XCTAssertTrue(delivered.cancelled)
        XCTAssertTrue(delivered.cancelPressed)
        XCTAssertEqual(delivered.reportedUnits, 0)
        XCTAssertEqual(time.uptimeMs(), 1_000_000, "the cancel is the pump's answer, not a sleep")
    }

    func testACancelRefusedTwiceIsRetriedUntilAccepted() {
        let time = TestTime()
        let port = ScriptedCommandPort()
        var cancelAttempts = 0
        port.answerForOpcode = { opcode in
            guard opcode == ApexProtocol.ControlOpcode.cancelBolus else { return .accepted }
            cancelAttempts += 1
            return cancelAttempts < 3 ? .refused : .accepted
        }
        let delivery = ApexBolusDelivery(
            CollectingLog(), time, port,
            timing: ApexBolusTiming(firstProgressWaitMs: 100, pollMs: 10)
        )
        port.onSendOpcode = { opcode in
            if opcode == ApexProtocol.ControlOpcode.bolus { delivery.requestStop() }
        }

        let outcome = delivery.bolus(
            units: 1.0, durationMs: 60_000,
            onAccepted: { _ in }, onProgress: { _ in }, onHeartbeat: { _ in }
        )

        XCTAssertEqual(
            port.commands.map { $0.opcode },
            [
                ApexProtocol.ControlOpcode.bolus, ApexProtocol.ControlOpcode.cancelBolus,
                ApexProtocol.ControlOpcode.cancelBolus, ApexProtocol.ControlOpcode.cancelBolus,
            ]
        )
        guard case let .delivered(delivered) = outcome else { return XCTFail("expected a delivered bolus") }
        XCTAssertTrue(delivered.cancelled)
        XCTAssertTrue(delivered.cancelPressed)
    }

    func testAStopRequestBeforeTheBolusIsSentSendsNothing() {
        let time = TestTime()
        let port = ScriptedCommandPort()
        let delivery = ApexBolusDelivery(CollectingLog(), time, port)

        XCTAssertFalse(delivery.requestStop())
        let outcome = delivery.bolus(
            units: 1.0, durationMs: 60_000,
            onAccepted: { _ in XCTFail("nothing was accepted") }, onProgress: { _ in }, onHeartbeat: { _ in }
        )

        XCTAssertEqual(outcome, .cancelledBeforeSend)
        XCTAssertTrue(port.commands.isEmpty)
        XCTAssertEqual(time.uptimeMs(), 1_000_000)
    }

    func testAClearStopRequestDoesNotCancelTheNextBolus() {
        let time = TestTime()
        let port = ScriptedCommandPort()
        port.answer = .accepted
        let delivery = ApexBolusDelivery(CollectingLog(), time, port)

        XCTAssertFalse(delivery.requestStop())
        delivery.clearStopRequest()
        let outcome = delivery.bolus(
            units: 1.0, durationMs: 1,
            onAccepted: { _ in }, onProgress: { _ in }, onHeartbeat: { _ in }
        )

        XCTAssertNotEqual(outcome, .cancelledBeforeSend)
        XCTAssertEqual(port.commands.first?.opcode, ApexProtocol.ControlOpcode.bolus)
    }

    func testSlowPacedProgressExtendsTheWatchPastThePredictedEnd() {
        let time = TestTime()
        let port = ScriptedCommandPort()
        port.answer = .accepted
        let delivery = ApexBolusDelivery(
            CollectingLog(), time, port,
            timing: ApexBolusTiming(firstProgressWaitMs: 100, pollMs: 10)
        )
        func progress(_ steps: UInt16) -> ApexResponseFrame {
            ApexResponseFrame(pumpFrame(
                object: ApexProtocol.ObjectType.bolusProgress,
                payload: [UInt8(steps & 0xFF), UInt8(steps >> 8)]
            ))
        }
        // 0.1 U timed at normal duration (3_800 ms, predicted end +8_800); portions land slow:
        // +5_200 -> 0.025, +10_200 -> 0.05, +15_200 -> 0.075, +20_200 -> 0.1, then completion.
        time.schedule(atUptimeMs: 1_000_000 + 5_200) { delivery.onProgress(progress(1)) }
        time.schedule(atUptimeMs: 1_000_000 + 10_200) { delivery.onProgress(progress(2)) }
        time.schedule(atUptimeMs: 1_000_000 + 15_200) { delivery.onProgress(progress(3)) }
        time.schedule(atUptimeMs: 1_000_000 + 20_200) { delivery.onProgress(progress(4)) }
        let done = ApexResponseFrame(pumpFrame(
            object: ApexProtocol.ObjectType.bolusCompleted, payload: [4, 0]
        ))
        time.schedule(atUptimeMs: 1_000_000 + 20_700) { delivery.onCompleted(done) }

        let outcome = delivery.bolus(
            units: 0.1, durationMs: BolusTiming.durationMs(units: 0.1, slowSpeed: false),
            onAccepted: { _ in }, onProgress: { _ in }, onHeartbeat: { _ in }
        )

        guard case let .delivered(delivered) = outcome else { return XCTFail("expected a delivered bolus") }
        XCTAssertTrue(delivered.completed)
        XCTAssertEqual(delivered.reportedUnits, 0.1, accuracy: 1e-9)
        XCTAssertGreaterThan(time.uptimeMs(), 1_000_000 + 8_800) // followed past the predicted end
    }

    func testProgressThatStopsAdvancingStillEndsTheWatch() {
        let time = TestTime()
        let port = ScriptedCommandPort()
        port.answer = .accepted
        let delivery = ApexBolusDelivery(
            CollectingLog(), time, port,
            timing: ApexBolusTiming(firstProgressWaitMs: 100, pollMs: 10)
        )
        func progress(_ steps: UInt16) -> ApexResponseFrame {
            ApexResponseFrame(pumpFrame(
                object: ApexProtocol.ObjectType.bolusProgress,
                payload: [UInt8(steps & 0xFF), UInt8(steps >> 8)]
            ))
        }
        // Only the first portion ever arrives (+5_200 -> 0.025): the watch must end at the extended
        // deadline (last advance + 5_000 + 5_000), incomplete, no hang.
        time.schedule(atUptimeMs: 1_000_000 + 5_200) { delivery.onProgress(progress(1)) }

        let outcome = delivery.bolus(
            units: 0.1, durationMs: BolusTiming.durationMs(units: 0.1, slowSpeed: false),
            onAccepted: { _ in }, onProgress: { _ in }, onHeartbeat: { _ in }
        )

        guard case let .delivered(delivered) = outcome else { return XCTFail("expected a delivered bolus") }
        XCTAssertFalse(delivered.completed)
        XCTAssertEqual(delivered.reportedUnits, 0.025, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(time.uptimeMs(), 1_000_000 + 15_200)
        XCTAssertLessThanOrEqual(time.uptimeMs(), 1_000_000 + 15_200 + 1_000)
    }

    func testADuplicateProgressFrameDoesNotExtendTheWatch() {
        let time = TestTime()
        let port = ScriptedCommandPort()
        port.answer = .accepted
        let delivery = ApexBolusDelivery(
            CollectingLog(), time, port,
            timing: ApexBolusTiming(firstProgressWaitMs: 100, pollMs: 10)
        )
        func progress(_ steps: UInt16) -> ApexResponseFrame {
            ApexResponseFrame(pumpFrame(
                object: ApexProtocol.ObjectType.bolusProgress,
                payload: [UInt8(steps & 0xFF), UInt8(steps >> 8)]
            ))
        }
        // The first advance (+5_200 -> 0.025) extends the watch; the same 0.025 reported again
        // (+10_200) is no advance, so it must not push the deadline a second time: the watch ends
        // at the single-advance bound (+15_200), incomplete, no hang.
        time.schedule(atUptimeMs: 1_000_000 + 5_200) { delivery.onProgress(progress(1)) }
        time.schedule(atUptimeMs: 1_000_000 + 10_200) { delivery.onProgress(progress(1)) }

        let outcome = delivery.bolus(
            units: 0.1, durationMs: BolusTiming.durationMs(units: 0.1, slowSpeed: false),
            onAccepted: { _ in }, onProgress: { _ in }, onHeartbeat: { _ in }
        )

        guard case let .delivered(delivered) = outcome else { return XCTFail("expected a delivered bolus") }
        XCTAssertFalse(delivered.completed)
        XCTAssertEqual(delivered.reportedUnits, 0.025, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(time.uptimeMs(), 1_000_000 + 15_200)
        XCTAssertLessThanOrEqual(time.uptimeMs(), 1_000_000 + 15_200 + 1_000)
    }

    func testAStallAfterTwoAdvancesEndsTheWatchAtTheLastAdvance() {
        let time = TestTime()
        let port = ScriptedCommandPort()
        port.answer = .accepted
        let delivery = ApexBolusDelivery(
            CollectingLog(), time, port,
            timing: ApexBolusTiming(firstProgressWaitMs: 100, pollMs: 10)
        )
        func progress(_ steps: UInt16) -> ApexResponseFrame {
            ApexResponseFrame(pumpFrame(
                object: ApexProtocol.ObjectType.bolusProgress,
                payload: [UInt8(steps & 0xFF), UInt8(steps >> 8)]
            ))
        }
        // Two advances (+5_200 -> 0.025, +10_200 -> 0.05) each extend the watch; the last one
        // sets the deadline at +20_200. Nothing more arrives: the watch ends there, incomplete.
        time.schedule(atUptimeMs: 1_000_000 + 5_200) { delivery.onProgress(progress(1)) }
        time.schedule(atUptimeMs: 1_000_000 + 10_200) { delivery.onProgress(progress(2)) }

        let outcome = delivery.bolus(
            units: 0.1, durationMs: BolusTiming.durationMs(units: 0.1, slowSpeed: false),
            onAccepted: { _ in }, onProgress: { _ in }, onHeartbeat: { _ in }
        )

        guard case let .delivered(delivered) = outcome else { return XCTFail("expected a delivered bolus") }
        XCTAssertFalse(delivered.completed)
        XCTAssertEqual(delivered.reportedUnits, 0.05, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(time.uptimeMs(), 1_000_000 + 20_200)
        XCTAssertLessThanOrEqual(time.uptimeMs(), 1_000_000 + 20_200 + 1_000)
    }
}
