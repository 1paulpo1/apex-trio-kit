/// Keeps the pump's heartbeat on the period the user chose, see `ApexManager.heartbeatPeriodMinutes`,
/// and on the minutes of its grid: with 5 minutes :00, :05, ... :30, ...; with 2 or 3 minutes
/// likewise. Every period divides the half hour, so the grid holds :00 and :30. A period the user
/// changed goes to the pump at the next heartbeat.
///
/// Why a grid at all. A heartbeat always comes at 00:00, so no basal period runs across the pump's
/// midnight. The heartbeat at :00 and :30 also reads the slow objects, see `onHalfHour`.
///
/// What the pump does: a new period rebuilds the grid from the last
/// heartbeat, the next one coming at last heartbeat + period; a command with the same period
/// changes nothing. So, when a heartbeat lands on a minute whose class (minute mod period) is not
/// 0, the period is set to the number of minutes that brings the next heartbeat onto class 0; when
/// that heartbeat comes, the period is set back. Two commands, two minutes at most, both at a
/// heartbeat. The pump answers the first command only sometimes and carries it out all the same, so
/// no answer is not a failure here: the next heartbeat tells.
public final class HeartbeatGrid {

    private let log: ApexLog
    private let manager: ApexManager
    private let trace: ApexTrace

    public init(_ log: ApexLog, _ manager: ApexManager, _ trace: ApexTrace) {
        self.log = log
        self.manager = manager
        self.trace = trace
    }

    /// True after the short period went out, until the heartbeat it was for came.
    @Atomic private var moving = false
    /// Heartbeats that did not land where they should have; the grid is left alone after `giveUpAfter`.
    @Atomic private var misses = 0

    /// A heartbeat came at `heartbeatAtMs`: the step the grid needs now, if any.
    public func onHeartbeat(_ heartbeatAtMs: Int) {
        let period = manager.heartbeatPeriodMinutes()
        if !moving && manager.heartbeatPeriodDue() {
            // The user changed the period: it goes to the pump first, the grid is looked at from the next heartbeat on.
            log.info("Apex: the heartbeat period is now \(period) min")
            manager.ensureHeartbeatPeriod()
            misses = 0
            return
        }
        let minute = Self.minuteOf(heartbeatAtMs)
        let step = Self.stepFor(minute: minute, moving: moving, misses: misses, period: period)
        switch step {
        case .none:
            break
        case .shorten:
            let minutes = Self.shortPeriod(minute: minute, period: period)
            log.info("Apex: the heartbeat is on minute \(minute), period \(minutes) min for one beat to move it onto the grid of \(period) min")
            manager.setHeartbeatPeriod(minutes)
            moving = true
        case .restore:
            log.info("Apex: the heartbeat is on minute \(minute), period \(period) min again")
            manager.setHeartbeatPeriod(period)
            moving = false
        case .missed:
            misses += 1
            log.warn("Apex: the heartbeat came on minute \(minute), not on the grid of \(period) min; miss \(misses) of \(Self.giveUpAfter)")
            manager.setHeartbeatPeriod(period)
            moving = false
        }
        if step != .none { trace.event(.sess, "heartbeat_grid", ["step": "\(step)", "minute": minute, "misses": misses]) }
    }

    public enum Step: Equatable {
        case none, shorten, restore, missed
    }

    /// How many heartbeats off the grid, after the move, before the grid is left as it is.
    public static let giveUpAfter = 2

    /// Minute of the hour a heartbeat at `ms` came in, by the phone's clock: it comes a fraction of a second into the pump's minute.
    public static func minuteOf(_ ms: Int) -> Int {
        floorMod(floorDiv(ms + ApexClock.phoneOffsetMs(ms), ApexClock.minuteMs), 60)
    }

    /// Whether `minute` is one the grid of `period` minutes holds: :00, then every `period` minutes.
    public static func onGrid(minute: Int, period: Int) -> Bool {
        minute % period == 0
    }

    /// Whether `minute` is :00 or :30: the heartbeat on it reads the slow objects (Status V2). The grid makes sure one comes.
    public static func onHalfHour(_ minute: Int) -> Bool {
        minute % halfHourMinutes == 0
    }

    private static let halfHourMinutes = 30

    /// The period, minutes, that brings the next heartbeat from `minute` onto the grid of `period` minutes.
    public static func shortPeriod(minute: Int, period: Int) -> Int {
        period - minute % period
    }

    /// What to do at a heartbeat on `minute`: nothing on the grid when not moving; the short
    /// period off the grid when not moving and not given up; the normal period back when moving
    /// and on the grid; a miss when moving and still off the grid.
    public static func stepFor(minute: Int, moving: Bool, misses: Int, period: Int) -> Step {
        if !moving && onGrid(minute: minute, period: period) { return .none }
        if !moving && misses >= giveUpAfter { return .none }
        if !moving { return .shorten }
        return onGrid(minute: minute, period: period) ? .restore : .missed
    }
}

