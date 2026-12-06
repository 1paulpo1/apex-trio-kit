import XCTest
@testable import ApexCore

/// A day of the statistics as the pump answers it, raw doses in steps of 0.025 U; a month or a day of
/// zero is a day with no date. The last two bytes take the place of the CRC and change with the position.
private func dayRead(
    bolusRaw: Int, basalRaw: Int, tbrRaw: Int, year: Int = 26, month: Int = 10, dayOfMonth: Int = 31, index: Int = 0
) -> ApexRead<ApexDailyRecord> {
    var raw = [UInt8](repeating: 0, count: ApexDailyRecord.recordSize)
    raw[0] = ApexResponseFrame.marker
    raw[1] = 0x12
    raw[2] = 23
    raw[3] = 0xA3
    raw[4] = ApexProtocol.HistoryOpcode.latestDailyStats
    raw[5] = UInt8(index)
    raw[6] = UInt8(bolusRaw & 0xFF); raw[7] = UInt8((bolusRaw >> 8) & 0xFF)
    raw[8] = UInt8(basalRaw & 0xFF); raw[9] = UInt8((basalRaw >> 8) & 0xFF)
    raw[10] = UInt8(tbrRaw & 0xFF); raw[11] = UInt8((tbrRaw >> 8) & 0xFF)
    raw[12] = UInt8(year); raw[13] = UInt8(month); raw[14] = UInt8(dayOfMonth)
    raw[16] = UInt8(index); raw[17] = UInt8((index * 7) & 0xFF)
    let frame = ApexResponseFrame(raw)
    return ApexRead(frame, ApexDailyRecord.decode(frame)!)
}

/// The daily statistics decide whether the bolus journal is read at a heartbeat.
final class BolusGateTests: XCTestCase {

    private let store = MemoryStore()
    private let serial = "12345678"
    private lazy var gate = BolusGate(store, serial)
    private let nowMs = 1_760_000_000_000

    private func day(_ bolusRaw: Int, _ basalRaw: Int, _ tbrRaw: Int, year: Int = 26, month: Int = 10, dayOfMonth: Int = 31) -> ApexRead<ApexDailyRecord> {
        dayRead(bolusRaw: bolusRaw, basalRaw: basalRaw, tbrRaw: tbrRaw, year: year, month: month, dayOfMonth: dayOfMonth)
    }

    private func days(_ records: ApexRead<ApexDailyRecord>..., repeatedBroken: Bool = false) -> JournalRead<ApexDailyRecord> {
        JournalRead(ApexJournalAnswer(records, recordCount: records.count), repeatedBroken: repeatedBroken)
    }

    /// The count of Status V1 that agrees with `day`: its three fields together.
    private func counterOf(_ day: ApexRead<ApexDailyRecord>) -> Double {
        day.record.totalUnits
    }

    private func keep(_ day: ApexRead<ApexDailyRecord>) {
        StatisticsDays(store, serial).keepReconciled(days(day).answer, readAtMs: nowMs - 180_000)
    }

    func testWithNoDayKeptTheJournalIsRead() {
        let today = day(40, 400, 20)
        let decision = gate.decide(counterUnits: counterOf(today), days: days(today))
        XCTAssertTrue(decision.read)
        XCTAssertEqual(decision.reason, "no day kept yet")
    }

    func testTheSameBolusFieldAsAtTheLastHeartbeatLeavesTheJournalAloneTheBasalMovedIsReported() throws {
        keep(day(40, 400, 20))
        let today = day(40, 404, 20)
        let decision = gate.decide(counterUnits: counterOf(today), days: days(today))
        XCTAssertFalse(decision.read)
        XCTAssertEqual(try XCTUnwrap(decision.bolusMovedUnits), 0.0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(decision.basalMovedUnits), 0.1, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(decision.tbrMovedUnits), 0.0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(decision.sumGapUnits), 0.0, accuracy: 1e-9)
    }

