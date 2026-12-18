import Foundation

/// The driver put together: every part made once and tied to the others, and the one queue all work
/// with the pump runs on. The pump works by request and answer only, so every command, the heartbeat's
/// reconciliation and the link setup each run in their turn on this queue, one at a time. The app's
/// side of the driver gives the link, the store and the seams to the app, and calls the commands.
public final class ApexDriver {

    public let log: ApexLog
    public let preferences: ApexPreferences
    public let store: ApexStore
    public let time: ApexTime
    public let pumpState = ApexPumpState()
    public let trace: ApexTrace
    public let exchange: ApexExchange
    public let bolusDelivery: ApexBolusDelivery
    public let manager: ApexManager
    public let pumpClock: ApexPumpClock
    public let tbrReconciliation: TbrReconciliation
    public let tbrCommand: TbrCommand
    public let deliveryCommand: ApexDeliveryCommand
    public let limits: ApexLimits
    public let pumpSetup: ApexPumpSetup
    public let heartbeatTick: HeartbeatTick
    public let heartbeatOverdue: HeartbeatOverdue
    public let linkSetup: LinkSetup
    public let bolusCommand: BolusCommand

    private let link: ApexLink
    private let notifier: ApexNotifier

    /// The one queue of the driver: every turn with the pump runs here, in the order it was asked.
    public let queue = DispatchQueue(label: "apex.driver.commands")

    /// A reconciliation waits its turn already: one is enough for any number of heartbeats.
    @Atomic private var tickWaiting = false
    @Atomic private var overdueWaiting = false
    @Atomic private var bolusCommandRunning = false
    @Atomic private var pairingToken = 0

    /// Test seam: when set, `deliverBolus` hands the hook a completion that does the driver's
    /// own finish (clear the running flag and any stop request, then complete) instead of
    /// queueing the real command, and marks the command running only after the hook returns.
    /// Production code never sets it; tests use it to act inside the window before the flag is set.
    var deliverBolusHook: ((@escaping (BolusCommand.Result) -> Void) -> Void)?

    /// Test seam: when set, `pair` hands the hook a completion that ends pairing mode and then
    /// completes instead of queueing the real pairing turn. Production code never sets it; tests
    /// use it to settle a pairing without a pump.
    var pairHook: ((@escaping (Bool, Bool) -> Void) -> Void)?

    public var bolusCommandActive: Bool { bolusCommandRunning }

    /// An open bolus of ours was never confirmed by the pump: it may hold the dose until the
    /// reconciliation settles it from the pump's record.
    public var deliveryIsUncertain: Bool {
        let serial = pumpState.serialNumber
        guard !serial.isEmpty else { return false }
        return BolusAccount(store, serial).hasUncertainDelivery()
    }

    @discardableResult
    public func requestStopBolus() -> Bool {
        guard bolusCommandActive else { return false }
        return bolusDelivery.requestStop()
    }

