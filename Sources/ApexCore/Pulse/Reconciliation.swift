/// The reconciliation: the pump's new picture against the status kept at the last one that succeeded.
/// The status kept is today's day of the daily statistics, see `BolusGate`. Every row of the day was
/// matched to it. The status is kept only when a reconciliation succeeds, and the next one compares
/// with it.
///
/// - First, always, right after Status V1 and before anything else is read: is a bolus running, see
///   `quietStatus`. On a running bolus there is no reconciliation: nothing more is read, nothing is
///   settled and nothing is kept, and the next heartbeat compares with the same status kept. Nothing is
///   read around our own bolus, see `BolusCommand`: its picture waits for this reconciliation.
/// - No status kept yet (a new link, the reference points dropped). With no bolus running,
///   the journal is settled and the picture is the first status kept; the comparison of the day starts
///   from it. A bolus running then: nothing is kept.
/// - Any other heartbeat: the new records of the bolus journal are settled and held against how the
///   bolus field of the statistics moved since the status kept, see `BolusReconciliation`. No bolus runs,
///   so every record is written: the rows must sum to the move, and a difference is a fault.
///
/// Only a reconciliation that succeeded keeps the status, moves the basal period, see
/// `BasalPeriodKeeper`, and is shown as the comparison of the day. The temporary basal part is settled
/// at every reconciliation, after the boluses, see `TbrReconciliation`.
public final class Reconciliation {

    private let log: ApexLog
    private let store: ApexStore
    private let bolusReconciliation: BolusReconciliation
    private let tbrReconciliation: TbrReconciliation
    private let periodKeeper: BasalPeriodKeeper
    private let runningBolus: RunningBolus
    private let carrier: HostCarrier
    private let preferences: ApexPreferences
    private let trace: ApexTrace

    public init(
        _ log: ApexLog, _ store: ApexStore, _ bolusReconciliation: BolusReconciliation, _ tbrReconciliation: TbrReconciliation,
        _ periodKeeper: BasalPeriodKeeper, _ runningBolus: RunningBolus, _ carrier: HostCarrier,
        _ preferences: ApexPreferences, _ trace: ApexTrace
    ) {
        self.log = log
        self.store = store
        self.bolusReconciliation = bolusReconciliation
        self.tbrReconciliation = tbrReconciliation
        self.periodKeeper = periodKeeper
        self.runningBolus = runningBolus
        self.carrier = carrier
        self.preferences = preferences
        self.trace = trace
    }

    /// The first step of every reconciliation, right after Status V1 `card` is read and before anything else:
    /// is a bolus running, see `RunningBolus`. Nil when one runs: no reconciliation, nothing more is read
    /// or kept. Else the last Status V1 the check read: the picture goes on from it.
    public func quietStatus(_ serial: String, _ card: ApexPumpState.StatusCard) -> ApexPumpState.StatusCard? {
        let start = !hasStatusKept(serial)
        if let quiet = runningBolus.quietStatus(card, why: start ? "the start, no status kept yet" : "the heartbeat") { return quiet }
        log.info("Apex: a bolus runs: no reconciliation, nothing more is read, the next heartbeat compares with the same status")
        trace.event(.state, "reconciliation", ["state": "none", "why": "bolus_runs", "start": start])
        return nil
    }

    /// What came of a reconciliation: `picture` is the one the status was kept by; `succeeded` false when nothing
    /// was kept. `told`: the line drawn, told once the reconciliation is kept, see `run`.
    public struct Result {

        public let picture: PumpPicture
        public let succeeded: Bool
        public let told: [HostWrite]

        public init(picture: PumpPicture, succeeded: Bool, told: [HostWrite] = []) {
            self.picture = picture
            self.succeeded = succeeded
            self.told = told
        }
    }

