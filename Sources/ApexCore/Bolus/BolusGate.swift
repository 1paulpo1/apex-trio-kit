/// Whether the bolus journal has to be read at this heartbeat. The daily statistics say what the
/// pump delivered today by kind, and a bolus that went in since the last heartbeat moves the bolus
/// field. So the journal is read when the bolus field moved, and when a bolus of ours waits for the
/// reconciliation: its picture is held against the records, see `BolusReconciliation`. It is left alone when
/// the field did not move and no bolus of ours waits. The basal and temporary basal fields are only
/// reported, for the log.
///
/// The journal is read all the same when the statistics cannot answer the question: no day kept yet,
/// a new date (the fields started over), or the three fields not adding up to the count of Status
/// V1 beyond one step of the pump (the two are read a pause apart, and a step of basal may fall
/// between). A day with no date that came the same at all three reads is what the pump holds, see
/// `BrokenRecord`, and is taken as it is. Today below the day kept in some field is a day the pump
/// started over after a power loss, see `bolusMovedSinceKept`.
public final class BolusGate {

    private let store: ApexStore
    private let serial: String

    public init(_ store: ApexStore, _ serial: String) {
        self.store = store
        self.serial = serial
    }

    /// The verdict and what it was made from; the moves are nil when there was no kept day of the same date to compare with.
    public struct Decision: Equatable {

        public let read: Bool
        public let reason: String
        public let bolusMovedUnits: Double?
        public let basalMovedUnits: Double?
        public let tbrMovedUnits: Double?
        /// The day's three fields less the count of Status V1, U; nil when the answer had no day.
        public let sumGapUnits: Double?

        public init(
            _ read: Bool, _ reason: String,
            bolusMovedUnits: Double? = nil, basalMovedUnits: Double? = nil, tbrMovedUnits: Double? = nil, sumGapUnits: Double? = nil
        ) {
            self.read = read
            self.reason = reason
            self.bolusMovedUnits = bolusMovedUnits
            self.basalMovedUnits = basalMovedUnits
            self.tbrMovedUnits = tbrMovedUnits
            self.sumGapUnits = sumGapUnits
        }
    }

    public func decide(counterUnits: Double, days: JournalRead<ApexDailyRecord>) -> Decision {
        guard let today = days.answer.entries.first?.record else { return Decision(true, "the statistics came with no day") }
        let gap = today.totalUnits - counterUnits
        guard let kept = keptDay() else { return Decision(true, "no day kept yet", sumGapUnits: gap) }
        if abs(gap) > ApexProtocol.doseScale + ApexProtocol.rounding {
            return Decision(true, "the day's fields do not add up to the count", sumGapUnits: gap)
        }
        if today.dayClockSeconds != kept.dayClockSeconds { return Decision(true, "a new day on the pump", sumGapUnits: gap) }
        if !ApexDailyRecord.holdsKept(today, kept) {
            return Decision(true, "today went back below the day kept: the pump lost its power and started the day over", sumGapUnits: gap)
        }
        let bolus = today.bolusUnits - kept.bolusUnits
        let basal = today.basalUnits - kept.basalUnits
        let tbr = today.tbrUnits - kept.tbrUnits
        func verdict(_ read: Bool, _ reason: String) -> Decision {
            Decision(read, reason, bolusMovedUnits: bolus, basalMovedUnits: basal, tbrMovedUnits: tbr, sumGapUnits: gap)
        }
        if abs(bolus) > ApexProtocol.rounding { return verdict(true, "the bolus field moved") }
        if !BolusAccount(store, serial).openActions().isEmpty { return verdict(true, "a bolus of ours waits for the reconciliation") }
        return verdict(false, "no bolus since the last heartbeat")
    }

    /// How far the bolus field moved since the day kept at the last heartbeat, U. Across the pump's midnight the
    /// kept day is found again among the older days of `days`, and each day after it counts whole, but for
    /// the copies of a day, see `StatisticsDays.counted`. Nil when no day is kept, or the kept day is not in the answer.
    public func bolusMovedSinceKept(_ days: ApexJournalAnswer<ApexDailyRecord>) -> Double? {
        guard let kept = keptDay() else { return nil }
        let newestFirst = days.entries.map { $0.record }
        guard let at = ApexDailyRecord.indexOfKept(newestFirst, kept) else { return nil }
        let above = StatisticsDays.counted(Array(newestFirst.prefix(at))).reduce(0.0) { $0 + $1.bolusUnits }
        return above + newestFirst[at].bolusUnits - kept.bolusUnits
    }

    private func keptDay() -> ApexDailyRecord? {
        StatisticsDays(store, serial).active()
    }
}
