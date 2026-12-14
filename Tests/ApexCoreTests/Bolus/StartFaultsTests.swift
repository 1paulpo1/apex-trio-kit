import XCTest
@testable import ApexCore

private let two = JournalBench.two
private let benchNowMs = JournalBench.nowMs

private func at(_ minutesAfterTwo: Int, _ raw: Int) -> BolusCells.Answered {
    JournalBench.at(minutesAfterTwo, raw)
}

/// The start reconciliation over a journal with a faulty cell on top, 03.11 at a quarter past two: the cells
/// stand at their own stamps, the faulty one is found and takes what the sound records of the day leave of
/// the bolus field. The journal holds the day whole: its oldest record is of 02.11.
final class StartFaultsTests: XCTestCase {

    private let bench = JournalBench()

    /// A sound record of yesterday, 02.11 18:00, 0.2 U: the oldest of the journal.
    private let yesterday = bolusRecord(two - 20 * 3600, 8, 8)

    /// The middle of the window from the record of 14:05 to the read.
    private let middleOfWindow = ((two + 5 * 60 + 59) * 1000 + benchNowMs) / 2

    /// The journal, newest first: `top`, then 0.1 U at 14:05 and 14:03, then yesterday's record.
    private func journal(_ top: BolusCells.Answered) -> [BolusCells.Answered] {
        [top, at(5, 4), at(3, 4), yesterday]
    }

    private func cells() -> [BolusCell] {
        bench.store.cells(bench.serial).sorted { ($0.seq ?? 0) < ($1.seq ?? 0) }
    }

    /// The newest bolus in the app a minute after 14:07: the bound is after 14:05, every record stays in the cells.
    private func appHasTheTop() {
        bench.history.newestBolus = (two + 8 * 60) * 1000
    }

    private func settle(_ top: BolusCells.Answered, dayRaw: Int) throws -> Bool {
        let records = journal(top)
        bench.thenWhole(records)
        return try bench.settle(records, dayRaw: dayRaw)
    }

    private func keyOf(_ answered: BolusCells.Answered) -> Int {
        ApexBolusRecord.decode(answered.frame).map { BolusKey.of($0, repeatCount: 0) } ?? -1
    }

    func testAnOldRecordCopiedOnTopAndTheDayShortOfItFaultyItTakesTheRestInTheMiddleOfItsWindowTheCellsOnly() throws {
        appHasTheTop()
        // The bolus field: 0.1 + 0.1 and the 0.3 U the copy hides.
        XCTAssertTrue(try settle(yesterday, dayRaw: 20))
        let top = try XCTUnwrap(cells().last)
        XCTAssertTrue(top.faulty)
        XCTAssertEqual(try XCTUnwrap(top.units), 0.3, accuracy: 1e-9)
        XCTAssertEqual(top.atMs, middleOfWindow)
        XCTAssertTrue(bench.rows().isEmpty)
        XCTAssertTrue(bench.notices().isEmpty)
    }

    func testTheRecordsBelowTheCopyStandAtTheirOwnStamps() throws {
        appHasTheTop()
        XCTAssertTrue(try settle(yesterday, dayRaw: 20))
        let below = cells().dropLast(1)
        XCTAssertEqual(below.map { $0.atMs }, [yesterday, at(3, 4), at(5, 4)].map { $0.clockSeconds * 1000 })
        XCTAssertFalse(below.contains { $0.faulty })
    }

    func testARecordStampedBeforeTheOneBelowItTheDayHoldsItNoZoneMoveItsDateIsFaultyItsDoseStays() throws {
        appHasTheTop()
        // The bolus field: 0.1 + 0.1 + 0.2 of the record on top.
        XCTAssertTrue(try settle(yesterday, dayRaw: 16))
        let top = try XCTUnwrap(cells().last)
        XCTAssertTrue(top.faulty)
        XCTAssertEqual(try XCTUnwrap(top.units), 0.2, accuracy: 1e-9)
        XCTAssertEqual(top.atMs, middleOfWindow)
        XCTAssertTrue(bench.notices().isEmpty)
    }

