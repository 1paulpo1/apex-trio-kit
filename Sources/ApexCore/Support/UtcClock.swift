/// Calendar arithmetic on a UTC calendar, in whole seconds. The pump's wall clock is kept as a key:
/// its fields read as if they were UTC. No time zone and no Foundation calendar take part.
public enum UtcClock {

    public struct Fields: Equatable {
        public let year: Int
        public let month: Int
        public let day: Int
        public let hour: Int
        public let minute: Int
        public let second: Int

        public init(year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0, second: Int = 0) {
            self.year = year
            self.month = month
            self.day = day
            self.hour = hour
            self.minute = minute
            self.second = second
        }
    }

    public static let secondsPerDay = 86_400

    /// The fields as whole seconds since 1970. A field out of its range rolls over into the next one:
    /// month 0 is December of the year before, day 0 is the last day of the month before. A broken
    /// stamp so still reads as a moment, the same one every time.
    public static func seconds(year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0, second: Int = 0) -> Int {
        let monthFromZero = month - 1
        let wholeYear = year + floorDiv(monthFromZero, 12)
        let wholeMonth = floorMod(monthFromZero, 12) + 1
        let days = daysFromCivil(year: wholeYear, month: wholeMonth, day: 1) + (day - 1)
        return days * secondsPerDay + hour * 3600 + minute * 60 + second
    }

    /// The calendar fields of whole seconds since 1970.
    public static func fields(_ seconds: Int) -> Fields {
        let days = floorDiv(seconds, secondsPerDay)
        let inDay = floorMod(seconds, secondsPerDay)
        let date = civilFromDays(days)
        return Fields(
            year: date.year, month: date.month, day: date.day,
            hour: inDay / 3600, minute: inDay % 3600 / 60, second: inDay % 60
        )
    }

    /// Days since 1970-01-01 of a date of the Gregorian calendar; [month] 1...12.
    static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = floorDiv(y, 400)
        let yearOfEra = y - era * 400
        // March is month 0 here, so the leap day is the last day of the year.
        let monthFromMarch = (month + 9) % 12
        let dayOfYear = (153 * monthFromMarch + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    static func civilFromDays(_ days: Int) -> (year: Int, month: Int, day: Int) {
        let z = days + 719_468
        let era = floorDiv(z, 146_097)
        let dayOfEra = z - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let monthFromMarch = (5 * dayOfYear + 2) / 153
        let day = dayOfYear - (153 * monthFromMarch + 2) / 5 + 1
        let month = monthFromMarch < 10 ? monthFromMarch + 3 : monthFromMarch - 9
        let year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0)
        return (year, month, day)
    }

}