/// The watch over the pump's heartbeat.
///
/// The problem. The driver reads the pump only at its heartbeat. Two things can stop the heartbeat
/// without anyone telling the driver: the link goes quiet while the Bluetooth stack still says it is
/// up, or another client turns the pump's heartbeat off or sets another period. Then the driver reads
/// nothing at all: no rows, no checks, and the loop runs on old data.
///
/// When it applies. No heartbeat came for `overduePeriods` periods and `slackMs` more, counted from
/// the last heartbeat or from the start of the watch. On the plain path the heartbeat comes every
/// period and this watch does nothing.
///
/// The way out. The status is read in its turn behind the other commands; the app brings the link up
/// first when it is down. A read that reaches nothing counts towards giving the link up, and the next
/// ask brings a new link. A read that is answered proves the pump: its heartbeat is set again, on the
/// period the user chose. The pump is asked again no sooner than one period later.
public final class HeartbeatOverdue {

    private let log: ApexLog
    private let pumpState: ApexPumpState
    private let manager: ApexManager
    private let trace: ApexTrace

    public init(_ log: ApexLog, _ pumpState: ApexPumpState, _ manager: ApexManager, _ trace: ApexTrace) {
        self.log = log
        self.pumpState = pumpState
        self.manager = manager
        self.trace = trace
    }

    /// When the watch began, phone clock: a heartbeat is due from then on even when none came yet.
    @Atomic private var startedAtMs = 0
    /// When the pump was last asked for an overdue heartbeat, phone clock; 0 when never.
    @Atomic private var askedAtMs = 0

    public func start(nowMs: Int) {
        startedAtMs = nowMs
        askedAtMs = 0
    }

    /// True when no heartbeat came for the watchdog's wait, whether or not the pump was asked yet.
    /// The screen uses this to tell the user that no pump data is coming.
    public func isLate(nowMs: Int) -> Bool {
        Self.isLate(
            nowMs: nowMs, lastBeatMs: pumpState.lastHeartbeatAtMs, startedMs: startedAtMs,
            periodMs: manager.heartbeatPeriodMinutes() * ApexClock.minuteMs
        )
    }

    /// Looked at every `checkMs`: true when the read is to be run now, the heartbeat being overdue.
    /// `ready`: a pump is paired and its password given. `alreadyWaiting`: a read of this kind waits its turn already.
    public func check(nowMs: Int, ready: Bool, alreadyWaiting: Bool) -> Bool {
        if !ready { return false }
        let periodMs = manager.heartbeatPeriodMinutes() * ApexClock.minuteMs
        if !Self.isOverdue(
            nowMs: nowMs, lastBeatMs: pumpState.lastHeartbeatAtMs, startedMs: startedAtMs, askedMs: askedAtMs, periodMs: periodMs
        ) { return false }
        if alreadyWaiting { return false }
        askedAtMs = nowMs
        let sinceMs = nowMs - max(pumpState.lastHeartbeatAtMs, startedAtMs)
        log.warn("Apex: no heartbeat for \(sinceMs / 1000) s, the period is \(periodMs / 60_000) min: the pump is asked")
        trace.event(.sess, "heartbeat_overdue", ["ms": sinceMs, "connected": manager.linked])
        return true
    }

    /// The overdue read in its turn: the status, and when it is answered the heartbeat set again. True when the pump answered.
    public func ask() -> Bool {
        if !manager.linked { return false }
        if manager.readStatus() == nil {
            log.warn("Apex: the heartbeat is overdue and the pump did not answer its status")
            return false
        }
        log.warn("Apex: the heartbeat is overdue and the pump answered: its heartbeat is set again")
        manager.setHeartbeatPeriod(manager.heartbeatPeriodMinutes())
        return true
    }

    /// How often the watch looks.
    public static let checkMs = 30_000
    /// Periods without a heartbeat before it is overdue.
    public static let overduePeriods = 2
    /// Added to the periods: the reconciliation after a heartbeat and the pump's own drift.
    public static let slackMs = 30_000

    /// True when no heartbeat came for `overduePeriods` periods of `periodMs` and `slackMs`, counted
    /// from the last heartbeat, `lastBeatMs`, or from when the watch began, `startedMs`, whichever is later.
    public static func isLate(nowMs: Int, lastBeatMs: Int, startedMs: Int, periodMs: Int) -> Bool {
        let since = max(lastBeatMs, startedMs)
        guard since > 0 else { return false }
        return nowMs - since >= overduePeriods * periodMs + slackMs
    }

    /// The wait of `isLate`, and the pump was not asked within the last period, `askedMs`.
    public static func isOverdue(nowMs: Int, lastBeatMs: Int, startedMs: Int, askedMs: Int, periodMs: Int) -> Bool {
        guard isLate(nowMs: nowMs, lastBeatMs: lastBeatMs, startedMs: startedMs, periodMs: periodMs) else { return false }
        return askedMs == 0 || nowMs - askedMs >= periodMs
    }
}
