/// What a reconciliation read, told: a line of the log, see `describe`, and the few numbers of the screen, see `show`.
public final class PictureReport {

    private let log: ApexLog
    private let store: ApexStore
    private let pumpState: ApexPumpState
    private let pumpClock: ApexPumpClock
    private let history: HostHistory
    private let trace: ApexTrace
    private let pumpAlarm: PumpAlarm

    public init(
        _ log: ApexLog, _ store: ApexStore, _ pumpState: ApexPumpState, _ pumpClock: ApexPumpClock,
        _ history: HostHistory, _ trace: ApexTrace, _ pumpAlarm: PumpAlarm
    ) {
        self.log = log
        self.store = store
        self.pumpState = pumpState
        self.pumpClock = pumpClock
        self.history = history
        self.trace = trace
        self.pumpAlarm = pumpAlarm
    }

    /// The few numbers the screen shows of the picture; `reconciled` false: no comparison of the day.
    public func show(_ serial: String, _ picture: PumpPicture, reconciled: Bool) {
        let offsetMs = pumpClock.offsetMs(serial)
        let today = picture.days.answer.entries.first.map { Self.atMark($0.record, heartbeatAtMs: picture.heartbeatAtMs, offsetMs: offsetMs) }
        let topBolus = newestBolus(serial, picture)
        var dayFrom: DayWindow.Count?
        if reconciled, let today {
            let count = DayWindow.Count(
                atMs: picture.heartbeatAtMs, dayKey: today.dayClockSeconds, offsetMs: offsetMs,
                counterUnits: picture.status.deliveredTodayUnits, bolusUnits: today.bolusUnits,
                basalUnits: today.basalUnits + today.tbrUnits
            )
            dayFrom = pumpState.dayWindow.move(
                count, clockWrittenAtMs: store.clock(serial)?.writtenAtMs, midnightMs: history.midnightMs(before: picture.heartbeatAtMs)
            )
        }
        pumpState.lastPicture = PictureSummary(
            heartbeatAtMs: picture.heartbeatAtMs,
            dayBolusUnits: today?.bolusUnits, dayBasalUnits: today?.basalUnits, dayTbrUnits: today?.tbrUnits,
            topBolusAtMs: topBolus.map { ApexClock.momentOf($0.clockSeconds, offsetMs) },
            topBolusUnits: topBolus?.deliveredUnits,
            reconciled: reconciled,
            dayFrom: dayFrom
        )
    }

    /// The newest bolus record: of the journal read at this heartbeat, or of the cells kept when it was not read.
    private func newestBolus(_ serial: String, _ picture: PumpPicture) -> ApexBolusRecord? {
        if let boluses = picture.boluses { return boluses.answer.entries.first?.record }
        return BolusCells(store, serial).keptFrames()?.first.flatMap { ApexBolusRecord.decode(ApexResponseFrame($0)) }
    }

    /// One line of the log and of the trace: what the picture holds; the pump's alarm is told to the user, see `PumpAlarm`.
    public func describe(_ picture: PumpPicture) {
        let card = picture.status
        pumpAlarm.seen(card.activeAlarmCodes)
        let today = picture.days.answer.entries.first?.record
        let boluses = picture.boluses?.answer
        let topBolus = boluses?.entries.first?.record
        let broken = picture.days.repeatedBroken
        var line = "Apex: heartbeat picture in \(picture.readAtMs - picture.heartbeatAtMs) ms: counter \(card.deliveredTodayUnits) U, reservoir \(card.reservoirUnits) U, "
        line += card.tbrActive
            ? "temporary basal \(card.tbrRate) U/h for \(card.tbrDurationMinutes) min, \(card.tbrElapsedMinutes) gone"
            : "no temporary basal"
        line += ", alarms \(card.activeAlarmCodes), suspended \(card.suspended)"
        if let boluses {
            line += "; top bolus \(topBolus.map { "key \($0.clockSeconds) \($0.deliveredUnits) U" } ?? "none") of \(boluses.recordCount)"
        } else {
            line += "; bolus journal not read, \(picture.bolusGate.reason)"
        }
        line += today.map { "; today bolus \($0.bolusUnits) basal \($0.basalUnits) temporary \($0.tbrUnits) U" } ?? "; the daily statistics hold no day"
        if let facts = picture.tbr {
            if let end = facts.end {
                line += "; last finished \(end.amountAsked) since key \(end.startClockSeconds), \(end.resultText) at key \(end.endClockSeconds)"
            } else if facts.endAsked {
                line += "; nothing finished since a reset"
            }
        } else {
            line += "; temporary basal part not read, \(picture.tbrGate.reason)"
        }
        if broken { line += "; a journal came broken the same at every read" }
        log.info(line)
        trace.event(.state, "picture", [
            "ms": picture.readAtMs - picture.heartbeatAtMs, "counter": card.deliveredTodayUnits, "reservoir": card.reservoirUnits,
            "tbr": card.tbrActive ? "\(card.tbrRate)/\(card.tbrDurationMinutes)" : nil,
            "alarms": "\(card.activeAlarmCodes)", "suspended": card.suspended,
            "bolusTop": topBolus?.clockSeconds, "bolusCount": boluses?.recordCount,
            "dayBolus": today?.bolusUnits, "dayBasal": today?.basalUnits, "dayTbr": today?.tbrUnits,
            "broken": broken ? "days" : nil
        ])
    }

    /// `day` as it stood at the mark of the heartbeat at `heartbeatAtMs`. At the pump's midnight the new day holds
    /// nothing at the mark: what the statistics show in it was given in the seconds before they were read.
    public static func atMark(_ day: ApexDailyRecord, heartbeatAtMs: Int, offsetMs: Int) -> ApexDailyRecord {
        if ApexClock.momentOf(day.dayClockSeconds, offsetMs) == ApexClock.minuteStart(heartbeatAtMs) {
            return ApexDailyRecord(index: day.index, bolusUnits: 0.0, basalUnits: 0.0, tbrUnits: 0.0, dayClockSeconds: day.dayClockSeconds)
        }
        return day
    }
}