    func testARecordStampedBeforeTheOneBelowItWithAZoneMoveLoggedBetweenItStaysAtItsStamp() throws {
        appHasTheTop()
        ApexClock.clockWritten(bench.store, bench.serial, offsetMs: 0, atMs: (two - 21 * 3600) * 1000, reason: "first write", bolusCount: 0)
        ApexClock.clockWritten(bench.store, bench.serial, offsetMs: 3_600_000, atMs: (two + 6 * 60) * 1000, reason: "zone", bolusCount: 0)
        XCTAssertTrue(try settle(yesterday, dayRaw: 16))
        let top = try XCTUnwrap(cells().last)
        XCTAssertFalse(top.faulty)
        XCTAssertEqual(try XCTUnwrap(top.units), 0.2, accuracy: 1e-9)
    }

    func testARecordStampedBeforeTheOneBelowItTheAppHoldsTheRowsOfThoseBelowByTheirKeySound() throws {
        bench.history.newestBolus = nil
        // The two records of today were stamped while the clock stood an hour ahead: the app holds them an hour before their stamps.
        for record in [at(3, 4), at(5, 4)] { bench.history.pumpRows[keyOf(record)] = (record.clockSeconds - 3600) * 1000 }
        let top = bolusRecord(two - 30 * 60, 8, 8)
        XCTAssertTrue(try settle(top, dayRaw: 16))
        XCTAssertFalse(cells().contains { $0.faulty })
        // Yesterday's record and the one on top at their stamps, the two between at their rows.
        let stamps = [yesterday.clockSeconds, two - 3600 + 3 * 60 + 59, two - 3600 + 5 * 60 + 59, top.clockSeconds]
        XCTAssertEqual(cells().map { $0.atMs }, stamps.map { $0 * 1000 })
        // Only the record on top goes to the app, at the minute of its stamp; the rows of the two stay as they are.
        XCTAssertEqual(bench.rows().map { $0.timestampMs }, [top.clockSeconds / 60 * 60_000])
        XCTAssertTrue(bench.notices().isEmpty)
    }

    func testARecordStampedAfterMidnightInAZoneAheadItsRowInTheAppBeforeMidnightItCountsInTheDayOfItsStamp() throws {
        bench.history.newestBolus = nil
        // 03.11 00:05:59 on the pump's clock an hour ahead: the app holds it at 02.11 23:05:59.
        let afterMidnight = bolusRecord(two - 14 * 3600 + 5 * 60, 12, 12)
        bench.history.pumpRows[keyOf(afterMidnight)] = (afterMidnight.clockSeconds - 3600) * 1000
        let records = [at(5, 4), at(3, 4), afterMidnight, yesterday]
        bench.thenWhole(records)
        // The bolus field of 03.11: 0.1 + 0.1 and the 0.3 U of the record after midnight.
        XCTAssertTrue(try bench.settle(records, dayRaw: 20))
        XCTAssertNil(MismatchLine(bench.store, bench.serial).mark())
        XCTAssertFalse(cells().contains { $0.faulty })
        XCTAssertTrue(bench.notices().isEmpty)
    }

    func testAFaultyRecordWhoseWindowIsAfterTheBoundItsRowGoesToTheAppWithTheRestAndTheUserIsTold() throws {
        bench.history.newestBolus = nil
        XCTAssertTrue(try settle(yesterday, dayRaw: 20))
        let faulty = bench.rows().filter { $0.timestampMs == middleOfWindow }
        XCTAssertEqual(faulty.count, 1)
        XCTAssertEqual(try XCTUnwrap(faulty.first).amountUnits, 0.3, accuracy: 1e-9)
        XCTAssertEqual(bench.notices().map { $0.kind }, [.journalFault])
        // The two sound records of today go too; yesterday's is older than the insulin acts.
        XCTAssertEqual(bench.rows().count, 3)
    }

    func testMoreDeliveredThanAskedOnTopFaultyAtOnceItTakesTheRest() throws {
        appHasTheTop()
        XCTAssertTrue(try settle(bolusRecord(two + 7 * 60, 4, 12), dayRaw: 20))
        let top = try XCTUnwrap(cells().last)
        XCTAssertTrue(top.faulty)
        XCTAssertEqual(try XCTUnwrap(top.units), 0.3, accuracy: 1e-9)
        XCTAssertTrue(bench.notices().isEmpty)
    }