    func testABolusFieldThatMovedReadsTheJournalByHowMuchIsReported() throws {
        keep(day(40, 400, 20))
        let today = day(60, 402, 20)
        let decision = gate.decide(counterUnits: counterOf(today), days: days(today))
        XCTAssertTrue(decision.read)
        XCTAssertEqual(decision.reason, "the bolus field moved")
        XCTAssertEqual(try XCTUnwrap(decision.bolusMovedUnits), 0.5, accuracy: 1e-9)
    }

    func testAFieldThatStoodStillSinceTheDayKeptLeavesTheJournalAlone() {
        keep(day(40, 400, 20))
        keep(day(72, 400, 20))
        let today = day(72, 400, 20)
        let decision = gate.decide(counterUnits: counterOf(today), days: days(today))
        XCTAssertFalse(decision.read)
        XCTAssertEqual(decision.reason, "no bolus since the last heartbeat")
    }

    func testANewDateOnThePumpReadsTheJournalTheFieldsStartedOver() {
        keep(day(40, 400, 20, dayOfMonth: 30))
        let today = day(0, 4, 0, dayOfMonth: 31)
        let decision = gate.decide(counterUnits: counterOf(today), days: days(today))
        XCTAssertTrue(decision.read)
        XCTAssertEqual(decision.reason, "a new day on the pump")
    }

    func testTheCountOneStepOffTheFieldsIsABasalStepBetweenTheReadsMoreIsACountTheFieldsDoNotExplain() throws {
        keep(day(40, 400, 20))
        let today = day(40, 400, 20)
        XCTAssertFalse(gate.decide(counterUnits: counterOf(today) + ApexProtocol.doseScale, days: days(today)).read)
        let off = gate.decide(counterUnits: counterOf(today) + 2 * ApexProtocol.doseScale, days: days(today))
        XCTAssertTrue(off.read)
        XCTAssertEqual(off.reason, "the day's fields do not add up to the count")
        XCTAssertEqual(try XCTUnwrap(off.sumGapUnits), -0.05, accuracy: 1e-9)
    }

    func testABolusOfOursNotReconciledReadsTheJournalEvenWhenTheFieldStoodStill() {
        keep(day(40, 400, 20))
        _ = BolusAccount(store, serial).commandAccepted(acceptedAtMs: nowMs - 60_000, units: 0.3, type: "SMB")
        let today = day(40, 400, 20)
        let decision = gate.decide(counterUnits: counterOf(today), days: days(today))
        XCTAssertTrue(decision.read)
        XCTAssertEqual(decision.reason, "a bolus of ours waits for the reconciliation")
    }

    func testWhileABolusOfOursIsNotReconciledNoNewDayIsKeptTheFieldThatHoldsItStaysInTheSpan() throws {
        keep(day(40, 400, 20))
        _ = BolusAccount(store, serial).commandAccepted(acceptedAtMs: nowMs - 60_000, units: 0.3, type: "SMB")
        keep(day(52, 400, 20))
        XCTAssertEqual(try XCTUnwrap(gate.bolusMovedSinceKept(days(day(52, 400, 20)).answer)), 0.3, accuracy: 1e-9)
    }

    func testADayThatCameTheSameAtEveryReadIsTakenAsItIsTheJournalIsLeftAlone() {
        keep(day(40, 400, 20))
        let today = day(40, 400, 20)
        XCTAssertFalse(gate.decide(counterUnits: counterOf(today), days: days(today, repeatedBroken: true)).read)
    }

    func testTheStatisticsWithNoDayAtAllReadTheJournal() {
        keep(day(40, 400, 20))
        let decision = gate.decide(counterUnits: 10.0, days: days())
        XCTAssertTrue(decision.read)
        XCTAssertEqual(decision.reason, "the statistics came with no day")
    }

