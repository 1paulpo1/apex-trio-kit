import XCTest
@testable import ApexCore

final class RoundingTests: XCTestCase {

    func testNaNInfinityAndOverflowHaveNoWholeNumber() {
        XCTAssertNil(Rounding.nearest(.nan))
        XCTAssertNil(Rounding.nearest(.infinity))
        XCTAssertNil(Rounding.nearest(-.infinity))
        XCTAssertNil(Rounding.nearest(1e300))
        XCTAssertNil(Rounding.nearest(-1e300))
    }

    func testTheNearestWholeNumberIsUnchanged() {
        XCTAssertEqual(Rounding.nearest(45.99999999999999), 46)
        XCTAssertEqual(Rounding.nearest(-1.0), -1)
    }

    func testTheProtocolStepRefusesWhatCannotBeCarried() throws {
        XCTAssertNil(ApexProtocol.checkedOnStep(.nan))
        XCTAssertNil(ApexProtocol.checkedOnStep(.infinity))
        XCTAssertNil(ApexProtocol.checkedOnStep(ApexProtocol.maximumBolusUnits + ApexProtocol.doseScale))
        XCTAssertEqual(try XCTUnwrap(ApexProtocol.checkedOnStep(1.15)), 1.15, accuracy: 1e-12)
        XCTAssertEqual(ApexProtocol.onStep(.nan), 0)
        XCTAssertEqual(ApexProtocol.onStep(-1.0), 0)
        XCTAssertEqual(ApexProtocol.onStep(ApexProtocol.maximumBolusUnits + ApexProtocol.doseScale), 0)
    }
}

final class BolusTimingTests: XCTestCase {

    func testThePortionGoesByTheDose() {
        XCTAssertEqual(BolusTiming.portions(0.1), 4)
        XCTAssertEqual(BolusTiming.portions(0.9), 36)
        XCTAssertEqual(BolusTiming.portions(1.0), 20)
        XCTAssertEqual(BolusTiming.portions(2.5), 50)
        XCTAssertEqual(BolusTiming.portions(7.5), 150)
        XCTAssertEqual(BolusTiming.portions(10.0), 150)
        XCTAssertEqual(BolusTiming.portions(15.0), 150)
        XCTAssertEqual(BolusTiming.portions(20.0), 200)
    }

    func testTheLastPortionAtZeroPointEightSecondsAndASecondForEachOneAfterTheFirst() {
        XCTAssertEqual(BolusTiming.durationMs(units: 0.1, slowSpeed: false), 3_800)
        XCTAssertEqual(BolusTiming.durationMs(units: 0.5, slowSpeed: false), 19_800)
        XCTAssertEqual(BolusTiming.durationMs(units: 1.0, slowSpeed: false), 19_800)
        XCTAssertEqual(BolusTiming.durationMs(units: 0.9, slowSpeed: false), 35_800)
    }

    func testTheSlowSpeedTheFirstPortionAtFivePointTwoSecondsThenOneEveryFiveSeconds() {
        XCTAssertEqual(BolusTiming.durationMs(units: 1.0, slowSpeed: true), 100_200)
    }

    func testANonFiniteOrEmptyDoseHasNoDuration() {
        XCTAssertEqual(BolusTiming.portions(.nan), 0)
        XCTAssertEqual(BolusTiming.portions(.infinity), 0)
        XCTAssertEqual(BolusTiming.durationMs(units: .nan, slowSpeed: true), 0)
        XCTAssertEqual(BolusTiming.durationMs(units: .infinity, slowSpeed: false), 0)
        XCTAssertEqual(BolusTiming.durationMs(units: 0, slowSpeed: true), 0)
    }
}

final class ApexBtPasswordTests: XCTestCase {

    func testTheChangePayloadIsTheDigitsOfThePasswordPlus65536() throws {
        XCTAssertEqual(try ApexBtPassword.changePayload(487_613), [5, 5, 3, 1, 4, 9])
    }

    func testAPasswordTheCommandCannotCarryIsRefusedRatherThanCut() {
        XCTAssertEqual(ApexBtPassword.maxSettable, 934_463)
        XCTAssertTrue(ApexBtPassword.isSettable(934_463))
        XCTAssertFalse(ApexBtPassword.isSettable(934_464))
        XCTAssertFalse(ApexBtPassword.isSettable(0))
        XCTAssertThrowsError(try ApexBtPassword.changePayload(934_464))
    }

    func testARandomPasswordIsAlwaysOneTheCommandCanCarry() {
        for _ in 0..<10_000 { XCTAssertTrue(ApexBtPassword.isSettable(ApexBtPassword.random())) }
    }

    func testAChangeLeavesTwoPossiblePasswordsTheValueAskedForFirst() {
        XCTAssertEqual(ApexBtPassword.candidatesFor(123_456), ["123456", "188992"])
        XCTAssertEqual(ApexBtPassword.candidatesFor(ApexBtPassword.maxSettable).last, "999999")
    }

    func testAPasswordIsShownTheWayThePumpShowsIt() {
        XCTAssertEqual(ApexBtPassword.format(123), "000123")
    }

    func testThePasswordIsPresentedTwiceOver() throws {
        XCTAssertEqual(try ApexBtPassword.authValue("123456"), Array("123456123456".utf8))
        XCTAssertThrowsError(try ApexBtPassword.authValue("12345"))
        XCTAssertFalse(ApexBtPassword.isValid("12345X"))
    }
}

final class ApexExchangeRulesTests: XCTestCase {

    private let beat = ApexConst.heartbeatPeriodDefault * 60_000
    private let last = 1_000_000
    private let allAsks: [ApexExchange.Ask] = [.answered, .silent, .broken, .unsound, .underHeartbeat, .linkLost]

    private func clearUntil(_ lastMs: Int, _ nowMs: Int, _ periodMs: Int) -> Int? {
        ExchangeTiming.heartbeatClearUntil(lastMs: lastMs, nowMs: nowMs, periodMs: periodMs)
    }