    func testTheDayIsShortAndNoRecordTakesTheRestALineFromTheStartOfTheDayTheLoopOpened() throws {
        appHasTheTop()
        XCTAssertTrue(try settle(at(7, 12), dayRaw: 24))
        XCTAssertEqual(bench.notices().count, 1)
        let notice = try XCTUnwrap(bench.notices().first)
        XCTAssertEqual(notice.kind, .journalMismatch)
        XCTAssertEqual(notice.units, 0.1, accuracy: 1e-9)
        XCTAssertTrue(bench.written.contains(.openLoop))
    }

    func testTheJournalHoldsNoWholeDayNothingIsCheckedACandidateKeepsItsDose() throws {
        appHasTheTop()
        let records = [JournalBench.oldCell(), at(5, 4), at(3, 4)]
        bench.thenWhole(records)
        XCTAssertTrue(try bench.settle(records, dayRaw: 200))
        // No day is checked; with no zone move its date is faulty all the same, its dose stays.
        let top = try XCTUnwrap(cells().last)
        XCTAssertTrue(top.faulty)
        XCTAssertEqual(try XCTUnwrap(top.units), 0.675, accuracy: 1e-9)
        XCTAssertEqual(top.atMs, middleOfWindow)
        XCTAssertTrue(bench.notices().isEmpty)
    }

    func testEachCellKeepsWhenTheStartRanAndTheBolusFieldOfItsDay() throws {
        appHasTheTop()
        XCTAssertTrue(try settle(yesterday, dayRaw: 20))
        XCTAssertTrue(cells().allSatisfy { $0.settledAtMs == benchNowMs })
        XCTAssertEqual(cells().map { $0.dayBolusUnits }, [nil, 0.5, 0.5, 0.5])
    }

    func testAWindowAcrossMidnightTheDayAfterWholeByTheStatisticsTheRecordStandsBeforeTheMidnight() throws {
        appHasTheTop()
        // Stamped 02.11 10:00, before yesterday's 18:00 below it; the record above is of 03.11 14:03.
        let records = [at(5, 4), at(3, 4), bolusRecord(two - 28 * 3600, 8, 8), yesterday]
        bench.thenWhole(records)
        XCTAssertTrue(try bench.settle(records, dayRaw: 8))
        let faulty = cells().filter { $0.faulty }
        XCTAssertEqual(faulty.count, 1)
        let fromMs = (two - 20 * 3600 + 59) * 1000
        let midnightMs = (two - 14 * 3600) * 1000
        XCTAssertEqual(faulty.first?.atMs, (fromMs + midnightMs - 1) / 2)
    }

    func testTwoFaultyRecordsOfOneDayTheFirstTakesTheRestAndTheUserIsWarned() throws {
        appHasTheTop()
        let records = [bolusRecord(two + 7 * 60, 4, 12), at(5, 4), bolusRecord(two + 4 * 60, 4, 12), at(3, 4), yesterday]
        bench.thenWhole(records)
        XCTAssertTrue(try bench.settle(records, dayRaw: 20))
        let faulty = cells().filter { $0.faulty }
        XCTAssertEqual(faulty.count, 2)
        XCTAssertEqual(try XCTUnwrap(faulty[0].units), 0.3, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(faulty[1].units), 0.0, accuracy: 1e-9)
        XCTAssertEqual(bench.notices().map { $0.kind }, [.faultsShared])
        XCTAssertEqual(try XCTUnwrap(bench.notices().first).units, 0.3, accuracy: 1e-9)
    }

    func testMidnightBetweenTheJournalReadAndTheStatisticsReadTheRecordsAreHeldAgainstTheirOwnDay() throws {
        bench.history.newestBolus = nil
        let midnight = two + 10 * 3600
        // 03.11 23:50 and 23:55, 0.1 U each; the statistics, read after midnight, have 04.11 with nothing on top of 03.11 with 0.2 U.
        let records = [bolusRecord(midnight - 5 * 60, 4, 4), bolusRecord(midnight - 10 * 60, 4, 4), yesterday]
        bench.thenWhole(records)
        let days = ApexJournalAnswer(
            [JournalBench.day(bolusRaw: 0, dayOfMonth: 4, index: 0), JournalBench.day(bolusRaw: 8, dayOfMonth: 3, index: 1)], recordCount: 2
        )
        XCTAssertTrue(try bench.settleWith(records, days: days, nowMs: (midnight + 30) * 1000))
        XCTAssertFalse(cells().contains { $0.faulty })
        XCTAssertTrue(bench.notices().isEmpty)
        XCTAssertEqual(bench.rows().count, 2)
    }

