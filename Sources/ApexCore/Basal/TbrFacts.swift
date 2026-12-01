/// What a reconciliation knows of the temporary basal beyond the status: the last finished one
/// (0x0B), when it was read, see `TbrGate`. Read by `TbrFactsReader`, settled by `TbrReconciliation`.
public struct TbrFacts: Equatable {

    /// How and when the last finished temporary basal ended; nil when it was not read, or none finished since a reset.
    public let end: End?
    /// The last finished temporary basal was read.
    public let endAsked: Bool

    public init(end: End?, endAsked: Bool) {
        self.end = end
        self.endAsked = endAsked
    }

    /// The temporary basal a status shows running: its start is the minute worked out from the status.
    public struct Running: Equatable {

        /// The start of its minute, the pump's wall clock as a key, see `ApexStamp`.
        public let startClockSeconds: Int
        /// U/h, or the percentage, by `mode`.
        public let rate: Double
        public let mode: Int
        public let durationMinutes: Int

        public init(startClockSeconds: Int, rate: Double, mode: Int, durationMinutes: Int) {
            self.startClockSeconds = startClockSeconds
            self.rate = rate
            self.mode = mode
            self.durationMinutes = durationMinutes
        }

        /// The same temporary basal as `other`: the same rate, mode, length and start minute.
        public func sameAs(_ other: Running) -> Bool {
            ApexProtocol.sameDose(rate, other.rate) && mode == other.mode && durationMinutes == other.durationMinutes &&
                TbrFacts.sameStatusStart(startClockSeconds, other.startClockSeconds)
        }

        /// What runs, with its unit, for logs.
        public var text: String { "\(rate) U/h for \(durationMinutes) min since key \(startClockSeconds)" }
    }

    /// The last finished temporary basal.
    public struct End: Equatable {

        public let startClockSeconds: Int
        public let rate: Double?
        public let percent: Int?
        public let durationMinutes: Int
        public let endClockSeconds: Int
        /// It ran for its whole length.
        public let completed: Bool
        /// How it ended, for logs.
        public let resultText: String

        public init(
            startClockSeconds: Int, rate: Double?, percent: Int?, durationMinutes: Int, endClockSeconds: Int,
            completed: Bool, resultText: String
        ) {
            self.startClockSeconds = startClockSeconds
            self.rate = rate
            self.percent = percent
            self.durationMinutes = durationMinutes
            self.endClockSeconds = endClockSeconds
            self.completed = completed
            self.resultText = resultText
        }

        /// What it was started at, with its unit, for logs.
        public var amountAsked: String { ApexTbrFields.amountText(rate: rate, percent: percent) }

        /// This record is the temporary basal `running` a status showed: the same rate or percentage, mode,
        /// length and start minute. Any field apart, it is another one: one that came after `running` and
        /// took its place.
        public func sameAs(_ running: Running) -> Bool {
            let absolute = running.mode == Int(ApexProtocol.TbrPayload.modeAbsolute)
            let amount: Bool
            if absolute {
                amount = rate.map { ApexProtocol.sameDose($0, running.rate) } ?? false
            } else {
                amount = percent.map { Double($0) == running.rate } ?? false
            }
            return amount && durationMinutes == running.durationMinutes &&
                TbrFacts.sameRecordStart(startClockSeconds, running.startClockSeconds)
        }
    }

    /// The start of the minute the temporary basal began in, worked out from the status: the minute of its clock less the minutes gone.
    public static func startFromStatus(_ status: ApexStatusV1) -> Int {
        floorDiv(status.clockSeconds, ApexClock.minuteSeconds) * ApexClock.minuteSeconds - status.tbrElapsedMinutes * ApexClock.minuteSeconds
    }

    /// The temporary basal `status` shows running; nil when none runs.
    public static func runningOf(_ status: ApexStatusV1) -> Running? {
        if !status.tbrActive { return nil }
        return Running(
            startClockSeconds: startFromStatus(status), rate: status.tbrRate, mode: status.tbrMode,
            durationMinutes: status.tbrDurationMinutes
        )
    }

    public static func endOf(_ finished: ApexFinishedTbr) -> End {
        End(
            startClockSeconds: finished.startClockSeconds, rate: finished.rate, percent: finished.percent,
            durationMinutes: finished.durationMinutes, endClockSeconds: finished.endClockSeconds,
            completed: finished.completed, resultText: finished.resultText
        )
    }