    func testKeepHoldsTheDaysOfTheAnswerTodayOnTopAsTheDayCountedFrom() throws {
        StatisticsDays(store, serial).keepReconciled(days(day(40, 400, 20), day(80, 500, 0, dayOfMonth: 30)).answer, readAtMs: nowMs)
        let kept = try XCTUnwrap(store.snapshot(serial, .daily))
        XCTAssertEqual(kept.frames.count, 2)
        XCTAssertEqual(try XCTUnwrap(StatisticsDays(store, serial).active()).bolusUnits, 1.0, accuracy: 1e-9)
        XCTAssertEqual(kept.readAtMs, nowMs)
    }

    func testACopyOfADayAfterTheKeptOneIsNotCountedTwice() throws {
        keep(day(40, 400, 20, dayOfMonth: 30))
        // 31.10 twice: the upper day holds the lower one in every field, the lower is a copy.
        let answer = days(day(100, 500, 0), day(60, 300, 0), day(80, 1000, 20, dayOfMonth: 30)).answer
        XCTAssertEqual(try XCTUnwrap(gate.bolusMovedSinceKept(answer)), 1.0 + 2.5, accuracy: 1e-9)
    }

    func testTheBolusFieldMovedSinceTheKeptDayAlsoAcrossThePumpsMidnight() throws {
        keep(day(40, 400, 20))
        XCTAssertEqual(try XCTUnwrap(gate.bolusMovedSinceKept(days(day(50, 410, 20)).answer)), 0.25, accuracy: 1e-9)
        // After midnight: today 0.2 U, and the kept day ended at 1.5 U, 0.5 U more than when kept.
        let across = days(day(8, 4, 0, month: 11, dayOfMonth: 1), day(60, 420, 20)).answer
        XCTAssertEqual(try XCTUnwrap(gate.bolusMovedSinceKept(across)), 0.7, accuracy: 1e-9)
        // The kept day is not in the answer: no word.
        XCTAssertNil(gate.bolusMovedSinceKept(days(day(8, 4, 0, month: 11, dayOfMonth: 2)).answer))
    }

    func testThePowerLostTheKeptDayWentOnWithNoDateANewDayOfTheDateStartedOverAboveIt() throws {
        keep(day(40, 400, 20, month: 11, dayOfMonth: 4))
        let undated = day(60, 420, 20, year: 0, month: 0, dayOfMonth: 0)
        let anew = day(12, 4, 0, month: 11, dayOfMonth: 4)
        let answer = days(anew, undated, day(80, 500, 0, month: 11, dayOfMonth: 3)).answer
        // 0.5 U went in before the loss, 0.3 U after it.
        XCTAssertEqual(try XCTUnwrap(gate.bolusMovedSinceKept(answer)), 0.8, accuracy: 1e-9)
    }

    func testThePowerLostTheDayKeptItsDateAndItsFieldsItIsCountedOnAsUsual() throws {
        keep(day(60, 7, 0, month: 11, dayOfMonth: 7))
        let answer = days(day(80, 171, 0, month: 11, dayOfMonth: 7), day(374, 255, 0, month: 11, dayOfMonth: 6)).answer
        XCTAssertEqual(try XCTUnwrap(gate.bolusMovedSinceKept(answer)), 0.5, accuracy: 1e-9)
    }

    func testADayOfTheKeptDateThatWentBackWithNoDayUnderItToGoOnInNoWord() {
        keep(day(40, 400, 20, month: 11, dayOfMonth: 4))
        let answer = days(day(12, 4, 0, month: 11, dayOfMonth: 4), day(80, 500, 0, month: 11, dayOfMonth: 3)).answer
        XCTAssertNil(gate.bolusMovedSinceKept(answer))
    }

    func testTodayBelowTheDayKeptReadsTheJournalAndSaysTheDayStartedOver() {
        keep(day(40, 400, 20, month: 11, dayOfMonth: 4))
        let anew = day(12, 4, 0, month: 11, dayOfMonth: 4)
        let decision = gate.decide(counterUnits: counterOf(anew), days: days(anew))
        XCTAssertTrue(decision.read)
        XCTAssertTrue(decision.reason.hasPrefix("today went back"))
    }
}