    /// Reconcile `picture`. `withPeriod` false for the start before a command, off the heartbeats: the
    /// basal period waits for its heartbeat, so that its bounds stay on the heartbeats. One transaction of the
    /// store: a reconciliation that breaks on an error keeps nothing in the driver's base, see `CodeFault`.
    /// The line drawn, its notice and the loop opened, is told only after that: a reconciliation cut short keeps
    /// no line and tells none, and the next one draws it again and tells it once.
    public func run(_ serial: String, _ picture: PumpPicture, offsetMs: Int, withPeriod: Bool = true) throws -> Result {
        do {
            let result = try store.transaction { try settle(serial, picture, offsetMs: offsetMs, withPeriod: withPeriod, forceWhole: false) }
            // Cleared on a successful reconciliation only: a nil settle leaves the count standing.
            if result.succeeded { bolusReconciliation.clearWholeBreaks(serial: serial) }
            for write in result.told { carrier.carry(write, serial: serial) }
            return result
        } catch let fault as CodeFaultError {
            let count = bolusReconciliation.noteWholeBreak(serial: serial)
            guard count >= BolusReconciliation.wholeBreakLimit else { throw fault }
            log.warn("Apex: the bolus journal broke the reconciliation \(count) times with the same records: it is taken whole as new")
            let result = try store.transaction { try settle(serial, picture, offsetMs: offsetMs, withPeriod: withPeriod, forceWhole: true) }
            if result.succeeded { bolusReconciliation.clearWholeBreaks(serial: serial) }
            for write in result.told { carrier.carry(write, serial: serial) }
            return result
        }
    }

    private func settle(_ serial: String, _ picture: PumpPicture, offsetMs: Int, withPeriod: Bool, forceWhole: Bool) throws -> Result {
        // The statistics are what everything is held against, and they show every step the motor gave today:
        // an answer with no day is not what the pump holds. Nothing is settled, the next heartbeat reads again.
        if picture.days.answer.entries.isEmpty { return notReconciled(picture, "statistics_no_day") }
        // Before the status is kept below: the refill is told once, whether the journal settles or not.
        let refill = refillWrite(serial, picture)
        if picture.start { dropClockLogAhead(serial) }
        var checked: BolusReconciliation.Settled?
        if let boluses = picture.boluses {
            checked = try bolusReconciliation.settle(
                serial, boluses.answer, days: picture.days.answer, offsetMs: offsetMs, nowMs: picture.readAtMs,
                comparedAtMs: picture.heartbeatAtMs, allDays: picture.start, forceWhole: forceWhole
            )
        }
        tbrReconciliation.settle(
            serial, picture.status, facts: picture.tbr, offsetMs: offsetMs, boundMs: ApexClock.minuteStart(picture.heartbeatAtMs)
        )
        if picture.boluses != nil && checked == nil { return notReconciled(picture, "journal_not_settled", told: refill) }
        StatisticsDays(store, serial).keepReconciled(picture.days.answer, readAtMs: picture.readAtMs, closedToo: picture.start)
        if withPeriod { periodKeeper.onHeartbeat(serial, picture) }
        trace.event(.state, "reconciliation", ["state": "succeeded", "at": picture.heartbeatAtMs])
        return Result(picture: picture, succeeded: true, told: refill + (checked?.told ?? []))
    }

    /// At the start: no line of the clock log may have counted more bolus records than the driver, see `ApexClock.dropLogAhead`.
    private func dropClockLogAhead(_ serial: String) {
        let topSeq = BolusCells(store, serial).topSeq()
        let dropped = ApexClock.dropLogAhead(store, serial, topSeq: topSeq)
        if dropped == 0 { return }
        log.warn("Apex: \(dropped) line(s) of the clock log counted more than \(topSeq) bolus records, they are dropped")
        trace.event(.state, "clock_log_ahead", ["dropped": dropped, "topSeq": topSeq])
    }

    private func notReconciled(_ picture: PumpPicture, _ why: String, told: [HostWrite] = []) -> Result {
        log.info("Apex: no reconciliation at the heartbeat of \(picture.heartbeatAtMs), \(why): the status is not kept, the next one compares with the same status")
        trace.event(.state, "reconciliation", ["state": "none", "why": why, "at": picture.heartbeatAtMs])
        return Result(picture: picture, succeeded: false, told: told)
    }