    public init(
        link: ApexLink, store: ApexStore, preferences: ApexPreferences, notifier: ApexNotifier,
        carrier: HostCarrier, history: HostHistory, log: ApexLog, time: ApexTime = SystemTime(),
        commandTimeoutMs: Int = ApexConst.commandTimeoutMs
    ) {
        self.link = link
        self.store = store
        self.preferences = preferences
        self.notifier = notifier
        self.log = log
        self.time = time
        let state = pumpState
        trace = ApexTrace(log, preferences, time)
        exchange = ApexExchange(log, preferences, link, trace, notifier, time, commandTimeoutMs: commandTimeoutMs)
        bolusDelivery = ApexBolusDelivery(log, time, exchange)
        let manager = ApexManager(log, preferences, time, state, trace, exchange, bolusDelivery)
        self.manager = manager
        pumpClock = ApexPumpClock(log, store, state, manager, bolusDelivery, time)
        tbrReconciliation = TbrReconciliation(log, store, carrier, trace)
        let tbrReader = TbrFactsReader(log, manager)
        let tbrCommand = TbrCommand(log, time, manager, exchange, pumpClock, history, tbrReconciliation, tbrReader, trace)
        self.tbrCommand = tbrCommand
        deliveryCommand = ApexDeliveryCommand(
            log, time, trace,
            readStatus: { manager.readStatus() },
            unsupported: { state.unsupported },
            cancelTemporaryBasal: { tbrCommand.cancel($0) },
            sendDelivery: { manager.setDelivery(stopped: $0) }
        )
        limits = ApexLimits(
            log, preferences, state, notifier, trace,
            writeSettings: { manager.writeSettings($0) },
            cancelTbr: { tbrCommand.cancel($0) }
        )
        pumpSetup = ApexPumpSetup(log, manager, state, notifier, preferences)
        let periodKeeper = BasalPeriodKeeper(log, preferences, store, history, trace)
        let reader = PictureReader(log, manager, store, state, tbrReader, periodKeeper, trace, time)
        let bolusReconciliation = BolusReconciliation(
            log, store, readWhole: { [reader] in reader.readWholeBolusJournal($0) }, carrier, history, preferences,
            reservoirNow: { [state] in state.statusCard?.status.reservoirUnits }, trace
        )
        let runningBolus = RunningBolus(log, manager, bolusDelivery, trace, time)
        let reconciliation = Reconciliation(
            log, store, bolusReconciliation, tbrReconciliation, periodKeeper, runningBolus, carrier, preferences, trace
        )
        let grid = HeartbeatGrid(log, manager, trace)
        let report = PictureReport(log, store, state, pumpClock, history, trace)
        let codeFault = CodeFault(log, notifier)
        let startTries = StartTries(log, notifier)
        heartbeatTick = HeartbeatTick(
            log, reader, grid, manager, state, pumpClock, reconciliation, tbrCommand, limits, report, codeFault, startTries, time
        )
        heartbeatOverdue = HeartbeatOverdue(log, state, manager, trace)
        linkSetup = LinkSetup(log, notifier, manager, state, heartbeatTick)
        bolusCommand = BolusCommand(
            log, bolusDelivery, store, carrier, state, heartbeatTick, trace,
            readStatus: { manager.readStatus() }
        )
        exchange.onHeartbeat = { [weak self] in self?.heartbeatCame() }
        exchange.onLinkReady = { [weak self] in self?.linkCameUp() }
    }

    /// The app started the driver: the pump is known by the serial the user gave, and the watch over the heartbeat begins.
    public func start() {
        if pumpState.serialNumber.isEmpty { pumpState.serialNumber = preferences.serialNumber }
        heartbeatOverdue.start(nowMs: time.nowMs())
        link.connect("start")
    }

    /// Looked at by the app every `HeartbeatOverdue.checkMs`: when the heartbeat is overdue, the pump is asked in its turn.
    /// `ready`: a pump is paired and its password given. The app brings the link up first when it is down.
    public func checkHeartbeatOverdue(ready: Bool) {
        if !heartbeatOverdue.check(nowMs: time.nowMs(), ready: ready, alreadyWaiting: overdueWaiting) { return }
        overdueWaiting = true
        queue.async { [self] in
            overdueWaiting = false
            if linkUp() { _ = heartbeatOverdue.ask() }
        }
    }

    /// A new link is set up once, in its turn, before the first heartbeat is answered.
    private func linkCameUp() {
        queue.async { [self] in linkSetup.run() }
    }

    /// The heartbeat came: the reconciliation is put on the queue, so that it runs in its turn among the
    /// commands. While our bolus runs there is no reconciliation: the bolus command notes the heartbeat
    /// and answers it once the bolus is settled, see `BolusCommand`. A queue busy with another command
    /// gets the reconciliation behind it: it runs late by the length of that command, not skipped.
    private func heartbeatCame() {
        let now = time.nowMs()
        pumpState.lastHeartbeatAtMs = now
        if bolusDelivery.heartbeatCame(atMs: now) {
            log.debug("Apex: heartbeat during our bolus, answered when the bolus ends")
            return
        }
        if tickWaiting {
            log.debug("Apex: heartbeat while a reconciliation already waits its turn, nothing more queued")
            trace.event(.state, "heartbeat_skipped")
            return
        }
        tickWaiting = true
        queue.async { [self] in
            tickWaiting = false
            heartbeatTick.run(heartbeatAtMs: now)
        }
    }

    /// How long a command waits for the link to come up before it is given back as not done.
    public static let linkWaitMs = 20_000