    func testNoRequestWaitsBeforeAHeartbeatWasSeenNorFarFromTheNextOne() {
        XCTAssertNil(clearUntil(0, last, beat))
        XCTAssertNil(clearUntil(last, last + 60_000, beat))
        XCTAssertNil(clearUntil(last, last + beat - 1_501, beat))
    }

    func testARequestJustBeforeTheHeartbeatIsDueWaitsUntilShortlyAfterIt() {
        XCTAssertEqual(clearUntil(last, last + beat - 1_500, beat), last + beat + 700)
        XCTAssertEqual(clearUntil(last, last + beat + 500, beat), last + beat + 700)
    }

    func testTheHeartbeatOnSecond0OfThePumpsClockTellsHowFarThePumpsClockIsOff() {
        let minute = 1_793_266_260_000
        XCTAssertEqual(ExchangeTiming.clockErrorOf(heardAtMs: minute + 300), 0)
        XCTAssertEqual(ExchangeTiming.clockErrorOf(heardAtMs: minute + 2_600), 2_300)
        XCTAssertEqual(ExchangeTiming.clockErrorOf(heardAtMs: minute - 200), -500)
    }

    func testOnAPeriodOfOneMinuteTheNextHeartbeatIsWaitedForAMinuteAfterTheLast() {
        let minute = 60_000
        XCTAssertEqual(clearUntil(last, last + minute - 1_000, minute), last + minute + 700)
        XCTAssertNil(clearUntil(last, last + 30_000, minute))
    }

    func testAHeartbeatThatDidNotComeKeepsTheBeat() {
        XCTAssertEqual(clearUntil(last, last + 2 * beat - 1_000, beat), last + 2 * beat + 700)
        XCTAssertNil(clearUntil(last, last + beat + 60_000, beat))
    }

    func testAReadIsAskedAgainWhileSilentBrokenOrUnsoundThreeAsksInAll() {
        for outcome in [ApexExchange.Ask.silent, .broken, .unsound, .underHeartbeat] {
            XCTAssertTrue(ApexExchange.askAgain(outcome, asked: 1, read: true))
            XCTAssertTrue(ApexExchange.askAgain(outcome, asked: 2, read: true))
            XCTAssertFalse(ApexExchange.askAgain(outcome, asked: 3, read: true))
        }
        XCTAssertEqual(ReadRule.reads, 3)
    }

    func testACommandIsNeverSentTwiceNotEvenWhenItsAnswerCameBroken() {
        for outcome in allAsks { XCTAssertFalse(ApexExchange.askAgain(outcome, asked: 1, read: false)) }
    }

    func testALostLinkOrAnAnswerIsNotAskedAgain() {
        XCTAssertFalse(ApexExchange.askAgain(.linkLost, asked: 1, read: true))
        XCTAssertFalse(ApexExchange.askAgain(.answered, asked: 1, read: true))
    }

    func testNoAnswerAndAnAnswerThatCannotBeReadCountAlikeTowardThePumpNotWorking() {
        for outcome in [ApexExchange.Ask.silent, .broken, .unsound] {
            XCTAssertEqual(ApexExchange.usableAnswer(outcome, silenceDropsLink: true), false, outcome.word)
        }
        XCTAssertEqual(ApexExchange.usableAnswer(.underHeartbeat, silenceDropsLink: true), true)
        XCTAssertNil(ApexExchange.usableAnswer(.linkLost, silenceDropsLink: true))
        XCTAssertNil(ApexExchange.usableAnswer(.unsound, silenceDropsLink: false))
        XCTAssertNil(ApexExchange.usableAnswer(.silent, silenceDropsLink: false))
    }

    func testABurstIsCompleteByItsCountOnlyWhenItsSizeIsKnown() {
        XCTAssertFalse(ApexExchange.burstCompleteByCount(frames: 10, cap: 0))
        XCTAssertFalse(ApexExchange.burstCompleteByCount(frames: 9, cap: 10))
        XCTAssertTrue(ApexExchange.burstCompleteByCount(frames: 10, cap: 10))
        XCTAssertTrue(ApexExchange.burstCompleteByCount(frames: 11, cap: 10))
    }

    func testTheFirstRequestOfALinkWaitsOutWhatIsLeftOfTheSettleWindow() {
        XCTAssertEqual(ExchangeTiming.settleDelayMs(linkUpAtMs: 0, now: 5_000), 0)
        XCTAssertEqual(ExchangeTiming.settleDelayMs(linkUpAtMs: 10_000, now: 11_000), ApexConst.firstRequestSettleMs - 1_000)
        XCTAssertEqual(ExchangeTiming.settleDelayMs(linkUpAtMs: 10_000, now: 20_000), 0)
        // A corrected phone clock can put the link's start in the future: never more than the window itself.
        XCTAssertEqual(ExchangeTiming.settleDelayMs(linkUpAtMs: 10_000, now: 5_000), ApexConst.firstRequestSettleMs)
    }
}

final class PumpDownTests: XCTestCase {

    private var dropped: [String] = []
    private var told: [Bool] = []
    private let log = CollectingLog()
    private lazy var deep = PumpDown(
        log, ApexTrace(log, TestPreferences(), TestTime()),
        dropLink: { [unowned self] in self.dropped.append($0) },
        tellUser: { [unowned self] in self.told.append($0) }
    )

    func testThreeRequestsThatReachedNothingTheLinkDroppedThePumpDown() {
        XCTAssertFalse(deep.noteReachability(reached: false, why: "silent"))
        XCTAssertFalse(deep.noteReachability(reached: false, why: "write_failed"))
        XCTAssertFalse(deep.down)
        XCTAssertTrue(deep.noteReachability(reached: false, why: "silent"))
        XCTAssertTrue(deep.down)
        XCTAssertEqual(dropped, ["no usable answer to 3 requests, the last one silent"])
    }