    /// Two starts of one temporary basal can stand a minute apart: the status works the start out from its
    /// clock less the minutes gone, and the pump moves the two at slightly different moments; the last
    /// finished record carries the start as a stamp, which after a clock write can hold seconds.
    static func sameStatusStart(_ firstSeconds: Int, _ secondSeconds: Int) -> Bool {
        abs(firstSeconds - secondSeconds) <= ApexClock.minuteSeconds
    }

    /// The start of a record and a start worked out from a status: the same when their minutes are at most one apart.
    static func sameRecordStart(_ recordSeconds: Int, _ statusSeconds: Int) -> Bool {
        abs(floorDiv(recordSeconds, ApexClock.minuteSeconds) - floorDiv(statusSeconds, ApexClock.minuteSeconds)) <= 1
    }
}

/// Reads the last finished temporary basal (0x0B) when the gate says so, see `TbrGate`. Every pump the
/// driver works with has it, see `ApexVersion.supported`.
public final class TbrFactsReader {

    private let log: ApexLog
    private let manager: ApexManager

    public init(_ log: ApexLog, _ manager: ApexManager) {
        self.log = log
        self.manager = manager
    }

    /// The facts, or nil when the read was sent and got no sound answer, see `ReadAgain`.
    public func read() -> TbrFacts? {
        guard let answer = manager.readFinishedTbr() else {
            log.warn("Apex: no sound answer to the read of the last finished temporary basal")
            return nil
        }
        return TbrFacts(end: answer.finished.map { TbrFacts.endOf($0) }, endAsked: true)
    }
}

/// Whether the last finished temporary basal (0x0B) has to be read at this reconciliation. The
/// status of the last reconciliation is held against the status read now:
/// - Level 1: both show the same temporary basal running (rate, mode, length, start minute). Nothing
///   can have passed: another's would have replaced it for good. Nothing is read.
/// - Level 2a: neither shows one. Another's may have begun and ended between them, and the status shows
///   nothing of it. The daily statistics do: a temporary basal that ran moved the temporary basal field, and
///   any one, a zero one too, stopped the basal field. So 0x0B is read only when the temporary basal field
///   moved, or the basal field is short of the schedule by `shortSteps` steps or more. Off the statistics
///   (none given, see `StatisticsDays.movedSinceKept`) it is read.
/// - Level 2b: they differ. The one that ran ended, or another began; 0x0B tells how.
/// - The first reconciliation has nothing to hold against: nothing is read.
public enum TbrGate {

    public struct Decision: Equatable {

        public let read: Bool
        public let reason: String

        public init(_ read: Bool, _ reason: String) {
            self.read = read
            self.reason = reason
        }
    }

    /// The basal comes in portions of one step, so the field may be a step behind the schedule at either end of
    /// the span: two steps short are within that, more is a stop.
    private static let shortSteps = 3

    /// `days`: how the statistics moved since the day kept; nil when not known.
    public static func decide(last: ApexStatusV1?, now: ApexStatusV1, days: StatisticsDays.Moved? = nil) -> Decision {
        guard let last else { return Decision(false, "first reconciliation") }
        let before = TbrFacts.runningOf(last)
        let running = TbrFacts.runningOf(now)
        if before == nil && running == nil { return noneBeforeAndNow(last, now, days) }
        if let before, let running, before.sameAs(running) { return Decision(false, "the same temporary basal runs") }
        return Decision(true, "the temporary basal changed")
    }

    private static func noneBeforeAndNow(_ last: ApexStatusV1, _ now: ApexStatusV1, _ days: StatisticsDays.Moved?) -> Decision {
        guard let days else {
            return Decision(true, "no temporary basal before and now, the statistics do not tell: one may have passed between")
        }
        if days.tbrUnits > ApexProtocol.rounding {
            return Decision(true, "no temporary basal before and now, but its field moved by \(days.tbrUnits) U: one ran between")
        }
        let due = min(last.scheduledBasalRate, now.scheduledBasalRate) * Double(days.ms) / 3_600_000.0
        if due - days.basalUnits >= Double(shortSteps) * ApexProtocol.doseScale - ApexProtocol.rounding {
            return Decision(true, "no temporary basal before and now, but the basal field moved \(days.basalUnits) U of \(due) U: one stopped it between")
        }
        return Decision(false, "no temporary basal before and now, and the statistics show none between")
    }
}
