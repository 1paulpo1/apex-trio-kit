import XCTest
@testable import ApexCore

/// The calendar arithmetic is checked against Foundation's Gregorian calendar and against known
/// moments, so that the other tests can use it as their ruler.
final class UtcClockTests: XCTestCase {

    private var gregorianUtc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    func testKnownMoments() {
        XCTAssertEqual(UtcClock.seconds(year: 1970, month: 1, day: 1), 0)
        XCTAssertEqual(UtcClock.seconds(year: 2000, month: 1, day: 1), 946_684_800)
        XCTAssertEqual(UtcClock.seconds(year: 2026, month: 8, day: 21, hour: 14, minute: 37, second: 2), 1_787_323_022)
    }

    func testEveryDayOfThePumpsCenturyAgreesWithFoundation() {
        let calendar = gregorianUtc
        var seconds = UtcClock.seconds(year: 1999, month: 1, day: 1, hour: 13, minute: 7, second: 59)
        let end = UtcClock.seconds(year: 2101, month: 1, day: 1)
        while seconds < end {
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date(timeIntervalSince1970: TimeInterval(seconds)))
            let fields = UtcClock.fields(seconds)
            XCTAssertEqual(
                [fields.year, fields.month, fields.day, fields.hour, fields.minute, fields.second],
                [parts.year!, parts.month!, parts.day!, parts.hour!, parts.minute!, parts.second!]
            )
            XCTAssertEqual(
                UtcClock.seconds(year: fields.year, month: fields.month, day: fields.day, hour: fields.hour, minute: fields.minute, second: fields.second),
                seconds
            )
            seconds += UtcClock.secondsPerDay
        }
    }

    func testAFieldOutOfItsRangeRollsOver() {
        // Month 0 and day 0 of the year 2000: the day before the first of December 1999.
        XCTAssertEqual(UtcClock.seconds(year: 2000, month: 0, day: 0), UtcClock.seconds(year: 1999, month: 11, day: 30))
        // Month 13 is January of the next year, day 32 of January the first of February.
        XCTAssertEqual(UtcClock.seconds(year: 2025, month: 13, day: 1), UtcClock.seconds(year: 2026, month: 1, day: 1))
        XCTAssertEqual(UtcClock.seconds(year: 2026, month: 1, day: 32), UtcClock.seconds(year: 2026, month: 2, day: 1))
        // Hour 24 is the next day.
        XCTAssertEqual(UtcClock.seconds(year: 2026, month: 1, day: 1, hour: 24), UtcClock.seconds(year: 2026, month: 1, day: 2))
    }

    func testAMomentBefore1970ReadsBack() {
        let fields = UtcClock.fields(-1)
        XCTAssertEqual([fields.year, fields.month, fields.day, fields.hour, fields.minute, fields.second], [1969, 12, 31, 23, 59, 59])
    }
}
