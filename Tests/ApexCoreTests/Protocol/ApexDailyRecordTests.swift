import XCTest
@testable import ApexCore

/// Decodes the daily statistics, objects `0x06` and `0x26`. The frame is the one of the protocol
/// document, fed through the real parser so the check bytes are verified with the fields.
final class ApexDailyRecordTests: XCTestCase {

    /// 2026-09-02: 1.000 U bolus, 15.950 U basal, 0.775 U temporary basal, 23 days in the journal.
    private let dayFrame = "AA 12 17 A3 06 00 28 00 7E 02 1F 00 1A 09 02 00 B9 A2"

    private func decode(_ bytes: [UInt8]) -> ApexDailyRecord? {
        ApexDailyRecord.decode(singleFrame(bytes))
    }

    private func day(_ bolus: Double, _ basal: Double, _ tbr: Double, _ dayKey: Int, index: Int = 0) -> ApexDailyRecord {
        ApexDailyRecord(index: index, bolusUnits: bolus, basalUnits: basal, tbrUnits: tbr, dayClockSeconds: dayKey)
    }

    func testADayDecodesToItsThreeKindsOfInsulinAndItsDate() throws {
        let record = try XCTUnwrap(decode(hexToBytes(dayFrame)))
        XCTAssertEqual(record.index, 0)
        XCTAssertEqual(record.bolusUnits, 1.000, accuracy: 1e-9)
        XCTAssertEqual(record.basalUnits, 15.950, accuracy: 1e-9)
        XCTAssertEqual(record.tbrUnits, 0.775, accuracy: 1e-9)
        // The sum is what Status V1 counted that day: raw 709.
        XCTAssertEqual(record.totalUnits, 709 * ApexProtocol.doseScale, accuracy: 1e-9)
        XCTAssertEqual(utcFields(record.dayClockSeconds), [2026, 9, 2, 0, 0, 0])
        XCTAssertTrue(record.hasDate)
    }

    func testTheRecordCountOfTheAnswerIsTheFrames() {
        XCTAssertEqual(singleFrame(hexToBytes(dayFrame)).recordCount, 23)
    }

    func testAnotherObjectIsNotADay() {
        // The same bytes under the temporary basal history object.
        var other = hexToBytes(dayFrame)
        other[4] = ApexProtocol.HistoryOpcode.tbrHistory
        XCTAssertNil(decode(crcMadeGood(other)))
    }

    func testTheNewestDaysReadNamesTheSameDayUnderItsOwnObject() throws {
        var latest = hexToBytes(dayFrame)
        latest[4] = ApexProtocol.HistoryOpcode.latestDailyStats
        latest = crcMadeGood(latest)
        XCTAssertEqual(try XCTUnwrap(decode(latest)), try XCTUnwrap(decode(hexToBytes(dayFrame))))
        XCTAssertTrue(ApexDailyRecord.sameDay(latest, hexToBytes(dayFrame)))
    }

    func testADayWithNoDateIsToldByItsKey() {
        let noDate = ApexResponseFrame(hexToBytes("aa 12 80 a3 26 00 28 00 7e 02 1f 00 00 00 00 00 00 00"))
        XCTAssertEqual(ApexDailyRecord.decode(noDate)?.hasDate, false)
    }

    func testAKeptDayStandsAtTheDayOfItsDate() {
        let today = utcKey(2026, 11, 11)
        let yesterday = utcKey(2026, 11, 10)
        let kept = day(1.0, 5.0, 0.5, today)
        let answer = [day(1.5, 5.2, 0.5, today), day(3.0, 20.0, 1.0, yesterday, index: 1)]
        XCTAssertEqual(ApexDailyRecord.indexOfKept(answer, kept), 0)
        XCTAssertNil(ApexDailyRecord.indexOfKept([day(3.0, 20.0, 1.0, yesterday)], kept))
    }

    func testAKeptDayThatLostItsDateGoesOnInTheDayWithNoDateUnderTheNewOne() {
        let today = utcKey(2026, 11, 11)
        let noDate = utcKey(2000, 0, 0)
        let kept = day(1.0, 5.0, 0.5, today)
        // The pump lost its power: a new day of the same date started from nothing, the kept one lost its date.
        let afterPowerLoss = [day(0.0, 0.1, 0.0, today), day(1.0, 5.1, 0.5, noDate, index: 1)]
        XCTAssertEqual(ApexDailyRecord.indexOfKept(afterPowerLoss, kept), 1)
        // The day of the date went back and the day under it holds less than the kept one: not found.
        let wentBack = [day(0.0, 0.1, 0.0, today), day(0.5, 5.1, 0.5, noDate, index: 1)]
        XCTAssertNil(ApexDailyRecord.indexOfKept(wentBack, kept))
    }

    /// The daily-statistics answer at the same break: slot 0 is 14.12 with a 6.4 U bolus
    /// field, slot 1 carries a month-09 date.
    func testTheAnswerOf20261214Decode() throws {
        let today = try XCTUnwrap(ApexDailyRecord.decode(ApexResponseFrame(hexToBytes(
            "AA 12 64 A3 26 00 00 01 00 00 01 00 1A 0C 0E 00 74 69"))))
        XCTAssertEqual(today.bolusUnits, 6.4, accuracy: 1e-9)
        XCTAssertEqual(today.dayClockSeconds, UtcClock.seconds(year: 2026, month: 12, day: 14))

        let older = try XCTUnwrap(ApexDailyRecord.decode(ApexResponseFrame(hexToBytes(
            "AA 12 64 A3 26 01 19 03 75 02 00 00 1A 09 0C 00 4C 24"))))
        XCTAssertEqual(older.bolusUnits, 19.825, accuracy: 1e-9)
        XCTAssertEqual(older.dayClockSeconds, UtcClock.seconds(year: 2026, month: 9, day: 12))
    }
}
