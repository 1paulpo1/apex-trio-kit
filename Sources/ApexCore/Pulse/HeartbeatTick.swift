/// The driver's one procedure with the pump, run in answer to its heartbeat. A heartbeat that came
/// during our bolus is answered when the bolus is settled. A beat off its grid is first moved onto it,
/// see `HeartbeatGrid`.
///
/// 1. Status V1, and at once: does a bolus run, see `Reconciliation.quietStatus`. If one runs, nothing
///    more is read.
/// 2. The rest of the picture, see `PictureReader`. The journals are read only when the objects before
///    them show something new, and always at the first reconciliation since the app started.
/// 3. The reconciliation, see `Reconciliation`: the picture against the status kept at the last one
///    that succeeded. Then the pump's maximum bolus and basal are made the app's, see `ApexLimits`, and,
///    after a reconciliation that succeeded, the refill journal is read when it is due, see `RefillJournal`.
/// 4. The clock, when it is due, see `ApexPumpClock.writeIfDue`. A write closes a period. So when the
///    clock is due, step 2 reads every object, the journals too, and the clock is written only when
///    step 3 succeeded. Else it waits for the next heartbeat. Nothing of this runs before the first
///    reconciliation since the app started has succeeded: the clock waits for the heartbeat after it.
///
/// A reconciliation that breaks on an error of the driver's code keeps nothing either, see `CodeFault`.
///
/// A heartbeat the pump does not answer keeps nothing: the exchange's watch on the link counts the
/// silence, and the next heartbeat runs the procedure again.
public final class HeartbeatTick {

    private let log: ApexLog
    private let reader: PictureReader
    private let grid: HeartbeatGrid
    private let manager: ApexManager
    private let pumpState: ApexPumpState
    private let pumpClock: ApexPumpClock
    private let reconciliation: Reconciliation
    private let tbrCommand: TbrCommand
    private let limits: ApexLimits
    private let report: PictureReport
    private let codeFault: CodeFault
    private let startTries: StartTries
    private let refillJournal: RefillJournal
    private let time: ApexTime

    public init(
        _ log: ApexLog, _ reader: PictureReader, _ grid: HeartbeatGrid, _ manager: ApexManager, _ pumpState: ApexPumpState,
        _ pumpClock: ApexPumpClock, _ reconciliation: Reconciliation, _ tbrCommand: TbrCommand, _ limits: ApexLimits,
        _ report: PictureReport, _ codeFault: CodeFault, _ startTries: StartTries,
        _ refillJournal: RefillJournal, _ time: ApexTime
    ) {
        self.log = log
        self.reader = reader
        self.grid = grid
        self.manager = manager
        self.pumpState = pumpState
        self.pumpClock = pumpClock
        self.reconciliation = reconciliation
        self.tbrCommand = tbrCommand
        self.limits = limits
        self.report = report
        self.codeFault = codeFault
        self.startTries = startTries
        self.refillJournal = refillJournal
        self.time = time
    }

    /// True once a reconciliation that read every object succeeded since the app started, see `startIfNeeded`.
    @Atomic private var startDone = false
    /// The picture of the reconciliation that runs now: a fault of the code reports it, see `CodeFault`.
    @Atomic private var picture: PumpPicture?

    /// False when the pump did not answer and nothing was kept.
    @discardableResult
    public func run(heartbeatAtMs: Int) -> Bool {
        grid.onHeartbeat(heartbeatAtMs)
        // A pump the driver does not work with is not reconciled, see ApexPumpState.unsupported. Nor one whose
        // version is not read yet: its records cannot be read rightly without the protocol, see ApexStamp.
        if pumpState.unsupported || pumpState.version == nil { return true }
        let serial = pumpState.serialNumber
        guard let first = reader.readStatus() else {
            if !startDone { startTries.failed() }
            return false
        }
        if serial.isEmpty { return reader.read(heartbeatAtMs: heartbeatAtMs, serial: serial, status: first) != nil }
        // The picture goes on from the last Status V1 the bolus check read.
        guard let card = reconciliation.quietStatus(serial, first) else { return true }
        let offsetMs = pumpClock.offsetMs(serial)
        // Until the first reconciliation since the app started succeeds nothing else is done: the clock waits for the heartbeat after it.
        // A clock write closes a period: everything before it is read and settled first.
        let clockDue = startDone ? pumpClock.dueReason(serial, storedOffsetMs: offsetMs) : nil
        let readAll: PictureReader.ReadAll?
        if !startDone {
            readAll = .start
        } else if codeFault.standing {
            readAll = .again
        } else if clockDue != nil {
            readAll = .clock
        } else {
            readAll = nil
        }
        // A reconciliation broken on an error of the code keeps nothing, and the pump answered.
        return codeFault.guarded(broken: true, picture: { picture }) {
            guard let result = try reconcile(atMs: heartbeatAtMs, serial, card, readAll, offsetMs: offsetMs, heartbeat: true) else { return false }
            limits.onHeartbeat(serial, result.picture.status)
            if result.succeeded { readRefills(serial, result.picture, offsetMs: offsetMs) }
            if let clockDue {
                if result.succeeded {
                    writeClockIfDue(serial)
                } else {
                    log.warn("Apex: the clock is due, \(clockDue), but the reconciliation before it did not succeed; it waits for the next heartbeat")
                }
            }
            return true
        }
    }