/// The driver's copy of the daily statistics: laid over by place, the top day active, no day older than the bolus cells.
final class StatisticsDaysTests: XCTestCase {

    private let store = MemoryStore()
    private let serial = "12345678"
    private lazy var days = StatisticsDays(store, serial)

    /// A day as the pump answers it, raw doses in steps of 0.025 U; `dayOfMonth` 0 is a day with no date.
    private struct Day {
        let bolus: Int
        let basal: Int
        let tbr: Int
        let dayOfMonth: Int

        init(_ bolus: Int, _ basal: Int, _ tbr: Int, _ dayOfMonth: Int) {
            self.bolus = bolus
            self.basal = basal
            self.tbr = tbr
            self.dayOfMonth = dayOfMonth
        }
    }

    private func answer(_ newestFirst: Day...) -> ApexJournalAnswer<ApexDailyRecord> {
        let entries = newestFirst.enumerated().map { index, day in
            dayRead(
                bolusRaw: day.bolus, basalRaw: day.basal, tbrRaw: day.tbr,
                year: day.dayOfMonth > 0 ? 26 : 0, month: day.dayOfMonth > 0 ? 10 : 0, dayOfMonth: day.dayOfMonth, index: index
            )
        }
        return ApexJournalAnswer(entries, recordCount: newestFirst.count)
    }

    /// The pump's wall clock of `dayOfMonth` October 2026 at `hour`, as a key.
    private func clockOf(_ dayOfMonth: Int, _ hour: Int) -> Int {
        utcKey(2026, 10, dayOfMonth, hour)
    }

    /// The day of October of each day kept, 0 for a day with no date.
    private func dates() -> [Int] {
        days.kept().map { $0.hasDate ? ($0.dayClockSeconds - clockOf(1, 0)) / 86_400 + 1 : 0 }
    }

    private func bolusUnits(_ records: [ApexDailyRecord]) -> [Double] {
        records.map { ($0.bolusUnits * 1000).rounded() / 1000 }
    }

    func testANewDayOnTopKeepsTheDaysUnderItTodayGrownIsStillOneDay() throws {
        days.keep(answer(Day(40, 400, 0, 30), Day(80, 1248, 0, 29), Day(60, 1248, 0, 28)), readAtMs: 1)
        days.keep(answer(Day(10, 20, 0, 31), Day(120, 1248, 0, 30), Day(80, 1248, 0, 29)), readAtMs: 2)
        XCTAssertEqual(dates(), [31, 30, 29, 28])
        XCTAssertEqual(try XCTUnwrap(days.active()).bolusUnits, 0.25, accuracy: 1e-9)
    }

    func testACopyOfTodayAppearsUnderItAHeartbeatKeepsTodayOverTheCopysClosedDaysTheCopyIsNotCounted() {
        days.keep(answer(Day(40, 400, 0, 30), Day(80, 1248, 0, 29)), readAtMs: 1)
        // The pump kept today twice: the upper day holds the lower in every field.
        let twice = answer(Day(100, 1248, 0, 30), Day(40, 410, 0, 30), Day(80, 1248, 0, 29))
        XCTAssertTrue(StatisticsDays.isCopy(twice.entries.map { $0.record }, at: 1))
        days.keep(twice, readAtMs: 2)
        XCTAssertEqual(dates(), [30, 29])
        XCTAssertEqual(bolusUnits(StatisticsDays.counted(days.kept())), [2.5, 2.0])
    }

    func testAHeartbeatDoesNotTakeTheClosedDaysOfItsAnswerAClosedDayReadBrokenLeavesTheCopyAsItWas() {
        days.keep(answer(Day(40, 400, 0, 30), Day(80, 1248, 0, 29), Day(60, 1248, 0, 28)), readAtMs: 1)
        days.keep(answer(Day(44, 410, 0, 30), Day(0, 0, 0, 0), Day(60, 1248, 0, 28)), readAtMs: 2)
        XCTAssertEqual(dates(), [30, 29, 28])
        XCTAssertEqual(bolusUnits(days.kept()), [1.1, 2.0, 1.5])
    }