    func testAWindowAcrossMidnightTheDayAfterShortByItsDoseTheRecordStandsAfterTheMidnightItsDoseStays() throws {
        appHasTheTop()
        let records = [at(5, 4), at(3, 4), bolusRecord(two - 28 * 3600, 8, 8), yesterday]
        bench.thenWhole(records)
        // 03.11: 0.1 + 0.1 and the 0.2 U of the record.
        XCTAssertTrue(try bench.settle(records, dayRaw: 16))
        let faulty = cells().filter { $0.faulty }
        XCTAssertEqual(faulty.count, 1)
        let moved = try XCTUnwrap(faulty.first)
        let midnightMs = (two - 14 * 3600) * 1000
        XCTAssertEqual(moved.atMs, (midnightMs + (two + 3 * 60 + 59) * 1000) / 2)
        XCTAssertEqual(try XCTUnwrap(moved.units), 0.2, accuracy: 1e-9)
        XCTAssertTrue(bench.notices().isEmpty)
    }

    /// Same concatenated bytes and recordCount, different partition into entries:
    /// the identity of a whole journal must differ (length framing, D1).
    func testWholeBreakHashDistinguishesEntryPartitions() {
        let bytes = (0..<46).map { UInt8($0) }
        func answer(_ lengths: [Int]) -> ApexJournalAnswer<ApexBolusRecord> {
            var offset = 0
            let reads = lengths.map { length -> ApexRead<ApexBolusRecord> in
                let frame = ApexResponseFrame(Array(bytes[offset..<offset + length]))
                offset += length
                // ApexBolusRecord is never inspected by the hash; any record value works.
                return ApexRead(frame, ApexBolusRecord(index: 0, clockSeconds: 0, rawRequested: 0, rawDelivered: 0))
            }
            return ApexJournalAnswer(reads, recordCount: 2)
        }
        XCTAssertNotEqual(
            BolusReconciliation.wholeBreakHash(answer([22, 24])),
            BolusReconciliation.wholeBreakHash(answer([24, 22]))
        )
    }
}

/// A journal that does not lay over the cells is new when the pump holds fewer records than it did, or when
/// every record is newer than the cells: the pump wrote more boluses than its journal holds since the last read.
final class WholeJournalTests: XCTestCase {

    private let bench = JournalBench()

    /// Three records of after two, none of them in the cells.
    private let others = [at(9, 4), at(7, 4), at(5, 4)]

    /// A record of yesterday, 02.11 18:00, 0.2 U: with it the journal holds today whole.
    private let yesterday = bolusRecord(two - 20 * 3600, 8, 8)

    func testThePumpHoldsFewerRecordsThanBeforeItsJournalStartedAnewItsRecordsAreNew() throws {
        try bench.past(JournalBench.ten(), dayRaw: 80)
        bench.thenWhole(others)
        XCTAssertTrue(try bench.settle(others, dayRaw: 92))
        XCTAssertEqual(bench.rows().count, 3)
        XCTAssertEqual(bench.rows().reduce(0.0) { $0 + $1.amountUnits }, 0.3, accuracy: 1e-9)
    }

    func testTheJournalDoesNotLayOverTheCellsAndThePumpHoldsAsManyRecordsAnErrorOfTheDriverNothingIsWritten() throws {
        try bench.past(JournalBench.ten(), dayRaw: 80)
        let tenOthers = others + JournalBench.ten(minutesBeforeTwo: 30).prefix(7)
        bench.thenWhole(tenOthers, recordCount: BolusCells.capacity)
        XCTAssertThrowsError(try bench.settle(tenOthers, dayRaw: 92))
        XCTAssertTrue(bench.rows().isEmpty)
    }