    func testAnAnswerBetweenTheCountStartsOver() {
        deep.noteReachability(reached: false, why: "silent")
        deep.noteReachability(reached: false, why: "silent")
        deep.noteReachability(reached: true, why: "answered")
        XCTAssertFalse(deep.noteReachability(reached: false, why: "silent"))
        XCTAssertFalse(deep.noteReachability(reached: false, why: "silent"))
        XCTAssertFalse(deep.down)
    }

    func testItsHeartbeatBringsThePumpBack() {
        deep.notWorking("3 reads brought nothing")
        XCTAssertTrue(deep.down)
        deep.onHeartbeat()
        XCTAssertFalse(deep.down)
    }

    func testANewLinkBringsThePumpBackAndTheCountStartsOver() {
        deep.noteReachability(reached: false, why: "silent")
        deep.notWorking("3 reads brought nothing")
        deep.onLinkUp()
        XCTAssertFalse(deep.down)
        XCTAssertFalse(deep.noteReachability(reached: false, why: "silent"))
        XCTAssertFalse(deep.noteReachability(reached: false, why: "silent"))
        XCTAssertTrue(deep.noteReachability(reached: false, why: "silent"))
    }

    func testTakenAsNotWorkingTheLinkIsDroppedFirstEveryTime() {
        deep.notWorking("first")
        deep.notWorking("second")
        XCTAssertEqual(dropped, ["first", "second"])
        XCTAssertTrue(deep.down)
    }

    func testTheUserIsToldOnceTheNoticeGoesOnlyWithAFullReconciliation() {
        for _ in 0..<3 { deep.noteReachability(reached: false, why: "unsound_answer") }
        deep.onLinkUp()
        deep.noteReachability(reached: true, why: "answered")
        for _ in 0..<3 { deep.noteReachability(reached: false, why: "unsound_answer") }
        XCTAssertEqual(told, [true])
        deep.onLinkUp()
        deep.onReconciled()
        deep.onReconciled()
        XCTAssertEqual(told, [true, false])
    }
}

final class HeartbeatGridTests: XCTestCase {

    private func step(_ minute: Int, moving: Bool, misses: Int = 0, period: Int) -> HeartbeatGrid.Step {
        HeartbeatGrid.stepFor(minute: minute, moving: moving, misses: misses, period: period)
    }

    func testEveryPeriodTheUserCanChooseDividesTheHalfHourSoTheGridHolds00And30() {
        for period in ApexConst.heartbeatPeriods {
            XCTAssertTrue(HeartbeatGrid.onGrid(minute: 0, period: period))
            XCTAssertTrue(HeartbeatGrid.onGrid(minute: 30, period: period))
        }
    }

    func testAHeartbeatOnTheGridNeedsNothing() {
        for minute in [0, 5, 25, 30, 55] { XCTAssertEqual(step(minute, moving: false, period: 5), .none) }
        for minute in [0, 3, 27, 57] { XCTAssertEqual(step(minute, moving: false, period: 3), .none) }
        for minute in [0, 2, 28, 58] { XCTAssertEqual(step(minute, moving: false, period: 2), .none) }
    }

    func testTheHalfHourClosesAtMinute0And30Only() {
        for minute in [0, 30] { XCTAssertTrue(HeartbeatGrid.onHalfHour(minute)) }
        for minute in [5, 15, 25, 35, 55] { XCTAssertFalse(HeartbeatGrid.onHalfHour(minute)) }
    }

    func testOffTheGridThePeriodThatLandsTheNextHeartbeatOnIt() {
        XCTAssertEqual(step(28, moving: false, period: 5), .shorten)
        XCTAssertEqual(HeartbeatGrid.shortPeriod(minute: 28, period: 5), 2) // 28 + 2 = 30
        XCTAssertEqual(HeartbeatGrid.shortPeriod(minute: 29, period: 5), 1) // 29 + 1 = 30
        XCTAssertEqual(HeartbeatGrid.shortPeriod(minute: 4, period: 5), 1)  // 4 + 1 = 5
        XCTAssertEqual(HeartbeatGrid.shortPeriod(minute: 31, period: 5), 4) // 31 + 4 = 35
        XCTAssertEqual(HeartbeatGrid.shortPeriod(minute: 29, period: 2), 1) // 29 + 1 = 30
        XCTAssertEqual(HeartbeatGrid.shortPeriod(minute: 31, period: 3), 2) // 31 + 2 = 33
    }

    func testTheHeartbeatThatLandedOnTheGridBringsThePeriodBackOneThatDidNotIsAMiss() {
        XCTAssertEqual(step(30, moving: true, period: 5), .restore)
        XCTAssertEqual(step(31, moving: true, period: 5), .missed)
        XCTAssertEqual(step(33, moving: true, period: 3), .restore)
    }

    func testAfterEnoughMissesTheGridIsLeftAsItIs() {
        XCTAssertEqual(step(31, moving: false, misses: HeartbeatGrid.giveUpAfter - 1, period: 5), .shorten)
        XCTAssertEqual(step(31, moving: false, misses: HeartbeatGrid.giveUpAfter, period: 5), .none)
    }
}

final class HeartbeatOverdueTests: XCTestCase {

    private let minute = 60_000
    private let start = 1_000_000_000

    private func isOverdue(_ nowMs: Int, _ lastBeatMs: Int, _ startedMs: Int, _ askedMs: Int, _ periodMs: Int) -> Bool {
        HeartbeatOverdue.isOverdue(nowMs: nowMs, lastBeatMs: lastBeatMs, startedMs: startedMs, askedMs: askedMs, periodMs: periodMs)
    }