    func testTheFirstHeartbeatAfterMidnightTakesTheNewDayAndYesterdayAtItsEnd() {
        days.keep(answer(Day(40, 400, 0, 30), Day(80, 1248, 0, 29)), readAtMs: 1)
        days.keep(answer(Day(4, 10, 0, 31), Day(48, 1248, 0, 30), Day(0, 0, 0, 0)), readAtMs: 2)
        XCTAssertEqual(dates(), [31, 30, 29])
        XCTAssertEqual(bolusUnits(days.kept()), [0.1, 1.2, 2.0])
    }

    func testTheStartTakesTheClosedDaysOfItsAnswerTooAndKeepsTheOlderDaysOfTheCopy() {
        days.keep(answer(Day(40, 400, 0, 30), Day(80, 1248, 0, 29), Day(60, 1248, 0, 28), Day(20, 1248, 0, 27)), readAtMs: 1)
        days.keep(answer(Day(44, 410, 0, 30), Day(84, 1248, 0, 29)), readAtMs: 2, closedToo: true)
        XCTAssertEqual(dates(), [30, 29, 28, 27])
        XCTAssertEqual(bolusUnits(days.kept()), [1.1, 2.1, 1.5, 0.5])
    }

    func testTodayThatLostItsDateAfterAPowerLossIsLaidOverAsTheDayItWas() {
        days.keep(answer(Day(40, 400, 0, 30), Day(80, 1248, 0, 29)), readAtMs: 1)
        days.keep(answer(Day(4, 20, 0, 30), Day(44, 410, 0, 0), Day(80, 1248, 0, 29)), readAtMs: 2)
        XCTAssertEqual(dates(), [30, 0, 29])
        XCTAssertEqual(bolusUnits(StatisticsDays.counted(days.kept())), [0.1, 1.1, 2.0])
    }

    func testAnAnswerThatDoesNotLayOverTheCopyTakesItsPlace() {
        days.keep(answer(Day(40, 400, 0, 20), Day(80, 1248, 0, 19)), readAtMs: 1)
        days.keep(answer(Day(10, 20, 0, 31), Day(120, 1248, 0, 30)), readAtMs: 2)
        XCTAssertEqual(dates(), [31, 30])
    }

    func testNoDayOlderThanTheOldestRecordOfTheBolusCellsIsKeptADayWithNoDateUnderTheLastOneStays() {
        _ = BolusCells(store, serial).restart(
            [bolusRecord(clockOf(30, 10), 20, 20), bolusRecord(clockOf(29, 22), 20, 20)], offsetMs: 0, nowMs: clockOf(31, 0) * 1000
        )
        days.keep(
            answer(Day(40, 400, 0, 31), Day(80, 1248, 0, 30), Day(60, 1248, 0, 29), Day(30, 300, 0, 0), Day(60, 1248, 0, 28), Day(60, 1248, 0, 27)),
            readAtMs: 1
        )
        XCTAssertEqual(dates(), [31, 30, 29, 0])
    }

    func testTheClockGoneBackOverMidnightMakesPartsOfOneDateEachCounted() {
        let parts = answer(Day(8, 4, 0, 29), Day(8, 0, 0, 28), Day(180, 6, 0, 29), Day(600, 50, 0, 28)).entries.map { $0.record }
        XCTAssertFalse(parts.indices.contains { StatisticsDays.isCopy(parts, at: $0) })
        XCTAssertEqual(StatisticsDays.counted(parts).count, 4)
    }

    func testNothingIsKeptBeforeTheFirstAnswer() {
        XCTAssertNil(days.active())
        XCTAssertTrue(days.kept().isEmpty)
    }

