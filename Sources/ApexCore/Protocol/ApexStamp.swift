/// The stamp of a record: six bytes, year to second, or three for a date. Pumps write the numbers
/// in one of two forms by their protocol: a 4.10 pump as decimal digits, the byte 0x25 for 25, a
/// newer one plain, each byte the number, see `ApexVersion.stampsInDigits`. The form is set for
/// the link when the version is read, and cleared when the version is forgotten or the pump state
/// is reset, see `digits`; every record of the pump reads in it, the
/// copies kept in the store too, since they are of the same pump.
///
/// A stamp that does not read in the form, a byte that is not two digits, is read plain, as it
/// stands: that is a broken record, or a day the pump keeps with no date, and the reconciliation tells
/// which.
///
/// Status V1 does not come through here: its clock is plain on every protocol.
public enum ApexStamp {

    /// True when the pump on the link writes its stamps as decimal digits. Set when the version is read
    /// and cleared when it is forgotten or the pump state is reset, on the queue of the exchange, and read there.
    @Atomic public static var digits = false

    /// Six bytes at `responseDataOffset` as whole seconds on a UTC calendar: the pump's wall clock as a key.
    public static func clockSeconds(_ frame: ApexResponseFrame, _ responseDataOffset: Int) -> Int {
        read((0..<clockBytes).map { frame.byteAt(responseDataOffset + $0) })
    }

    /// Three bytes at `responseDataOffset`, a date, as the seconds of that day's midnight on a UTC calendar.
    public static func daySeconds(_ frame: ApexResponseFrame, _ responseDataOffset: Int) -> Int {
        read((0..<dateBytes).map { frame.byteAt(responseDataOffset + $0) })
    }

    private static func read(_ plain: [Int]) -> Int {
        let fields = digits ? digitsOf(plain) ?? plain : plain
        return keyOf(inRange(fields) ? fields : plain)
    }

    /// Each byte read as two decimal digits; nil when a byte is not two digits.
    private static func digitsOf(_ plain: [Int]) -> [Int]? {
        if plain.contains(where: { $0 >> 4 > 9 || $0 & 0x0F > 9 }) { return nil }
        return plain.map { ($0 >> 4) * 10 + ($0 & 0x0F) }
    }

    private static func inRange(_ fields: [Int]) -> Bool {
        guard (1...12).contains(fields[month]), (1...31).contains(fields[day]) else { return false }
        return fields.count == dateBytes || (fields[hour] <= 23 && fields[minute] <= 59 && fields[second] <= 59)
    }

    /// Year (+2000), month, day and, when given, hour, minute, second as whole seconds on a UTC calendar.
    private static func keyOf(_ fields: [Int]) -> Int {
        if fields.count == dateBytes {
            return UtcClock.seconds(year: 2000 + fields[year], month: fields[month], day: fields[day])
        }
        return UtcClock.seconds(
            year: 2000 + fields[year], month: fields[month], day: fields[day],
            hour: fields[hour], minute: fields[minute], second: fields[second]
        )
    }

    private static let clockBytes = 6
    private static let dateBytes = 3
    private static let year = 0
    private static let month = 1
    private static let day = 2
    private static let hour = 3
    private static let minute = 4
    private static let second = 5
}