    func testAHeartbeatWithinTwoPeriodsAndTheSlackIsNotOverdue() {
        let last = start + 10 * minute
        XCTAssertFalse(isOverdue(last + 10 * minute + HeartbeatOverdue.slackMs - 1, last, start, 0, 5 * minute))
        XCTAssertTrue(isOverdue(last + 10 * minute + HeartbeatOverdue.slackMs, last, start, 0, 5 * minute))
    }

    func testThePeriodTheUserChoseSetsTheWait() {
        let last = start + 10 * minute
        XCTAssertFalse(isOverdue(last + 4 * minute, last, start, 0, 2 * minute))
        XCTAssertTrue(isOverdue(last + 4 * minute + HeartbeatOverdue.slackMs, last, start, 0, 2 * minute))
    }

    func testTheWatchdogCallsTheRefillGapLateAtTwoPeriodsAndTheSlack() {
        let last = start + 10 * minute
        XCTAssertFalse(HeartbeatOverdue.isLate(nowMs: last + 4 * minute, lastBeatMs: last, startedMs: start, periodMs: 2 * minute))
        XCTAssertTrue(
            HeartbeatOverdue.isLate(nowMs: last + 4 * minute + HeartbeatOverdue.slackMs, lastBeatMs: last, startedMs: start, periodMs: 2 * minute)
        )
    }

    func testNoDataBeforeTheWatchBeginsIsNotLate() {
        XCTAssertFalse(HeartbeatOverdue.isLate(nowMs: start, lastBeatMs: 0, startedMs: 0, periodMs: 2 * minute))
    }

    func testWithNoHeartbeatYetTheWaitCountsFromWhenTheWatchBegan() {
        XCTAssertFalse(isOverdue(start + 5 * minute, 0, start, 0, 5 * minute))
        XCTAssertTrue(isOverdue(start + 11 * minute, 0, start, 0, 5 * minute))
    }

    func testOnceAskedThePumpIsAskedAgainNoSoonerThanOnePeriodLater() {
        let asked = start + 11 * minute
        XCTAssertFalse(isOverdue(asked + 4 * minute, 0, start, asked, 5 * minute))
        XCTAssertTrue(isOverdue(asked + 5 * minute, 0, start, asked, 5 * minute))
    }

    func testAHeartbeatAfterTheAskEndsTheWatchUntilTheNextOverdue() {
        let asked = start + 11 * minute
        let beat = asked + minute
        XCTAssertFalse(isOverdue(beat + 5 * minute, beat, start, asked, 5 * minute))
    }

    /// The refill-mode gap of 7 Dec: 273 s without a heartbeat on a 2-minute period. The watchdog asks,
    /// the pump answers, and the period the user chose goes to the pump again.
    func testThePeriodComesBackAfterARefillHeartbeatGap() {
        let log = CollectingLog()
        let time = TestTime()
        let preferences = TestPreferences()
        preferences.heartbeatPeriod = 2
        let link = TestLink()
        link.replies = [hexToBytes(Frames.statusV1), hexToBytes(Frames.ack)]
        let trace = ApexTrace(log, preferences, time)
        let exchange = ApexExchange(log, preferences, link, trace, CollectingNotifier(), time)
        let state = ApexPumpState()
        let manager = ApexManager(
            log, preferences, time, state, trace, exchange, ApexBolusDelivery(log, time, exchange)
        )
        let watch = HeartbeatOverdue(log, state, manager, trace)
        state.lastHeartbeatAtMs = time.nowMs()
        watch.start(nowMs: time.nowMs())

        XCTAssertTrue(watch.check(nowMs: time.nowMs() + 273_000, ready: true, alreadyWaiting: false))
        XCTAssertTrue(watch.ask())
        XCTAssertEqual(exchange.heartbeatPeriodMs, 2 * ApexClock.minuteMs)
        XCTAssertEqual(link.writes.count, 2)
        XCTAssertTrue(log.lines.contains { $0.contains("the pump answered: its heartbeat is set again") })
    }
}

final class ApexTraceChannelTests: XCTestCase {

    func testTraceEventsGoThroughTheTraceChannel() throws {
        final class SpyLog: ApexLog {
            var infos: [String] = []
            var traces: [String] = []
            func debug(_ message: String) {}
            func info(_ message: String) { infos.append(message) }
            func warn(_ message: String) {}
            func error(_ message: String) {}
            func trace(_ message: String) { traces.append(message) }
        }
        let log = SpyLog()
        let trace = ApexTrace(log, TestPreferences(), TestTime())
        trace.event(.sess, "open", ["reason": "test"])
        XCTAssertEqual(log.traces.count, 1)
        let traced = try XCTUnwrap(log.traces.first)
        XCTAssertTrue(traced.contains("APXT|"))
        XCTAssertTrue(log.infos.isEmpty)
    }

    func testDeepChunkFormatsAndGatesOnDeepLoggingOnly() throws {
        let log = CollectingLog()
        let preferences = TestPreferences()
        let trace = ApexTrace(log, preferences, TestTime())
        // Off by default: nothing emitted, no sequence consumed.
        trace.deepChunk("RX", [0xAA, 0x02, 0xFF])
        XCTAssertTrue(log.deepLines.isEmpty)
        // On, with APXT trace disabled: still emitted, APXT-shaped with DEEP marker.
        preferences.traceEnabled = false
        preferences.deepLogging = true
        trace.deepChunk("RX", [0xAA, 0x02, 0xFF])
        XCTAssertEqual(log.deepLines.count, 1)
        XCTAssertTrue(log.lines.isEmpty)
        let line = try XCTUnwrap(log.deepLines.first)
        XCTAssertEqual(line, "DEEP|1|1793714400000|1|re8e0s0|RX|len=3|aa 02 ff")
        XCTAssertTrue(line.hasPrefix("DEEP|1|"), line)
        XCTAssertTrue(line.contains("|RX|len=3|"), line)
        XCTAssertTrue(line.hasSuffix("aa 02 ff"), line)  // ApexFrame.hex is lowercase spaced
        XCTAssertEqual(line.split(separator: "|", omittingEmptySubsequences: false)[3], "1")  // gated-off call consumed no seq
        XCTAssertTrue(log.tracedEvents().isEmpty)
    }
}