    func testTheMoveSinceTheDayKeptTheBasalAndTemporaryBasalFieldsAndTheTimeNoneOnAnotherDate() throws {
        days.keep(answer(Day(40, 400, 0, 30), Day(80, 1248, 0, 29)), readAtMs: 1_000)
        let today = try XCTUnwrap(answer(Day(40, 404, 2, 30)).entries.first).record
        let moved = try XCTUnwrap(days.movedSinceKept(today, atMs: 301_000))
        XCTAssertEqual(moved.basalUnits, 0.1, accuracy: 1e-9)
        XCTAssertEqual(moved.tbrUnits, 0.05, accuracy: 1e-9)
        XCTAssertEqual(moved.ms, 300_000)
        let tomorrow = try XCTUnwrap(answer(Day(4, 10, 0, 31)).entries.first).record
        XCTAssertNil(days.movedSinceKept(tomorrow, atMs: 301_000))
    }
}

/// The daily statistics of real pumps, a hundred days each, kept and counted by day as the driver does it:
/// - 6.25: a date stands two or three times in a row, the newest holding the older ones; the bolus journal
///   agrees with the newest of each date;
/// - 1.1.1: three days with no date, cut by a dead battery. The bolus journal holds 28 records of 24.10 up
///   to 10:50, 10.6 U, none of 25.10, and 21.2 U of 26.10 from 14:38.
final class StatisticsCasesTests: XCTestCase {

    override func tearDown() {
        ApexStamp.digits = false
        super.tearDown()
    }

    /// The days of `name` as the driver keeps them, newest first; `digits` for a pump that stamps in decimal digits.
    private func kept(_ name: String, digits: Bool) throws -> [ApexDailyRecord] {
        ApexStamp.digits = digits
#if SWIFT_PACKAGE
        let bundle = Bundle.module
#else
        let bundle = Bundle(for: StatisticsCasesTests.self)
#endif
        let url = try XCTUnwrap(bundle.url(forResource: name, withExtension: "txt", subdirectory: "Resources/statistics"))
        let lines = try String(contentsOf: url, encoding: .utf8).split(whereSeparator: { $0 == "\n" || $0 == "\r" })
        let frames = lines.filter { !$0.isEmpty }.map { ApexResponseFrame(packedToBytes(String($0))) }
        let store = MemoryStore()
        let entries = frames.compactMap { frame in ApexDailyRecord.decode(frame).map { ApexRead(frame, $0) } }
        XCTAssertEqual(entries.count, frames.count)
        StatisticsDays(store, "1").keep(ApexJournalAnswer(entries, recordCount: frames.count), readAtMs: 0)
        return StatisticsDays(store, "1").kept()
    }

    private func day(_ dayOfMonth: Int, _ month: Int) -> Int {
        utcKey(2026, month, dayOfMonth)
    }

    private func bolusOf(_ days: [ApexDailyRecord], _ dayKey: Int) throws -> Double {
        try XCTUnwrap(StatisticsDays.bolusOfDay(days, dayClockSeconds: dayKey))
    }

    func testFirmware625EachDateCountsItsNewestRecordTheOlderOnesUnderItAreCopies() throws {
        let days = try kept("fw625_days", digits: true)
        XCTAssertEqual(days.count, 100)
        for date in Set(days.map { $0.dayClockSeconds }) {
            let newest = try XCTUnwrap(days.first { $0.dayClockSeconds == date })
            XCTAssertEqual(try bolusOf(days, date), newest.bolusUnits, accuracy: 1e-9)
        }
        XCTAssertEqual(try bolusOf(days, day(17, 11)), 8.0, accuracy: 1e-9)
        XCTAssertEqual(try bolusOf(days, day(24, 10)), 3.975, accuracy: 1e-9)
        XCTAssertEqual(try bolusOf(days, day(3, 10)), 18.35, accuracy: 1e-9)
    }

