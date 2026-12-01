/// One day of the pump's daily statistics: what it delivered that day as boluses, as scheduled
/// basal and under temporary basals. The three add up to the pump's count of insulin delivered
/// today in Status V1, and this is the only place where that count is split. The newest day comes
/// first. Read at every heartbeat, two answers in a row tell how much went in between them, by kind.
///
/// A day with no date is not a broken cell: the pump keeps days counted while its clock was unset,
/// and they come the same at every read, moving down the ring as days pass. A read made again tells
/// them from a broken cell.
public struct ApexDailyRecord: Equatable, Hashable {

    /// Position in the answer, 0 the newest day.
    public let index: Int
    /// Given as boluses this day, U. Grows as a bolus is delivered, not when it is ordered.
    public let bolusUnits: Double
    /// Given as scheduled basal this day, U. Stands still while a temporary basal runs.
    public let basalUnits: Double
    /// Given under temporary basals this day, U: all of it, not the difference to the schedule.
    public let tbrUnits: Double
    /// The day: the pump's calendar date as a key, seconds of its midnight on a UTC calendar.
    public let dayClockSeconds: Int

    public init(index: Int, bolusUnits: Double, basalUnits: Double, tbrUnits: Double, dayClockSeconds: Int) {
        self.index = index
        self.bolusUnits = bolusUnits
        self.basalUnits = basalUnits
        self.tbrUnits = tbrUnits
        self.dayClockSeconds = dayClockSeconds
    }

    /// The three kinds together: what Status V1 counts as delivered today.
    public var totalUnits: Double { bolusUnits + basalUnits + tbrUnits }

    /// False for a day the pump keeps with no date: three zero bytes read as a day before the year 2000.
    public var hasDate: Bool { dayClockSeconds >= Self.year2000Seconds }

    enum Offset {

        static let bolus = 2
        static let basal = 4
        static let tbr = 6
        static let date = 8
    }

    public static let recordSize = 18

    /// 01.01.2000 00:00 UTC, seconds.
    private static let year2000Seconds = 946_684_800

    /// The newest-days read and the whole journal name the same record under different objects.
    public static func decode(_ frame: ApexResponseFrame) -> ApexDailyRecord? {
        let type = frame.objectType
        if type != ApexProtocol.HistoryOpcode.latestDailyStats && type != ApexProtocol.HistoryOpcode.dailyStats { return nil }
        if frame.raw.count < recordSize { return nil }
        return ApexDailyRecord(
            index: frame.recordIndex,
            bolusUnits: Double(frame.u16le(Offset.bolus)) * ApexProtocol.doseScale,
            basalUnits: Double(frame.u16le(Offset.basal)) * ApexProtocol.doseScale,
            tbrUnits: Double(frame.u16le(Offset.tbr)) * ApexProtocol.doseScale,
            dayClockSeconds: ApexStamp.daySeconds(frame, Offset.date)
        )
    }

    /// Where a day kept from an earlier answer stands in `newestFirst`: the day of its date. When
    /// the pump lost its power, the day it was counting lost its date, and a new day of the same
    /// date started from nothing above it. Such a new day holds less than the kept one in some
    /// field, and the kept day goes on in the day with no date right under it, which holds at
    /// least the kept fields. Nil when the kept day is not in the answer, or the day of its date
    /// went back and no such day stands under it.
    public static func indexOfKept(_ newestFirst: [ApexDailyRecord], _ kept: ApexDailyRecord) -> Int? {
        guard let at = newestFirst.firstIndex(where: { $0.hasDate && $0.dayClockSeconds == kept.dayClockSeconds }) else {
            return nil
        }
        if holdsKept(newestFirst[at], kept) { return at }
        guard at + 1 < newestFirst.count else { return nil }
        let cut = newestFirst[at + 1]
        return !cut.hasDate && holdsKept(cut, kept) ? at + 1 : nil
    }

    /// Two frames carry the same day: its fields and date, whatever its position in the answer, its object byte and its CRC.
    public static func sameDay(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        identity(a) == identity(b)
    }

    private static func identity(_ raw: [UInt8]) -> [UInt8] {
        let start = ApexResponseFrame.indexOffset + 1
        guard raw.count >= start else { return [] }
        return Array(raw[start..<max(raw.count - ApexResponseFrame.crcBytes, start)])
    }

    /// `day` holds at least what `kept` held in every field: the same day counted on.
    public static func holdsKept(_ day: ApexDailyRecord, _ kept: ApexDailyRecord) -> Bool {
        day.bolusUnits >= kept.bolusUnits - ApexProtocol.rounding &&
            day.basalUnits >= kept.basalUnits - ApexProtocol.rounding &&
            day.tbrUnits >= kept.tbrUnits - ApexProtocol.rounding
    }
}
