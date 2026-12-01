/// The key of a bolus row in the host app, made from the pump's record itself: the minute of its stamp,
/// what it asked for, what it delivered, and the repeat, the count of records with the same three before
/// it in the journal. The same record always gives the same key: after a long break, a new phone or a
/// lost driver base the row lays over itself. Our record number and the time of reading are not in it.
/// The seconds of the stamp are not either: the pump may write them again.
///
/// Read in decimal: minute since 2000, then 5 digits asked, 5 digits delivered, 1 digit repeat.
public enum BolusKey {

    /// The three parts of the key that come from the record; two records with the same ones differ by their repeat.
    public struct Same: Hashable {
        public let minute: Int
        public let asked: Int
        public let delivered: Int
    }

    public static func sameAs(_ record: ApexBolusRecord) -> Same {
        Same(minute: floorDiv(record.clockSeconds, minuteSeconds), asked: record.rawRequested, delivered: record.rawDelivered)
    }

    /// The key of `record`, the `repeatCount`th of its kind in the journal.
    public static func of(_ record: ApexBolusRecord, repeatCount: Int) -> Int {
        let same = sameAs(record)
        let sinceStart = floorMod(same.minute - startMinute, minutesKept)
        return ((sinceStart * rawSlot + same.asked % rawSlot) * rawSlot + same.delivered % rawSlot) * repeatSlot + min(repeatCount, repeatSlot - 1)
    }

    private static let minuteSeconds = 60
    /// 2000-01-01 00:00 on the stamp's calendar, in minutes: the pump's years start there.
    private static let startMinute = 946_684_800 / minuteSeconds
    /// Raw amounts take 5 digits each, the repeat 1: the minute keeps the rest of a 64 bit number.
    private static let rawSlot = 100_000
    private static let repeatSlot = 10
    /// About 170 years of minutes: every stamp a pump writes fits, a broken one is folded in.
    private static let minutesKept = 90_000_000
}