    /// True when the link is up, asked for and waited for when it is not. Run on the driver's queue.
    private func linkUp() -> Bool {
        if manager.linked { return true }
        link.connect("command")
        let until = time.uptimeMs() + Self.linkWaitMs
        while !manager.linked && time.uptimeMs() < until { time.sleep(ms: 200) }
        return manager.linked
    }

    /// Why no insulin command goes now, or nil when one may: the pump is stopped, under an alarm, locked,
    /// not reconciled yet, or has extended boluses allowed. Run on the driver's queue.
    private func refusedByPumpState() -> ApexMessage? {
        if !linkUp() { return .notConnected }
        if pumpState.takesNoCommands { return .pumpNotTakingCommands }
        if !heartbeatTick.startIfNeeded() { return .noReconciliation }
        if pumpState.settings?.extendedBolusAllowed == true {
            notifier.post(.pumpSettings, detail: ApexMessage.extendedAllowed.text, urgent: true)
            return .extendedAllowed
        }
        return nil
    }

    /// Deliver a bolus, in its turn. `type` is the app's name for the row, for example SMB or NORMAL.
    public func deliverBolus(
        units: Double, type: String, onProgress: @escaping (Double) -> Void = { _ in },
        completion: @escaping (BolusCommand.Result) -> Void
    ) {
        if let deliverBolusHook {
            deliverBolusHook { [self] result in
                bolusCommandRunning = false
                bolusDelivery.clearStopRequest()
                completion(result)
            }
            bolusCommandRunning = true
            return
        }
        bolusCommandRunning = true
        queue.async { [self] in
            let result: BolusCommand.Result
            if !linkUp() {
                result = BolusCommand.Result(
                    success: false, enacted: false, deliveredUnits: 0.0, failure: .notConnected
                )
            } else if !heartbeatTick.startIfNeeded() {
                result = BolusCommand.Result(
                    success: false, enacted: false, deliveredUnits: 0.0, failure: .noReconciliation
                )
            } else if pumpState.settings?.extendedBolusAllowed == true {
                notifier.post(.pumpSettings, detail: ApexMessage.extendedAllowed.text, urgent: true)
                result = BolusCommand.Result(
                    success: false, enacted: false, deliveredUnits: 0.0, failure: .extendedAllowed
                )
            } else {
                result = bolusCommand.deliver(asked: units, type: type, serial: serial(), onProgress: onProgress)
            }
            bolusCommandRunning = false
            bolusDelivery.clearStopRequest()
            completion(result)
        }
    }

    /// Start an absolute temporary basal of `rate` U/h for `minutes`, in its turn.
    public func setTempBasal(rate: Double, minutes: Int, completion: @escaping (TbrCommand.Outcome) -> Void) {
        queue.async { [self] in
            if let refused = refusedByPumpState() {
                completion(TbrCommand.Outcome(failure: refused))
                return
            }
            completion(tbrCommand.set(serial(), rate: rate, minutes: minutes))
        }
    }

    /// Cancel the running temporary basal, in its turn.
    public func cancelTempBasal(completion: @escaping (TbrCommand.Outcome) -> Void) {
        queue.async { [self] in
            if let refused = refusedByPumpState() {
                completion(TbrCommand.Outcome(failure: refused))
                return
            }
            completion(tbrCommand.cancel(serial()))
        }
    }

    /// Stop delivery in its turn. A bolus of ours is stopped first; the pump stop waits for the
    /// bolus command to leave the queue.
    public func suspendDelivery(completion: @escaping (ApexDeliveryCommand.Outcome) -> Void) {
        if bolusCommandActive { _ = requestStopBolus() }
        queue.async { [self] in
            guard linkUp() else {
                completion(ApexDeliveryCommand.Outcome(
                    failure: .notConnected, suspended: pumpState.suspended, enacted: false
                ))
                return
            }
            completion(deliveryCommand.suspend(serial()))
        }
    }

    /// Start delivery in its turn. Deliberately does not use `refusedByPumpState`: a stopped pump
    /// takes no insulin command, but it can be started.
    public func resumeDelivery(completion: @escaping (ApexDeliveryCommand.Outcome) -> Void) {
        queue.async { [self] in
            guard linkUp() else {
                completion(ApexDeliveryCommand.Outcome(
                    failure: .notConnected, suspended: pumpState.suspended, enacted: false
                ))
                return
            }
            completion(deliveryCommand.resume(serial()))
        }
    }

