/// The line drawn when the bolus records do not sum to the bolus field of the statistics and no faulty record
/// can take the rest. Everything before the line is taken as it is: the rest is not written, so it is not in
/// IOB, and nothing before the line is checked again. The loop is opened and the user is told; a second line
/// in one day is a serious error of the driver, and the user is asked to tell the developer.
///
/// Only the last line is kept: its moment and the bolus field of its day at that moment. The day of the line
/// is checked from that field, see `WholeJournalDays.checkDays`, and no record stamped before it goes to the
/// host app, see `WholeJournal`. A second line moves it on: nothing adds up, nothing is rolled back.
final class MismatchLine {

    private let store: ApexStore
    private let serial: String

    init(_ store: ApexStore, _ serial: String) {
        self.store = store
        self.serial = serial
    }

    /// The line: drawn at `atMs`, in the pump's day `day` (its clock key), when the bolus field of that day was `fieldUnits` U.
    struct Mark: Equatable {
        let atMs: Int
        let day: Int
        let fieldUnits: Double
    }

    /// The last line drawn; nil when none was.
    func mark() -> Mark? {
        guard let parts = store.state(serial, Self.lineKey)?.split(separator: ";", omittingEmptySubsequences: false),
              parts.count >= 3, let atMs = Int(parts[0]), let day = Int(parts[1]), let field = Double(parts[2]) else { return nil }
        return Mark(atMs: atMs, day: day, fieldUnits: field)
    }

    /// Draw the line at `atMs`: the records from `fromMs` on did not sum to the statistics `newestFirst` by
    /// `units` U. Returns what goes to the host app: the notice, the second one of the day as a serious error,
    /// and the loop opened. Nothing is drawn when the statistics hold no today.
    func draw(fromMs: Int, atMs: Int, units: Double, newestFirst: [ApexDailyRecord]) -> [HostWrite] {
        guard let first = StatisticsDays.datesOf(newestFirst).first, let day = first,
              let field = StatisticsDays.bolusOfDay(newestFirst, dayClockSeconds: day) else { return [] }
        let before = store.state(serial, Self.countKey)?.split(separator: ";", omittingEmptySubsequences: false)
        var count = 1
        if let before, let beforeDay = before.first.flatMap({ Int($0) }), beforeDay == day {
            count = (before.count > 1 ? Int(before[1]) ?? 0 : 0) + 1
        }
        store.putState(serial, Self.lineKey, "\(atMs);\(day);\(field)")
        store.putState(serial, Self.countKey, "\(day);\(count)")
        let kind: NoticeKind = count > 1 ? .journalMismatchAgain : .journalMismatch
        return [.notice(HostWrite.Notice(kind, units: abs(units), atMs: atMs, fromMs: fromMs)), .openLoop]
    }

    private static let lineKey = "bolus_mismatch_line"
    private static let countKey = "bolus_mismatch_count"
}