    /// The insulin change, when the reservoir grew by `ApexConst.refillMinUnits` or more since the status kept.
    /// The pump only takes insulin out, and a refill is done on the pump alone: the growth is all the driver sees
    /// of it, at this heartbeat. Only when the user turned it on.
    private func refillWrite(_ serial: String, _ picture: PumpPicture) -> [HostWrite] {
        if !preferences.refillEvent { return [] }
        guard let before = TbrReconciliation.lastOf(store, serial)?.status.reservoirUnits else { return [] }
        let now = picture.status.status.reservoirUnits
        if now - before < ApexConst.refillMinUnits { return [] }
        return [.refill(HostWrite.Refill(atMs: picture.heartbeatAtMs, fromUnits: before, toUnits: now))]
    }

    /// True when a status is kept to compare with: a day of the statistics.
    public func hasStatusKept(_ serial: String) -> Bool {
        StatisticsDays(store, serial).active() != nil
    }
}

/// A reconciliation that broke on an error of the driver's own code. The pump's answers are read again until two
/// reads are the same, so what broke it is what the pump holds: the next heartbeat breaks the same way, until the
/// journal moves on or the code is mended. The reconciliation writes nothing to the driver's base, see
/// `Reconciliation`; no command of ours goes while the fault stands, see `HeartbeatTick.startIfNeeded`; the user
/// is told until a reconciliation succeeds, and the log keeps the error and the raw answers it broke on.
public final class CodeFault {

    private let log: ApexLog
    private let notifier: ApexNotifier

    public init(_ log: ApexLog, _ notifier: ApexNotifier) {
        self.log = log
        self.notifier = notifier
    }

    @Atomic private var isStanding = false
    /// True until a reconciliation succeeded since the app started: a word of an app that ran before may still be shown.
    @Atomic private var wordMayStand = true

    /// True from a reconciliation that broke until one succeeds.
    public var standing: Bool { isStanding }

    /// `block`, or `broken` when it breaks on an error of the code; `picture` gives what was read, for the log.
    public func guarded<Value>(broken: Value, picture: () -> PumpPicture?, _ block: () throws -> Value) -> Value {
        do {
            return try block()
        } catch {
            tell(error, picture())
            return broken
        }
    }

    /// A reconciliation succeeded: the fault is over.
    public func clear() {
        if !isStanding && !wordMayStand { return }
        if isStanding { log.info("Apex: a reconciliation succeeded again, the error of the driver is over") }
        isStanding = false
        wordMayStand = false
        notifier.dismiss(.codeFault)
    }

    private func tell(_ error: Error, _ picture: PumpPicture?) {
        log.error("Apex: the reconciliation broke on an error of the driver, nothing of it is kept: \(error)")
        for entry in picture?.boluses?.answer.entries ?? [] {
            log.error("Apex: bolus journal it broke on: \(ApexFrame.hex(entry.frame.raw))")
        }
        for entry in picture?.days.answer.entries ?? [] {
            log.error("Apex: daily statistics it broke on: \(ApexFrame.hex(entry.frame.raw))")
        }
        if isStanding { return }
        isStanding = true
        notifier.post(.codeFault, detail: "the reconciliation broke on an error of the driver: \(error)", urgent: true)
    }
}

/// The first reconciliation since the app started, tried until it succeeds: no command of ours goes before it, see
/// `HeartbeatTick.startIfNeeded`. A start that does not pass, the pump not answering or its answers not whole,
/// is tried again at every heartbeat and before every command. After `toldAfter` tries in a row the user is
/// told that the loop gives no bolus, until a start succeeds. A running bolus is not a try.
public final class StartTries {

    private let log: ApexLog
    private let notifier: ApexNotifier
    @Atomic private var failedCount = 0

    public init(_ log: ApexLog, _ notifier: ApexNotifier) {
        self.log = log
        self.notifier = notifier
    }

    /// A start that did not pass.
    public func failed() {
        let count = failedCount + 1
        failedCount = count
        log.warn("Apex: the first reconciliation since the app started did not pass, try \(count) in a row")
        if count == Self.toldAfter {
            notifier.post(.startFailed, detail: "the first reconciliation did not pass \(count) times in a row", urgent: true)
        }
    }

    /// The start succeeded.
    public func done() {
        if failedCount >= Self.toldAfter { notifier.dismiss(.startFailed) }
        failedCount = 0
    }

    public static let toldAfter = 3
}