    func testMoreBolusesThanTheJournalHoldsSinceTheLastReadEveryRecordNewerThanTheCellsAllNew() throws {
        try bench.past(JournalBench.ten(), dayRaw: 80)
        let capacity = BolusCells.capacity
        let all = stride(from: capacity, through: 1, by: -1).map { bolusRecord(two + 6 * $0, 4, 4) }
        bench.thenWhole(all, recordCount: capacity)
        XCTAssertTrue(try bench.settle(Array(all.prefix(10)), dayRaw: 80 + 4 * capacity, recordCount: capacity))
        XCTAssertEqual(bench.rows().count, capacity)
        XCTAssertFalse(bench.written.contains(.openLoop))
        bench.clearWritten()
        // The next answer lays over them.
        XCTAssertTrue(try bench.settle([at(14, 8)] + all.prefix(9), dayRaw: 88 + 4 * capacity, recordCount: capacity))
        XCTAssertEqual(bench.rows().count, 1)
        XCTAssertEqual(try XCTUnwrap(bench.rows().first).amountUnits, 0.2, accuracy: 1e-9)
    }

    /// The journal of `records` read whole with the statistics: today 03.11 at `todayRaw`, the closed day 02.11 at `closedRaw`.
    private func wholeJournal(_ records: [BolusCells.Answered], todayRaw: Int, closedRaw: Int, allDays: Bool) throws -> Bool {
        bench.thenWhole(records)
        let days = ApexJournalAnswer(
            [JournalBench.day(bolusRaw: todayRaw, dayOfMonth: 3, index: 0), JournalBench.day(bolusRaw: closedRaw, dayOfMonth: 2, index: 1)],
            recordCount: 2
        )
        return try bench.settleWith(records, days: days, nowMs: benchNowMs, allDays: allDays)
    }

    private func closedDayKept() -> Double {
        let kept = StatisticsDays(bench.store, bench.serial).kept()
        return kept.count > 1 ? kept[1].bolusUnits : -1.0
    }

    func testTheJournalReadWholeAtAHeartbeatKeepsTheClosedDaysOfTheCopyTheStartTakesThem() throws {
        bench.history.newestBolus = nil
        XCTAssertTrue(try wholeJournal(others + [yesterday], todayRaw: 12, closedRaw: 40, allDays: true))
        XCTAssertEqual(closedDayKept(), 1.0, accuracy: 1e-9)
        // The pump started its journal anew: two records, fewer than four; one of yesterday keeps 02.11 in the copy.
        // Today is whole in the journal, so its records sum to its bolus field.
        let lateYesterday = bolusRecord(two - 19 * 3600, 8, 8)
        XCTAssertTrue(try wholeJournal([at(11, 16), lateYesterday], todayRaw: 16, closedRaw: 99, allDays: false))
        XCTAssertEqual(closedDayKept(), 1.0, accuracy: 1e-9)
        bench.store.putState(bench.serial, BolusCells.countKey, "5")
        XCTAssertTrue(try wholeJournal([at(12, 20), lateYesterday], todayRaw: 20, closedRaw: 99, allDays: true))
        XCTAssertEqual(closedDayKept(), 2.475, accuracy: 1e-9)
    }

    func testOurBolusWithNoRecordInTheJournalReadWholeTheFieldOfItsDayDidNotMoveByItNothingTheUserIsTold() throws {
        bench.history.newestBolus = nil
        bench.ours(two * 1000 + 10 * 60_000, units: 0.5, deliveredUnits: 0.0, seen: false)
        XCTAssertTrue(try wholeJournal(others + [yesterday], todayRaw: 12, closedRaw: 40, allDays: true))
        let ours = bench.rows().filter { $0.tempId != nil }
        XCTAssertEqual(ours.count, 1)
        XCTAssertEqual(try XCTUnwrap(ours.first).amountUnits, 0.0, accuracy: 1e-9)
        XCTAssertEqual(bench.notices().map { $0.kind }, [.oursNoRecord])
        XCTAssertTrue(bench.openCommands().isEmpty)
    }

    func testOurBolusWithNoRecordInTheJournalReadWholeTheFieldOfItsDayHoldsItItStaysNothingToTell() throws {
        bench.history.newestBolus = nil
        bench.ours(two * 1000 + 10 * 60_000, units: 0.5, deliveredUnits: 0.0, seen: false)
        XCTAssertTrue(try wholeJournal(others + [yesterday], todayRaw: 32, closedRaw: 40, allDays: true))
        XCTAssertFalse(bench.rows().contains { $0.tempId != nil })
        XCTAssertTrue(bench.notices().isEmpty)
        XCTAssertTrue(bench.openCommands().isEmpty)
    }