final class ReadAgainTests: XCTestCase {

    private var notWorking: [String] = []
    private var reads = 0
    private let log = CollectingLog()

    private func record(_ value: Int) -> ApexRead<Int> {
        ApexRead(ApexResponseFrame([0xAA, 0x12, 0x64, 0xA3, 0x26, UInt8(value), 0, 0]), value)
    }

    private func answer(_ values: [Int], recordCount: Int, lost: Int = 0) -> ApexJournalAnswer<Int> {
        ApexJournalAnswer(values.map { record($0) }, recordCount: recordCount, lost: lost)
    }

    /// The journal read with `answers` in turn, the last one again when they run out; a record of 0 looks broken when `zeroIsBroken`.
    private func journal(_ answers: [ApexJournalAnswer<Int>?], zeroIsBroken: Bool = false) -> JournalRead<Int>? {
        ReadAgain.journal(
            log, what: "journal",
            read: {
                let answer = answers[min(reads, answers.count - 1)]
                reads += 1
                return answer
            },
            notWorking: { notWorking.append($0) },
            brokenIn: { answer in zeroIsBroken ? answer.entries.filter { $0.record == 0 } : [] }
        )
    }

    func testACountOf0IsAnEmptyJournalTakenAtOnceThePumpWorks() throws {
        let read = try XCTUnwrap(journal([answer([], recordCount: 0)]))
        XCTAssertTrue(read.answer.empty)
        XCTAssertEqual(reads, 1)
        XCTAssertTrue(notWorking.isEmpty)
    }

    func testAnAnswerWithARecordMissingIsReadAgainAndAWholeOneAfterItIsTaken() throws {
        let holed = answer(Array(1...9), recordCount: 100, lost: 1)
        let whole = answer(Array(0...9), recordCount: 100)
        let read = try XCTUnwrap(journal([holed, whole]))
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(read.answer.entries.count, 10)
        XCTAssertTrue(notWorking.isEmpty)
    }

    func testARecordMissingEveryTimeNotReadThisTimeThePumpWorks() {
        XCTAssertNil(journal([answer(Array(1...9), recordCount: 100, lost: 1)]))
        XCTAssertEqual(reads, 3)
        XCTAssertTrue(notWorking.isEmpty)
    }

    func testACountAbove0WithNoRecordReadBringsNothingThreeSuchReadsThePumpIsNotWorking() {
        XCTAssertNil(journal([answer([], recordCount: 128)]))
        XCTAssertEqual(reads, 3)
        XCTAssertEqual(notWorking.count, 1)
    }

    func testNoAnswerAtAllThreeTimesThePumpIsNotWorking() {
        XCTAssertNil(journal([nil]))
        XCTAssertEqual(reads, 3)
        XCTAssertEqual(notWorking.count, 1)
    }

    func testABrokenLookingRecordTheSameAtAllThreeReadsIsWhatThePumpHolds() throws {
        let read = try XCTUnwrap(journal([answer([0, 1], recordCount: 2)], zeroIsBroken: true))
        XCTAssertEqual(reads, 3)
        XCTAssertTrue(read.repeatedBroken)
    }

    func testTheSameTwiceThenAnotherWayNotReadThisTime() {
        let broken = answer([0, 1], recordCount: 2)
        XCTAssertNil(journal([broken, broken, answer([0, 2], recordCount: 2)], zeroIsBroken: true))
        XCTAssertEqual(reads, 3)
    }

    func testAPartialJournalIsNotReadAgainWhenTheLinkWentDownAndThePumpIsNotTakenAsNotWorking() {
        let partial = answer(Array(1...9), recordCount: 10, lost: 1)
        let read = ReadAgain.journal(
            log, what: "journal",
            read: {
                reads += 1
                return partial
            },
            notWorking: { notWorking.append($0) },
            brokenIn: { _ in [] },
            linkUp: { self.reads == 0 }
        )
        XCTAssertNil(read)
        XCTAssertEqual(reads, 1)
        XCTAssertTrue(notWorking.isEmpty)
    }
}

final class ApexExchangeLinkTests: XCTestCase {

    func testARequestNotSentOnADownLinkIsNotCountedTowardThePumpNotWorking() {
        let log = CollectingLog()
        let time = TestTime()
        let preferences = TestPreferences()
        let link = TestLink()
        link.isConnected = false
        let exchange = ApexExchange(
            log, preferences, link, ApexTrace(log, preferences, time), CollectingNotifier(), time
        )
        for _ in 0..<PumpDown.unreachableBeforeDown {
            XCTAssertNil(exchange.sendAndWait(ApexProtocol.ReadOpcode.statusV1) { _ in false })
        }
        XCTAssertTrue(link.writes.isEmpty)
        XCTAssertTrue(link.dropped.isEmpty)
        XCTAssertFalse(log.lines.contains { $0.contains("the pump is taken as not working") })
    }

    func testARequestThatFailedOnAReadyLinkIsStillCountedTowardThePumpNotWorking() {
        let log = CollectingLog()
        let time = TestTime()
        let preferences = TestPreferences()
        let link = TestLink()
        link.acceptsWrite = false
        let exchange = ApexExchange(
            log, preferences, link, ApexTrace(log, preferences, time), CollectingNotifier(), time
        )
        for _ in 0..<PumpDown.unreachableBeforeDown {
            XCTAssertNil(exchange.sendAndWait(ApexProtocol.ReadOpcode.statusV1) { _ in false })
        }
        XCTAssertEqual(link.writes.count, PumpDown.unreachableBeforeDown)
        XCTAssertFalse(link.dropped.isEmpty)
        XCTAssertTrue(log.lines.contains { $0.contains("the pump is taken as not working") })
    }
}