    /// Before a command of ours and at the link setup: true when the first reconciliation since the app started
    /// is done and a status is kept, or the reconciliation, run now, succeeded, see `Reconciliation`. The first one
    /// reads every object, the bolus journal too: the cells are made or laid over the journal and the app gets
    /// what it has not, whatever the statistics show. False: no command of ours goes before it. The basal
    /// period waits for the next heartbeat, so that its bounds stay on the heartbeats. False too while a
    /// reconciliation broke on an error of the code, see `CodeFault`: the heartbeat tries it again. Tries that do
    /// not pass are counted, see `StartTries`.
    public func startIfNeeded() -> Bool {
        if pumpState.unsupported || pumpState.version == nil || codeFault.standing { return false }
        let serial = pumpState.serialNumber
        if serial.isEmpty { return true }
        if startDone && reconciliation.hasStatusKept(serial) { return true }
        guard let first = reader.readStatus() else {
            startTries.failed()
            return false
        }
        guard let card = reconciliation.quietStatus(serial, first) else { return false }
        let offsetMs = pumpClock.offsetMs(serial)
        return codeFault.guarded(broken: false, picture: { picture }) {
            guard let result = try reconcile(atMs: time.nowMs(), serial, card, .start, offsetMs: offsetMs, heartbeat: false),
                  result.succeeded else { return false }
            readRefills(serial, result.picture, offsetMs: offsetMs)
            return true
        }
    }

    private func readRefills(_ serial: String, _ picture: PumpPicture, offsetMs: Int) {
        refillJournal.onHeartbeat(
            serial, nowMs: picture.heartbeatAtMs, reservoirUnits: picture.status.reservoirUnits, offsetMs: offsetMs
        )
    }

    /// The one step of the heartbeat and of the start: the rest of the picture after `card`, read as `readAll`
    /// says, reconciled, logged and shown. Nil when the picture was not read. Off the heartbeats (`heartbeat`
    /// false) the basal period waits, and the comparison of the day is not shown: it starts at a heartbeat, see
    /// `DayWindow`.
    private func reconcile(
        atMs: Int, _ serial: String, _ card: ApexPumpState.StatusCard, _ readAll: PictureReader.ReadAll?, offsetMs: Int, heartbeat: Bool
    ) throws -> Reconciliation.Result? {
        picture = nil
        guard let read = reader.read(heartbeatAtMs: atMs, serial: serial, status: card, readAll: readAll) else {
            if !startDone { startTries.failed() }
            return nil
        }
        picture = read
        let result = try reconciliation.run(serial, read, offsetMs: offsetMs, withPeriod: heartbeat)
        if result.succeeded { codeFault.clear() }
        if !startDone {
            if result.succeeded { startTries.done() } else { startTries.failed() }
        }
        // Until the first one since the app started succeeds, every object is read.
        if result.succeeded { startDone = true }
        report.describe(result.picture)
        if result.succeeded { manager.pumpReconciled() }
        report.show(serial, result.picture, reconciled: heartbeat && result.succeeded)
        return result
    }

    /// The clock, last, after a reconciliation that read everything and succeeded. Around a zone change
    /// the running temporary basal is ended by the command and ordered again after the write, both as the
    /// commands do it for the loop.
    private func writeClockIfDue(_ serial: String) {
        let offsetMs = pumpClock.offsetMs(serial)
        pumpClock.writeIfDue(
            serial, storedOffsetMs: offsetMs,
            endTbr: { tbrCommand.cancel(serial).failure?.text },
            restartTbr: { rate, minutes in tbrCommand.set(serial, rate: rate, minutes: minutes).failure?.text }
        )
    }
}

/// What a new link needs once, in its turn behind the other commands.
public final class LinkSetup {

    private let log: ApexLog
    private let notifier: ApexNotifier
    private let manager: ApexManager
    private let pumpState: ApexPumpState
    private let heartbeatTick: HeartbeatTick

    public init(_ log: ApexLog, _ notifier: ApexNotifier, _ manager: ApexManager, _ pumpState: ApexPumpState, _ heartbeatTick: HeartbeatTick) {
        self.log = log
        self.notifier = notifier
        self.manager = manager
        self.pumpState = pumpState
        self.heartbeatTick = heartbeatTick
    }

    /// The user was told the firmware version cannot be read, and it was not read since.
    @Atomic private var versionUnreadTold = false

    /// What a new link needs: the heartbeat period, the version once, and the first reconciliation since the app
    /// started, see `HeartbeatTick.startIfNeeded`. True when the pump answered. A pump whose protocol is older
    /// than the driver works with gives no daily statistics: nothing is reconciled, it takes no command, and the
    /// user is told, see `ApexPumpState.unsupported`.
    @discardableResult
    public func run() -> Bool {
        if !manager.linked { return false }
        manager.ensureHeartbeatPeriod()
        if pumpState.version == nil { versionRead(manager.readVersion() != nil) }
        if let version = pumpState.version, !version.supported {
            log.error("Apex: the pump's protocol \(version.protocolText) is older than the driver works with: it gives no daily statistics, nothing is reconciled and no command is sent")
            notifier.post(.unsupportedPump, detail: "the pump's protocol \(version.protocolText) is older than the driver works with", urgent: true)
            return false
        }
        _ = heartbeatTick.startIfNeeded()
        return true
    }

    /// The firmware version, `read` or not. Without it the protocol is not known, and with it the form of
    /// the stamps, see `ApexStamp`: nothing is reconciled and no command of ours is sent until it is read.
    /// It is asked again at the next link. The user is told once, and the notice goes when it is read.
    private func versionRead(_ read: Bool) {
        if read {
            if versionUnreadTold { notifier.dismiss(.versionUnread) }
            versionUnreadTold = false
            return
        }
        log.warn("Apex: the firmware version could not be read: nothing is reconciled and no command is sent until it is")
        if versionUnreadTold { return }
        versionUnreadTold = true
        notifier.post(.versionUnread, detail: "the firmware version of the pump could not be read", urgent: false)
    }
}