    /// Put the app's basal schedule into the pump's slot and read it back, in its turn. `rates`: 48 half
    /// hour rates, U/h, see `ApexPumpState.buildBasalSlots`. The completion gets nil on success, else what did not match.
    public func setBasalSchedule(_ rates: [Double], completion: @escaping (String?) -> Void) {
        queue.async { [self] in
            if !linkUp() {
                completion(ApexMessage.notConnected.text)
                return
            }
            completion(manager.writeBasalProfile(rates))
        }
    }

    /// Whether the pump holds `rates` as its active schedule. True while nothing was read yet: a mismatch
    /// would ask for a write that cannot be carried out.
    public func isScheduleSet(_ rates: [Double]) -> Bool {
        guard let all = pumpState.profiles?.rates, ApexConst.driverProfileIndex < all.count else { return true }
        if pumpState.activeProfileIndex != ApexConst.driverProfileIndex { return false }
        return ApexPumpState.differingSlots(wanted: rates, fromPump: all[ApexConst.driverProfileIndex]).isEmpty
    }

    /// The first connection to a pump being paired: a status read in its turn, since the pump accepts a
    /// link before it has looked at the password. The completion gets true when the pump answered, and
    /// true for `refused` when it did not answer because it refused the password.
    public func pair(completion: @escaping (_ answered: Bool, _ refused: Bool) -> Void) {
        let token = link.beginPairing()
        pairingToken = token
        if let pairHook {
            pairHook { [self] answered, refused in
                link.endPairing(token)
                completion(answered, refused)
            }
            return
        }
        queue.async { [self] in
            let answered = linkUp() && manager.readStatus() != nil
            let refused = !answered && link.passwordRefused
            link.endPairing(token)
            completion(answered, refused)
        }
    }

    /// Pairing mode goes off for the pairing begun most recently, ahead of its waiting turn ending:
    /// a cancelled pairing must not leave the restored pump's refusals read as a pairing's.
    public func endPairing() {
        link.endPairing(pairingToken)
    }

    /// Set the pump up for the app, in its turn, see `ApexPumpSetup.setupForApp`.
    public func setupForApp(notify: Bool = true, completion: @escaping (ApexPumpSetup.Outcome) -> Void) {
        queue.async { [self] in completion(pumpSetup.setupForApp(notify: notify)) }
    }

    /// Change the pump's settings, in its turn: a fresh status read, the change applied to the whole
    /// block, and the pump's read-back as the confirmation. A change that changes nothing completes
    /// with nil and sends no command.
    public func changeSettings(
        _ change: @escaping (inout ApexSettings) -> Void,
        completion: @escaping (ApexFailure?) -> Void
    ) {
        queue.async { [self] in
            guard manager.linked else {
                completion(ApexFailure(ApexMessage.notConnected.text))
                return
            }
            if pumpState.takesNoCommands {
                completion(ApexFailure(ApexMessage.pumpNotTakingCommands.text))
                return
            }
            guard let current = manager.readStatus()?.settings else {
                completion(ApexFailure(ApexMessage.notConnected.text))
                return
            }
            guard let wanted = current.changing(change) else {
                completion(nil)
                return
            }
            completion(manager.writeSettings(wanted))
        }
    }

    /// Give the pump a new random Bluetooth password, in its turn: the link the pump drops afterwards takes nothing else with it.
    public func changeBtPassword(completion: @escaping (ApexPumpSetup.Outcome, [String]) -> Void) {
        queue.async { [self] in
            let changed = pumpSetup.changeBtPassword()
            completion(changed.outcome, changed.candidates)
        }
    }

    /// The phone's time moved: the pump's clock follows at the next heartbeat, see `ApexPumpClock`.
    public func phoneTimeChanged(_ what: String) {
        pumpClock.onPhoneTimeChanged(what)
    }

    /// The daily totals, from the days the last heartbeat reconciled, see `DailyTotals`; empty before the first.
    public func dailyTotals() -> [DailyTotals.Dated] {
        DailyTotals.kept(store, serial(), nowMs: time.nowMs())
    }

    /// The serial of the pump the driver works with.
    public func serial() -> String {
        pumpState.serialNumber.isEmpty ? preferences.serialNumber : pumpState.serialNumber
    }
}