final class BrokenRecordTests: XCTestCase {

    private let dayFrame = "AA 12 17 A3 06 00 28 00 7E 02 1F 00 1A 09 02 00 B9 A2"

    private func answerOf(_ bytes: [UInt8]) throws -> ApexJournalAnswer<ApexDailyRecord> {
        let frame = singleFrame(bytes)
        let record = try XCTUnwrap(ApexDailyRecord.decode(frame))
        return ApexJournalAnswer([ApexRead(frame, record)], recordCount: frame.recordCount)
    }

    func testADayWithADateIsNotBrokenADayWithoutOneIs() throws {
        XCTAssertTrue(BrokenRecord.brokenDay(try answerOf(hexToBytes(dayFrame)), kept: [], closedToo: false).isEmpty)
        let noDay = withCrc(hexToBytes("AA 12 17 A3 06 00 28 00 7E 02 1F 00 1A 09 00 00"))
        XCTAssertFalse(BrokenRecord.brokenDay(try answerOf(noDay), kept: [], closedToo: false).isEmpty)
    }

    func testTheSameAnswerTwiceIsTheSameAChangedByteIsNot() throws {
        let first = try answerOf(hexToBytes(dayFrame))
        let second = try answerOf(hexToBytes(dayFrame))
        XCTAssertTrue(BrokenRecord.sameAnswer(first, second))
        let other = try answerOf(withCrc(hexToBytes("AA 12 17 A3 06 00 29 00 7E 02 1F 00 1A 09 02 00")))
        XCTAssertFalse(BrokenRecord.sameAnswer(first, other))
    }

    func testANewDayThePumpJustOpenedHoldsNothingAndIsNotBrokenADayOfNothingWithNoDayKeptIs() throws {
        let opened = singleFrame(hexToBytes("AA 12 64 A3 26 00 00 00 00 00 00 00 1A 0B 1C 00 C5 49"))
        let old = singleFrame(withCrc(hexToBytes("AA 12 17 A3 06 00 28 00 7E 02 1F 00 1A 0B 1B 00")))
        let answer = ApexJournalAnswer(
            [ApexRead(opened, try XCTUnwrap(ApexDailyRecord.decode(opened))), ApexRead(old, try XCTUnwrap(ApexDailyRecord.decode(old)))],
            recordCount: 2
        )
        XCTAssertTrue(BrokenRecord.brokenDay(answer, kept: [old.raw], closedToo: false).isEmpty)
        XCTAssertEqual(BrokenRecord.brokenDay(answer, kept: [], closedToo: false).map { $0.frame }, [opened])
    }

    func testAFlickeringBolusRecordCountsOnlyWhenItIsNewAboveTheCells() {
        let minute = JournalBench.two
        let kept = [bolusRecord(minute - 60, 8, 0), bolusRecord(minute - 120, 8, 8)]
        // The cells hold a record that delivered nothing: a faulty cell taken before, not read again.
        let same = JournalBench.answerOf(kept)
        XCTAssertTrue(BrokenRecord.brokenBolus(same, kept: kept.map { $0.frame.raw }).isEmpty)
        // A new record on top that delivered nothing flickers.
        let withNew = JournalBench.answerOf([bolusRecord(minute, 8, 0)] + kept)
        XCTAssertEqual(BrokenRecord.brokenBolus(withNew, kept: kept.map { $0.frame.raw }).count, 1)
        // With nothing kept every flickering record counts.
        XCTAssertEqual(BrokenRecord.brokenBolus(withNew, kept: nil).count, 2)
    }

    /// At the start after the 2026-12-14 break the pump's slots 1–3 (month 09) no longer match
    /// the December copy kept: they flicker against it, slot 4 is past the kept copy and does not.
    func testClosedDaysThatNoLongerMatchTheCopyAtTheStartAreBroken() {
        let kept = [
            JournalBench.day(bolusRaw: 256, dayOfMonth: 14, index: 0, month: 12).frame.raw,
            JournalBench.day(bolusRaw: 800, dayOfMonth: 13, index: 1, month: 12).frame.raw,
            JournalBench.day(bolusRaw: 810, dayOfMonth: 12, index: 2, month: 12).frame.raw,
            JournalBench.day(bolusRaw: 820, dayOfMonth: 11, index: 3, month: 12).frame.raw,
        ]
        let answer = ApexJournalAnswer([
            JournalBench.day(bolusRaw: 256, dayOfMonth: 14, index: 0, month: 12),
            JournalBench.day(bolusRaw: 793, dayOfMonth: 12, index: 1, month: 9),
            JournalBench.day(bolusRaw: 840, dayOfMonth: 11, index: 2, month: 9),
            JournalBench.day(bolusRaw: 1120, dayOfMonth: 10, index: 3, month: 9),
            JournalBench.day(bolusRaw: 900, dayOfMonth: 9, index: 4, month: 9),
        ], recordCount: 5)
        XCTAssertEqual(BrokenRecord.brokenDay(answer, kept: kept, closedToo: true).map { $0.frame.recordIndex }, [1, 2, 3])
    }
}

final class DayWindowTests: XCTestCase {

    private let window = DayWindow()
    private let plus8 = 8 * 3_600_000
    private let plus3 = 3 * 3_600_000
    private let day7 = 1_794_009_600
    private let day8 = 1_794_096_000

    private func at(_ hour: Int, _ minute: Int) -> Int {
        day8 * 1000 + (hour * 60 + minute) * 60_000 - plus8
    }

    private func count(_ atMs: Int, dayKey: Int? = nil, offsetMs: Int? = nil, bolus: Double, basal: Double = 0.0) -> DayWindow.Count {
        DayWindow.Count(
            atMs: atMs, dayKey: dayKey ?? day8, offsetMs: offsetMs ?? plus8, counterUnits: bolus + basal, bolusUnits: bolus, basalUnits: basal
        )
    }

