/// A pump that gives nothing shows in the app as a suspension row. A pump stopped on its own buttons says so in its
/// status. An alarm does not tell it: under an alarm the pump takes no bolus and no change, but most alarms let the
/// basal and the temporary basal go on (low insulin does), and some stop it (reservoir empty). So under an alarm the
/// pump's count of today's insulin decides, see `stopped`. The row opens at the mark of the first heartbeat that sees
/// the pump give nothing, and ends at the mark of the first one that sees it give again. The bounds are the
/// heartbeat marks, as for every period of the driver.
///
/// The row is short, `lengthMs` past the mark, and every heartbeat that still sees the pump stopped makes it longer.
/// With no link the row ends by itself, and the app counts the basal again: if the pump gave again in that time, the
/// app does not count less insulin than went in.
public final class SuspendRow {

    /// The suspension row that runs in the app: its number and its start.
    public struct Open: Equatable {

        public let pumpId: Int
        public let startMs: Int

        public init(pumpId: Int, startMs: Int) {
            self.pumpId = pumpId
            self.startMs = startMs
        }
    }

    private let log: ApexLog
    private let history: HostHistory
    private let carrier: HostCarrier
    private let trace: ApexTrace

    public init(_ log: ApexLog, _ history: HostHistory, _ carrier: HostCarrier, _ trace: ApexTrace) {
        self.log = log
        self.history = history
        self.carrier = carrier
        self.trace = trace
    }

    /// At a heartbeat whose period is settled: `card` is the status it read, `markMs` its mark, `before` the status
    /// of the reconciliation before it, nil at the first.
    public func onHeartbeat(
        _ serial: String, _ card: ApexPumpState.StatusCard, markMs: Int, before: TbrReconciliation.Reconciled?
    ) {
        let open = history.openSuspension(serial: serial, atMs: markMs)
        let stopped = Self.stopped(card, before: before) ?? (open != nil)
        if let open {
            if stopped {
                write(serial, pumpId: open.pumpId, startMs: open.startMs, markMs: markMs)
                log.debug("Apex: the pump still gives nothing, its suspension row from \(open.startMs) goes on")
            } else {
                carrier.carry(.stopTbr(HostWrite.StopTbr(endMs: markMs)), serial: serial)
                log.info("Apex: the pump gives again, its suspension row ends at \(markMs)")
                trace.event(.state, "suspend_row", ["state": "ended", "at": markMs])
            }
        } else if stopped {
            write(serial, pumpId: Self.idOf(markMs), startMs: markMs, markMs: markMs)
            log.info("Apex: the pump gives nothing, suspended \(card.suspended), alarms \(card.activeAlarmCodes): its suspension row opens at \(markMs)")
            trace.event(.state, "suspend_row", ["state": "opened", "at": markMs, "alarms": "\(card.activeAlarmCodes)"])
        }
    }

    /// True when the pump gives nothing, false when it gives, nil when the status cannot tell: then the row stays as
    /// it is. Stopped on the buttons: nothing. No alarm: it gives. Under an alarm the count of today's insulin moved
    /// since `before`: it gives; it stood while the rate in force should have moved it by `judgeUnits` or more:
    /// nothing. A low rate, a temporary basal of 0, or a new day (the count starts at 0) cannot tell.
    static func stopped(_ card: ApexPumpState.StatusCard, before: TbrReconciliation.Reconciled?) -> Bool? {
        if card.suspended { return true }
        if card.activeAlarmCodes.isEmpty { return false }
        guard let before else { return nil }
        let moved = card.deliveredTodayUnits - before.status.deliveredTodayUnits
        if moved < -ApexProtocol.rounding { return nil }
        if moved >= ApexProtocol.doseScale / 2 { return false }
        let rate = card.tbrActive ? card.tbrRate : card.status.scheduledBasalRate
        let expected = rate * Double(card.readAtMs - before.atMs) / Double(ApexClock.hourMs)
        return expected >= judgeUnits ? true : nil
    }

    /// The row from `startMs` to `lengthMs` past `markMs`; the same `pumpId` makes the row that stands longer.
    private func write(_ serial: String, pumpId: Int, startMs: Int, markMs: Int) {
        carrier.carry(.tbr(HostWrite.Tbr(
            pumpId: pumpId, startMs: startMs, rate: 0.0, isAbsolute: true, durationMs: markMs + Self.lengthMs - startMs,
            type: HostWrite.suspension
        )), serial: serial)
    }

    /// The count must have moved by this much, two steps, at the rate in force, before a count that stood says the pump gives nothing.
    static let judgeUnits = 2 * ApexProtocol.doseScale

    /// How long past the last heartbeat that saw the pump stopped the row stands.
    static let lengthMs = 30 * ApexClock.minuteMs

    /// Three milliseconds after the mark: the period rows take one and two, see `BasalPeriodRows`.
    static func idOf(_ markMs: Int) -> Int { markMs + 3 }
}
