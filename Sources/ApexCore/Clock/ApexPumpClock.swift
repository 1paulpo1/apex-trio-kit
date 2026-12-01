/// The pump's clock against the phone's. The pump has a clock and no zone; the driver sets it to the
/// phone's local time and keeps the offset it set it in, see `ApexClock`. This is the writing side:
/// when the clock is due, what the phone's offset is now, and the write itself in the minute after the pump's heartbeat.
public final class ApexPumpClock {

    private let log: ApexLog
    private let store: ApexStore
    private let pumpState: ApexPumpState
    private let manager: ApexManager
    private let bolusDelivery: ApexBolusDelivery
    private let time: ApexTime

    public init(
        _ log: ApexLog, _ store: ApexStore, _ pumpState: ApexPumpState, _ manager: ApexManager,
        _ bolusDelivery: ApexBolusDelivery, _ time: ApexTime
    ) {
        self.log = log
        self.store = store
        self.pumpState = pumpState
        self.manager = manager
        self.bolusDelivery = bolusDelivery
        self.time = time
    }

    /// The app said the phone's time moved: the pump's clock follows in the minute after the next heartbeat.
    @Atomic private var phoneTimeChanged = false

    /// The phone's offset from UTC now, milliseconds: what the pump's clock is written in.
    public func phoneOffsetMs() -> Int {
        ApexClock.phoneOffsetMs(time.nowMs())
    }

    /// The offset the clock of the pump `serial` stands in, see `ApexClock.offsetMs`: the one written last, else the phone's.
    public func offsetMs(_ serial: String) -> Int {
        ApexClock.offsetMs(store, serial, phoneOffsetMs: phoneOffsetMs())
    }

    /// The app says the phone's time moved: the clock is written in the minute after the next heartbeat.
    public func onPhoneTimeChanged(_ what: String) {
        log.debug("Apex: phone time changed, \(what)")
        phoneTimeChanged = true
    }

    /// Why the pump's clock is to be written at this heartbeat, nil when it is not due, see `writeIfDue`.
    /// Asked before the picture is read: a heartbeat that writes the clock reads everything first.
    public func dueReason(_ serial: String, storedOffsetMs: Int) -> String? {
        if phoneOffsetMs() != storedOffsetMs { return "the zone or summer time moved" }
        if phoneTimeChanged { return "phone time changed" }
        if store.clock(serial) == nil { return "first write" }
        if let error = manager.pumpClockErrorMs(), abs(error) > ApexConst.clockErrorLimitMs {
            return "the heartbeat shows the clock off by \(error) ms"
        }
        return nil
    }

    /// The pump's clock is the phone's local time. It is written once when the driver first meets the
    /// pump, then when the pump's heartbeat shows it off by more than `ApexConst.clockErrorLimitMs`,
    /// and when the phone's time moved; never while our bolus runs or an alarm is raised. It is written
    /// only in the minute after the pump's heartbeat, at the end of the heartbeat's reconciliation:
    /// the next heartbeat is minutes away, and nothing meets it. A write closes a period: what came
    /// before it is the past, settled in the old time. So that heartbeat reads every object, the journals
    /// too, and the clock is written only when its reconciliation succeeded, see `HeartbeatTick`.
    ///
    /// When the zone moved, or summer time began or ended, the old time is closed first: every record of
    /// the past that could come in the new time and be placed wrong. The temporary basal that runs, ours
    /// or not, is ended with its row; the pump writes its record when it ends, stamped with its start, and
    /// a record that straddles the change could not be placed. The journals need nothing more: this
    /// heartbeat read and settled them, and their records are placed by their order, not by their stamps.
    /// Then the clock is written, and right after it the same rate is ordered again, as ours, for what
    /// was left of it rounded up to the pump's quarter hour, so that the pump does not run without it
    /// until the loop orders the next one. A step that fails leaves the clock as it is, and the next
    /// heartbeat tries again; what was settled before it is kept, the rows of it are in the app already.
    ///
    /// - Parameters:
    ///   - storedOffsetMs: the offset the pump's clock stands in
    ///   - endTbr: ends the running temporary basal with its row; what is wrong, or nil
    ///   - restartTbr: orders a temporary basal of the rate (U/h) for the minutes, as ours; what is wrong, or nil
    /// - Returns: true when the clock was written
    @discardableResult
    public func writeIfDue(
        _ serial: String, storedOffsetMs: Int, endTbr: () -> String?, restartTbr: (Double, Int) -> String?
    ) -> Bool {
        let phoneOffset = phoneOffsetMs()
        let zoneMoved = phoneOffset != storedOffsetMs
        guard let reason = dueReason(serial, storedOffsetMs: storedOffsetMs) else { return false }
        if bolusDelivery.bolusInProgress || !pumpState.activeAlarmCodes.isEmpty { return false }
        // A bolus of ours not reconciled yet stands in the period the write would close: the next heartbeat reconciles it first.
        if !BolusAccount(store, serial).openActions().isEmpty { return false }
        // What ran, to be ordered again after the write: an absolute rate and the minutes left of it.
        var rerun: (rate: Double, minutesLeft: Int)?
        if zoneMoved, let card = pumpState.statusCard, card.tbrActive {
            if card.status.tbrMode == Int(ApexProtocol.TbrPayload.modeAbsolute) {
                rerun = (card.tbrRate, card.tbrDurationMinutes - card.tbrElapsedMinutes)
            }
            if let failure = endTbr() {
                log.warn("Apex: the temporary basal was not ended before the clock write, \(failure); the write waits for the next heartbeat")
                return false
            }
            log.info("Apex: the temporary basal ended before the clock write")
        }
        let bolusCount = BolusCells(store, serial).topSeq()
        let write = manager.writeClock(offsetMs: phoneOffset)
        if let failure = write.failure {
            log.warn("Apex: clock not written, \(failure)")
            return false
        }
        ApexClock.clockWritten(store, serial, offsetMs: phoneOffset, atMs: write.atMs, reason: reason, bolusCount: bolusCount)
        phoneTimeChanged = false
        log.debug("Apex: clock written, offset \(phoneOffset / 60_000) min, \(reason)")
        _ = manager.readStatus()
        if let rerun, rerun.minutesLeft > 0 {
            // The pump counts in quarter hours: what was left is rounded up. The loop sets the next one anyway.
            let unit = ApexProtocol.TbrPayload.durationUnitMinutes
            let minutes = (rerun.minutesLeft + unit - 1) / unit * unit
            if let failure = restartTbr(rerun.rate, minutes) {
                log.warn("Apex: the temporary basal was not ordered again after the clock write, \(failure); the loop orders the next one")
            } else {
                log.info("Apex: the temporary basal of \(rerun.rate) U/h ordered again after the clock write, for \(minutes) min")
            }
        }
        return true
    }
}