    private func move(_ now: DayWindow.Count, writtenAtMs: Int? = nil) -> DayWindow.Count {
        window.move(now, clockWrittenAtMs: writtenAtMs, midnightMs: at(0, 0))
    }

    func testTheFirstHeartbeatAfterTheAppStartedIsTheStartWithItsCount() {
        let first = count(at(7, 25), bolus: 12.1)
        XCTAssertEqual(move(first), first)
        XCTAssertEqual(move(count(at(7, 30), bolus: 12.5)), first)
    }

    func testThePumpsMidnightStartsFromNothingAtThePhonesMidnight() {
        _ = move(count(at(0, 0) - 300_000, dayKey: day7, bolus: 20.0))
        let start = move(count(at(0, 0) + 5_000, bolus: 0.0))
        XCTAssertEqual(start.atMs, at(0, 0))
        XCTAssertEqual(start.bolusUnits, 0.0)
    }

    func testTheZoneMovedAndThePumpWentOnInItsDayTheLastHeartbeatBeforeTheWriteIsTheStart() {
        _ = move(count(at(7, 25), bolus: 12.1))
        let before = count(at(12, 55), bolus: 41.7)
        _ = move(before)
        let written = at(12, 55) + 12_000
        XCTAssertEqual(move(count(at(13, 0), offsetMs: plus3, bolus: 41.7), writtenAtMs: written), before)
        XCTAssertEqual(move(count(at(13, 5), offsetMs: plus3, bolus: 42.2), writtenAtMs: written), before)
    }

    func testTheZoneMovedOverMidnightAndThePumpOpenedANewDayTheClockWriteIsTheStartFromNothing() {
        _ = move(count(at(1, 15), bolus: 0.5))
        let written = at(1, 20) + 15_000
        let start = move(count(at(1, 25), dayKey: day7, offsetMs: plus3, bolus: 0.0), writtenAtMs: written)
        XCTAssertEqual(start.atMs, at(1, 20))
        XCTAssertEqual(start.bolusUnits, 0.0)
        XCTAssertEqual(move(count(at(1, 30), dayKey: day7, offsetMs: plus3, bolus: 0.4), writtenAtMs: written), start)
    }

    func testTheStartIsTheWholeMinuteOfTheHeartbeat() {
        XCTAssertEqual(move(count(at(17, 22) + 283, bolus: 261.225)).atMs, at(17, 22))
    }

    func testACountBelowTheStartIsADayBegunOverAfterAPowerLossThatHeartbeatIsTheStart() {
        _ = move(count(at(7, 25), bolus: 12.1, basal: 1.0))
        let anew = count(at(9, 0), bolus: 0.0, basal: 0.05)
        XCTAssertEqual(move(anew), anew)
    }
}

final class ApexPumpStateTests: XCTestCase {

    private let state = ApexPumpState()

    override func tearDown() {
        ApexStamp.digits = false
        super.tearDown()
    }

    private func statusV1() throws -> ApexStatusV1 {
        let frame = singleFrame(hexToBytes(Frames.statusV1))
        return try XCTUnwrap(ApexStatusV1.decode(frame))
    }

    private func applyStatusV1() throws {
        let frame = singleFrame(hexToBytes(Frames.statusV1))
        state.applyStatus(try XCTUnwrap(ApexStatusV1.decode(frame)), raw: frame.raw, readAtMs: 1_000)
    }

    private func versionOf(_ major: Int, _ minor: Int, firmware: [Int] = [1, 1, 1]) -> ApexVersion {
        ApexVersion(firmware: firmware, protocolMajor: major, protocolMinor: minor, unknown: [0, 0])
    }

    private func picture(_ atMs: Int, basal: Double, reconciled: Bool) -> PictureSummary {
        PictureSummary(
            heartbeatAtMs: atMs, dayBolusUnits: 1.0, dayBasalUnits: basal, dayTbrUnits: 0.0,
            topBolusAtMs: nil, topBolusUnits: nil, reconciled: reconciled
        )
    }

    func testThereIsNoBatteryBeforeAnyStatus() {
        XCTAssertNil(state.batteryPercent)
    }

    func testAPumpWithNoStatusV2ShowsTheBarsOfStatusV1() throws {
        try applyStatusV1()
        XCTAssertEqual(state.batteryPercent, 100)
        XCTAssertTrue(state.isInitialized)
    }

    func testStatusV2TakesOverOnceItIsRead() throws {
        try applyStatusV1()
        state.applyStatusV2(ApexStatusV2(activeInsulinUnits: 0.0, batteryVolts: 1.39))
        XCTAssertEqual(state.batteryPercent, 56)
    }

    func testStatusV2StaysTheSourceWhenALaterStatusV1Comes() throws {
        state.applyStatusV2(ApexStatusV2(activeInsulinUnits: 0.0, batteryVolts: 1.39))
        try applyStatusV1()
        XCTAssertEqual(state.batteryPercent, 56)
    }

    func testApplyStatusFiresOneStatusAndNoBattery() throws {
        let state = ApexPumpState()
        var changes: [ApexPumpState.Change] = []
        state.onChange = { changes.append($0) }

        state.applyStatus(try statusV1(), raw: [], readAtMs: 1_000)

        XCTAssertEqual(changes, [.status])
        XCTAssertEqual(state.lastConnection, 1_000)
        XCTAssertNotNil(state.batteryPercent)
    }

    func testApplyStatusV2StillFiresBattery() {
        let state = ApexPumpState()
        var changes: [ApexPumpState.Change] = []
        state.onChange = { changes.append($0) }

        state.applyStatusV2(ApexStatusV2(activeInsulinUnits: 0, batteryVolts: ApexStatusV2.batteryEmptyVolts + 0.5))

        XCTAssertEqual(changes, [.battery])
    }