    func testFirmware111ADayWithNoDateIsTheDayAfterTheDayBelowItTheBatteryDeadTwoDaysInBetween() throws {
        let days = try kept("fw111_days", digits: false)
        XCTAssertEqual(try bolusOf(days, day(24, 10)), 10.6, accuracy: 1e-9)
        XCTAssertNil(StatisticsDays.bolusOfDay(days, dayClockSeconds: day(25, 10)))
        XCTAssertEqual(try bolusOf(days, day(26, 10)), 21.2, accuracy: 1e-9)
    }

    func testFirmware111ADayWithNoDateAndThePowerBackTheSameDayBothPartsAreOfThatDay() throws {
        let days = try kept("fw111_days", digits: false)
        // 27.09: 25.25 U to 06:29 and 1.9 U after; 05.10: 9.825 U to 16:51 and 30.425 U after.
        XCTAssertEqual(try bolusOf(days, day(27, 9)), 27.15, accuracy: 1e-9)
        XCTAssertEqual(try bolusOf(days, day(5, 10)), 40.25, accuracy: 1e-9)
    }

    func testFirmware111EveryDayWithADateAndNoneWithNoDateOfItsOwnCountsItsPartsAsTheyAre() throws {
        let days = try kept("fw111_days", digits: false)
        let dates = StatisticsDays.datesOf(days)
        let partsOfLostDays: Set<Int> = [day(27, 9), day(5, 10), day(24, 10)]
        for date in Set(days.filter { $0.hasDate }.map { $0.dayClockSeconds }).subtracting(partsOfLostDays) {
            let parts = days.indices.filter { dates[$0] == date }
            XCTAssertEqual(try bolusOf(days, date), parts.reduce(0.0) { $0 + days[$1].bolusUnits }, accuracy: 1e-6)
        }
    }
}

final class DailyTotalsTests: XCTestCase {

    private let day = 86_400
    private let monday = 1_795_824_000

    private func record(_ index: Int, _ bolus: Double, _ basal: Double, _ tbr: Double, _ dayKey: Int) -> ApexDailyRecord {
        ApexDailyRecord(index: index, bolusUnits: bolus, basalUnits: basal, tbrUnits: tbr, dayClockSeconds: dayKey)
    }

    func testEachDayGivesItsBolusesAndItsBasalWithTheTemporaryBasalsInIt() {
        let days = DailyTotals.days([record(0, 1.5, 2.0, 0.5, monday + day), record(1, 10.0, 12.0, 3.0, monday)])
        XCTAssertEqual(days, [
            DailyTotals.Day(dayClockSeconds: monday + day, bolusUnits: 1.5, basalUnits: 2.5),
            DailyTotals.Day(dayClockSeconds: monday, bolusUnits: 10.0, basalUnits: 15.0)
        ])
        XCTAssertEqual(days[1].totalUnits, 25.0, accuracy: 1e-9)
    }

    func testACopyOfADayIsNotCountedTwice() {
        let days = DailyTotals.days([record(0, 4.0, 6.0, 1.0, monday), record(1, 4.0, 6.0, 1.0, monday)])
        XCTAssertEqual(days, [DailyTotals.Day(dayClockSeconds: monday, bolusUnits: 4.0, basalUnits: 7.0)])
    }

    func testADayWithNoDateIsOfTheDayAfterTheDatedOneBelowIt() {
        // The power was lost on the second day: the day begun at midnight lost its date, and a new one began on top.
        let days = DailyTotals.days([record(0, 1.0, 2.0, 0.0, monday + day), record(1, 3.0, 4.0, 0.5, 0), record(2, 8.0, 9.0, 1.0, monday)])
        XCTAssertEqual(days, [
            DailyTotals.Day(dayClockSeconds: monday + day, bolusUnits: 4.0, basalUnits: 6.5),
            DailyTotals.Day(dayClockSeconds: monday, bolusUnits: 8.0, basalUnits: 10.0)
        ])
    }

    func testNoDaysKeptGivesNothing() {
        XCTAssertEqual(DailyTotals.days([]), [])
    }
}