    func testAFaultyRecordOfTheJournalReadWholeAboveTheReservoirNotWrittenTheUserIsTold() throws {
        bench.history.newestBolus = nil
        bench.status(reservoirUnits: 50.0)
        // More given than asked: faulty at once; the day leaves it 99.8 U.
        let records = [bolusRecord(two + 7 * 60, 4, 12), at(5, 4), at(3, 4), yesterday]
        bench.thenWhole(records)
        XCTAssertTrue(try bench.settle(records, dayRaw: 4000))
        XCTAssertFalse(bench.rows().contains { $0.amountUnits > 50.0 })
        XCTAssertTrue(bench.notices().contains { $0.kind == .implausibleRow })
    }

    /// The forced settle reuses the whole journal the failing attempt read: one read serves both.
    func testTheForcedSettleReusesTheWholeJournalTheFailingAttemptRead() throws {
        try bench.past(JournalBench.ten(), dayRaw: 80)
        let notOverlying = others + JournalBench.ten(minutesBeforeTwo: 900).prefix(7)
        bench.thenWhole(notOverlying, recordCount: BolusCells.capacity)
        XCTAssertThrowsError(try bench.settle(notOverlying, dayRaw: 92))
        XCTAssertTrue(bench.rows().isEmpty)
        XCTAssertTrue(try bench.settleForced(notOverlying, dayRaw: 92))
        XCTAssertEqual(bench.wholeReads, 1)
        XCTAssertEqual(bench.rows().count, 3)
        XCTAssertEqual(bench.rows().reduce(0.0) { $0 + $1.amountUnits }, 0.3, accuracy: 1e-9)
        XCTAssertTrue(bench.notices().contains { $0.kind == .journalMismatch })
    }

    /// Through the production path: two breaks throw and keep nothing, the third identical
    /// break settles — the days moved on meanwhile, the bolus journal is the same one.
    func testTheThirdIdenticalBreakThroughReconciliationSettles() throws {
        try bench.past(JournalBench.ten(), dayRaw: 80)
        let notOverlying = others + JournalBench.ten(minutesBeforeTwo: 900).prefix(7)
        bench.thenWhole(notOverlying, recordCount: BolusCells.capacity)
        XCTAssertThrowsError(try bench.reconcile(notOverlying, dayRaw: 92))
        bench.thenWhole(notOverlying, recordCount: BolusCells.capacity)
        XCTAssertThrowsError(try bench.reconcile(notOverlying, dayRaw: 93))
        bench.thenWhole(notOverlying, recordCount: BolusCells.capacity)
        XCTAssertTrue(try bench.reconcile(notOverlying, dayRaw: 94))
        XCTAssertEqual(bench.rows().count, 3)
        XCTAssertEqual(bench.rows().reduce(0.0) { $0 + $1.amountUnits }, 0.3, accuracy: 1e-9)
        XCTAssertTrue(bench.notices().contains { $0.kind == .journalMismatch })
        XCTAssertNil(bench.store.state(bench.serial, BolusReconciliation.breakCountKey))
    }

    /// The incremental answer stays the same but the older records of the whole journal
    /// changed: the count restarts, only the third break of the new journal settles.
    func testAChangedWholeJournalRestartsTheCount() throws {
        try bench.past(JournalBench.ten(), dayRaw: 80)
        let first = others + JournalBench.ten(minutesBeforeTwo: 900).prefix(7)
        let second = others + JournalBench.ten(minutesBeforeTwo: 900, raw: 12).prefix(7)
        for _ in 0..<2 {
            bench.thenWhole(first, recordCount: BolusCells.capacity)
            XCTAssertThrowsError(try bench.reconcile(first, dayRaw: 92))
        }
        for _ in 0..<2 {
            bench.thenWhole(second, recordCount: BolusCells.capacity)
            XCTAssertThrowsError(try bench.reconcile(first, dayRaw: 92))
        }
        bench.thenWhole(second, recordCount: BolusCells.capacity)
        XCTAssertTrue(try bench.reconcile(first, dayRaw: 92))
        XCTAssertEqual(bench.rows().count, 3)
    }