    func testAPumpForgottenLeavesNoBattery() throws {
        try applyStatusV1()
        state.reset()
        XCTAssertNil(state.batteryPercent)
        XCTAssertFalse(state.isInitialized)
    }

    func testWhileTheVersionIsNotKnownThePasswordCannotBeChanged() {
        XCTAssertFalse(state.canChangePassword)
    }

    func testAtThePasswordProtocolThePasswordCanBeChangedOneMinorBelowItCannot() {
        state.version = versionOf(ApexConst.passwordProtocolMajor, ApexConst.passwordProtocolMinor)
        XCTAssertTrue(state.canChangePassword)
        state.version = versionOf(ApexConst.passwordProtocolMajor, ApexConst.passwordProtocolMinor - 1)
        XCTAssertFalse(state.canChangePassword)
    }

    func testTheVersionReadSetsTheFormOfTheStampsForTheLink() {
        state.version = versionOf(4, 10, firmware: [6, 25])
        XCTAssertTrue(ApexStamp.digits)
        state.version = versionOf(4, 11, firmware: [6, 28])
        XCTAssertFalse(ApexStamp.digits)
    }

    func testAPumpTheDriverDoesNotWorkWithTakesNoCommand() {
        XCTAssertFalse(state.unsupported)
        state.version = versionOf(4, 9, firmware: [6, 25])
        XCTAssertTrue(state.unsupported)
        XCTAssertTrue(state.takesNoCommands)
        state.version = versionOf(4, 10, firmware: [6, 25])
        XCTAssertFalse(state.unsupported)
    }

    func testThePointIsTheWholeMinuteOfTheHeartbeat() {
        state.lastPicture = picture(120_283, basal: 3.0, reconciled: true)
        XCTAssertEqual(state.reconcilePoint?.atMs, 120_000)
    }

    func testAHeartbeatWithSomethingPutOffIsNoComparisonPoint() {
        state.lastPicture = picture(1_000, basal: 3.0, reconciled: false)
        XCTAssertNil(state.reconcilePoint)
    }

    func testThePointStaysAtTheLastFullReconciliationWhileTheNextOnesArePutOff() throws {
        state.lastPicture = picture(60_000, basal: 3.0, reconciled: true)
        state.lastPicture = picture(360_000, basal: 3.9, reconciled: false)
        XCTAssertEqual(state.reconcilePoint?.atMs, 60_000)
        XCTAssertEqual(try XCTUnwrap(state.reconcilePoint?.dayBasalUnits), 3.0, accuracy: 1e-9)
        state.lastPicture = picture(660_000, basal: 8.0, reconciled: true)
        XCTAssertEqual(state.reconcilePoint?.atMs, 660_000)
    }

    func testTheSlotsOfAScheduleAndTheOnesThatDiffer() {
        let rates = ApexPumpState.buildBasalSlots(rateAtSecondsFromMidnight: { $0 < 3600 ? 0.5 : 1.0 }, roundToPumpStep: ApexProtocol.onStep)
        XCTAssertEqual(rates.count, ApexProtocol.basalSlots)
        XCTAssertEqual(Array(rates.prefix(3)), [0.5, 0.5, 1.0])
        var other = rates
        other[40] = 1.025
        XCTAssertEqual(ApexPumpState.differingSlots(wanted: rates, fromPump: other), [40])
        XCTAssertEqual(ApexPumpState.slotLabel(40), "20:00")
        XCTAssertEqual(ApexPumpState.slotLabel(1), "00:30")
    }

    func testTheSlowBolusRuleIsSafeBeforeSettingsAreRead() throws {
        XCTAssertTrue(ApexPumpState.bolusIsSlow(nil))

        var settings = try XCTUnwrap(ApexSettings.decode(
            parsedFrame(hexToBytes(Frames.statusV1)), alarmDuration: ApexSettings.alarmDurationNormal
        ))
        settings.lowBolusSpeed = true
        XCTAssertTrue(ApexPumpState.bolusIsSlow(settings))
        settings.lowBolusSpeed = false
        XCTAssertFalse(ApexPumpState.bolusIsSlow(settings))
    }

    func testResetForgetsTheVersionAndTheStampForm() {
        let state = ApexPumpState()
        state.version = ApexVersion(firmware: [1], protocolMajor: 4, protocolMinor: 10, unknown: [0, 0])
        XCTAssertTrue(ApexStamp.digits)
        defer { ApexStamp.digits = false }

        state.reset()

        XCTAssertNil(state.version)
        XCTAssertFalse(ApexStamp.digits)
    }

    func testResetClearsTheStampFormWhenNoVersionWasEverRead() {
        let state = ApexPumpState()
        ApexStamp.digits = true
        defer { ApexStamp.digits = false }

        state.reset()

        XCTAssertFalse(ApexStamp.digits)
        XCTAssertNil(state.version)
    }

    func testANewPumpOnLinkUpForgetsTheOldVersionAndStampForm() {
        let log = CollectingLog()
        let preferences = TestPreferences()
        preferences.serialNumber = "87654321"
        let time = TestTime()
        let trace = ApexTrace(log, preferences, time)
        let exchange = ApexExchange(log, preferences, TestLink(), trace, CollectingNotifier(), time)
        let state = ApexPumpState()
        state.serialNumber = "12345678"
        state.version = ApexVersion(firmware: [1], protocolMajor: 4, protocolMinor: 10, unknown: [0, 0])
        XCTAssertTrue(ApexStamp.digits)
        defer { ApexStamp.digits = false }
        let manager = ApexManager(
            log, preferences, time, state, trace, exchange, ApexBolusDelivery(log, time, exchange)
        )

        manager.onLinkUp()

        XCTAssertNil(state.version)
        XCTAssertFalse(ApexStamp.digits)
        XCTAssertEqual(state.serialNumber, "87654321")
    }
}
