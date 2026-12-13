/// A faulty cell: a record that comes the same at every read and that the pump cannot have written so, see
/// `implausible`, or that stands out of place, see `Suspicion`. Its dose is not taken: the statistics give it,
/// see `give`, and it stands in the middle of its window, see `middle`. The same rules serve the reconciliation
/// at the heartbeat (`BolusReconciliation`) and a whole journal (`WholeJournal`): they differ only in what they
/// hold the records against, the move of the statistics since the last heartbeat, or whole days. The records of
/// the pump are what was done; our own picture of a bolus only finds its record and sets the most it may take.
public enum FaultyCell {

    /// How much a record looks like a faulty cell. The order is the order of suspicion.
    public enum Suspicion: Int, Comparable {

        /// The pump can have written it so: it goes as it is.
        case sound = 0
        /// Stamped before a record below it. A zone move can do that; a faulty cell can too, a new record
        /// written over the date of an old one. Its dose is held against the statistics.
        case outOfPlace = 1
        /// The pump cannot have written it so, see `implausible`: its dose is not taken, the statistics give it.
        case faulty = 2

        public static func < (a: Suspicion, b: Suspicion) -> Bool {
            a.rawValue < b.rawValue
        }
    }

    /// How `bolus`, stamped at `atMs`, looks; `belowMs`: the latest sound record below it, nil when none.
    public static func suspicion(_ bolus: ApexBolusRecord, atMs: Int, belowMs: Int?, reservoir: Double?, nowMs: Int) -> Suspicion {
        if implausible(bolus, atMs: atMs, reservoir: reservoir, nowMs: nowMs) { return .faulty }
        if let belowMs, atMs < belowMs { return .outOfPlace }
        return .sound
    }

    /// A record the pump cannot have written: no date or nothing delivered (it came so at every read, see
    /// `BrokenRecord`), stamped in the future, above the reservoir, or more delivered than asked.
    public static func implausible(_ bolus: ApexBolusRecord, atMs: Int, reservoir: Double?, nowMs: Int) -> Bool {
        bolus.flickers || atMs > nowMs + ApexClock.stampAheadMs ||
            aboveReservoir(bolus.totalDeliveredUnits, reservoir) || bolus.deliveredAboveAsked
    }

    /// More than the reservoir held; never true before the first status.
    public static func aboveReservoir(_ units: Double, _ reservoir: Double?) -> Bool {
        guard let reservoir else { return false }
        return units > reservoir + ApexProtocol.rounding
    }

    /// Where a faulty record stands: the middle of the window between the sound records around it, so that its
    /// insulin stays where it went in. A window turned inside out (the record above came stamped earlier) is
    /// taken at its end.
    public static func middle(fromMs: Int, toMs: Int) -> Int {
        fromMs <= toMs ? (fromMs + toMs) / 2 : toMs
    }

    /// Where the row of our bolus starts before the statistics set it: what the pump showed when its last
    /// word was seen and it gave less than ordered, else the order, see `BolusAccount.seenRow`.
    public static func startUnits(_ action: Action, _ account: BolusAccount) -> Double {
        account.seenRow(action)?.amountUnits ?? action.amount
    }

    /// Give `rest`, U, to the rows `units` in their order: each moves by what is left, between 0 and its
    /// ceiling. Returns what none could take. The statistics give only a sum: how it was shared among
    /// several faulty records is not known, so the first one takes all it can, and IOB holds the whole sum.
    public static func give(_ units: inout [Double], ceilings: [Double], rest: Double) -> Double {
        var left = rest
        for index in units.indices {
            if abs(left) < ApexProtocol.halfStep { return 0.0 }
            let was = units[index]
            units[index] = ApexProtocol.signedOnStep(min(max(was + left, 0.0), ceilings[index]))
            left = ApexProtocol.signedOnStep(left - (units[index] - was))
        }
        return abs(left) < ApexProtocol.halfStep ? 0.0 : left
    }

    /// The ceiling of a row that has none: any dose. Not `greatestFiniteMagnitude`, so that the
    /// rounding to the pump's step stays inside a whole number.
    public static let noCeiling = 1_000_000.0

    /// The notice of one row: our bolus the statistics changed with no record of its own; a faulty record or a
    /// row of ours the statistics changed, with its dose; a faulty record left at nothing, as unknown, unless
    /// `sharedOn` another faulty record of the same span, which tells it, see `sharedNotice`. Nil when the row
    /// is sound and stands as it came.
    public static func notice(faulty: Bool, ours: Bool, hasRecord: Bool, units: Double, atMs: Int, sharedOn: Bool) -> HostWrite.Notice? {
        let some = units >= ApexProtocol.halfStep
        if !faulty { return nil }
        if ours && !hasRecord { return HostWrite.Notice(.oursNoRecord, units: units, atMs: atMs) }
        if some || ours { return HostWrite.Notice(.journalFault, units: units, atMs: atMs) }
        if sharedOn { return nil }
        return HostWrite.Notice(.journalFaultUnknown, atMs: atMs)
    }

    /// More than one faulty record shared a sum: the user is told the first one took it all, `units` at `atMs`.
    public static func sharedNotice(faultyCount: Int, units: Double, atMs: Int) -> HostWrite.Notice? {
        faultyCount > 1 ? HostWrite.Notice(.faultsShared, units: units, atMs: atMs) : nil
    }
}