    /// A reconciliation that succeeds again clears the count.
    func testASuccessfulReconciliationClearsTheCount() throws {
        try bench.past(JournalBench.ten(), dayRaw: 80)
        let notOverlying = others + JournalBench.ten(minutesBeforeTwo: 900).prefix(7)
        for _ in 0..<2 {
            bench.thenWhole(notOverlying, recordCount: BolusCells.capacity)
            XCTAssertThrowsError(try bench.reconcile(notOverlying, dayRaw: 92))
        }
        XCTAssertTrue(try bench.reconcile([at(0, 20)] + JournalBench.ten().prefix(9), dayRaw: 100))  // field moved 20 steps = the record's 0.5 U
        bench.clearWritten()
        for _ in 0..<2 {
            bench.thenWhole(notOverlying, recordCount: BolusCells.capacity)
            XCTAssertThrowsError(try bench.reconcile(notOverlying, dayRaw: 92))
        }
        bench.thenWhole(notOverlying, recordCount: BolusCells.capacity)
        XCTAssertTrue(try bench.reconcile(notOverlying, dayRaw: 92))
    }

    /// The count is kept in the store outside the failed transaction: fresh reconciler
    /// instances over the same store (an app restart) continue the count, and the third
    /// break settles with the whole journal read by that attempt.
    func testTheCountSurvivesFreshInstancesOverTheSameStore() throws {
        try bench.past(JournalBench.ten(), dayRaw: 80)
        let notOverlying = others + JournalBench.ten(minutesBeforeTwo: 900).prefix(7)
        for _ in 0..<2 {
            bench.thenWhole(notOverlying, recordCount: BolusCells.capacity)
            XCTAssertThrowsError(try bench.reconcile(notOverlying, dayRaw: 92))
        }
        XCTAssertEqual(bench.store.state(bench.serial, BolusReconciliation.breakCountKey), "2")
        bench.thenWhole(notOverlying, recordCount: BolusCells.capacity)
        XCTAssertTrue(try bench.reconcileFresh(notOverlying, dayRaw: 94))
        XCTAssertNil(bench.store.state(bench.serial, BolusReconciliation.breakCountKey))
    }

    /// A nil settle — the whole read came back nil, nothing was settled and nothing thrown — is no
    /// success: the count stands, and the next identical break is the third and settles.
    func testANilSettleDoesNotClearTheBreakCount() throws {
        try bench.past(JournalBench.ten(), dayRaw: 80)
        let notOverlying = others + JournalBench.ten(minutesBeforeTwo: 900).prefix(7)
        for _ in 0..<2 {
            bench.thenWhole(notOverlying, recordCount: BolusCells.capacity)
            XCTAssertThrowsError(try bench.reconcile(notOverlying, dayRaw: 92))
        }
        XCTAssertEqual(bench.store.state(bench.serial, BolusReconciliation.breakCountKey), "2")
        XCTAssertFalse(try bench.reconcile(notOverlying, dayRaw: 92))
        XCTAssertEqual(bench.store.state(bench.serial, BolusReconciliation.breakCountKey), "2")
        bench.thenWhole(notOverlying, recordCount: BolusCells.capacity)
        XCTAssertTrue(try bench.reconcile(notOverlying, dayRaw: 92))
        XCTAssertNil(bench.store.state(bench.serial, BolusReconciliation.breakCountKey))
    }

    /// A whole journal the check let through was not judged breaking: nothing stands to note afterwards.
    func testASuccessfulWholeSettleLeavesNoJudgedWholeToNote() throws {
        try bench.past(JournalBench.ten(), dayRaw: 80)
        bench.thenWhole(others)
        XCTAssertTrue(try bench.settle(others, dayRaw: 92))
        XCTAssertEqual(bench.noteBreak(), 0)
        XCTAssertNil(bench.store.state(bench.serial, BolusReconciliation.breakCountKey))
    }

    /// Forced with no judged whole cached, the check runs as usual: a journal that does not lay over
    /// the cells breaks instead of being taken whole.
    func testTheForcedSettleWithNoJudgedWholeRunsTheCheck() throws {
        try bench.past(JournalBench.ten(), dayRaw: 80)
        let notOverlying = others + JournalBench.ten(minutesBeforeTwo: 900).prefix(7)
        bench.thenWhole(notOverlying, recordCount: BolusCells.capacity)
        XCTAssertThrowsError(try bench.settleForced(notOverlying, dayRaw: 92))
        XCTAssertTrue(bench.rows().isEmpty)
    }
}
