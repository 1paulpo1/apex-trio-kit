import ApexBluetooth
import ApexCore
import Foundation
import HealthKit
import LoopKit

/// The Apex TruCare III pump for a LoopKit app. It holds the driver (`ApexDriver`) with its Bluetooth
/// link and its store, and is the app's side of it: it gives the driver's rows to the app as pump
/// events, and the app's commands to the driver. The account of the insulin is the driver's alone.
public final class ApexPumpManager: DeviceManager {

    public static let pluginIdentifier = "ApexTruCare"
    public var pluginIdentifier: String { Self.pluginIdentifier }
    public let localizedTitle = "Apex TruCare III"

    let settings: ApexManagerSettings
    let log = ApexManagerLog()
    let rows: ApexHostRows
    let alerts = ApexAlerts()
    let store: MemoryStore
    let link: ApexBluetoothLink
    let driver: ApexDriver

    let pumpDelegate = WeakSynchronizedDelegate<PumpManagerDelegate>()
    let statusObservers = WeakSynchronizedSet<PumpManagerStatusObserver>()

    /// One alert operation waiting its turn in the sequencer chain.
    private enum AlertOp {
        case issue(LoopKit.Alert)
        case retract(LoopKit.Alert.Identifier)
        case forget
    }

    /// Our bolus, from the app's command to its end.
    enum BolusPhase {
        case none
        case initiating(DoseEntry)
        case running(DoseEntry)
        case canceling
    }

    let lock = NSLock()
    private let alarmQueue = DispatchQueue(label: "apex.kit.pumpAlarms")
    /// Alert operations waiting for the sequencer chain, in submission order; guarded by `lock`,
    /// as is whether the chain is running.
    private var pendingAlertOps: [AlertOp] = []
    private var alertChainRunning = false
    /// Whether alerts are forgotten; guarded by `lock`, so it can be read or set synchronously
    /// from any thread. `teardown()` sets it at once; the `.forget` marker later sets it again
    /// at its place in the queue.
    private var alertsForgotten = false
    var bolusPhase = BolusPhase.none
    var bolusStarted: ((PumpManagerError?) -> Void)?
    var pendingCancel: ((PumpManagerResult<DoseEntry?>) -> Void)?
    var pairingGeneration = 0
    var pairingSnapshot: PairingSnapshot?
    var pairingDone: ((String?) -> Void)?
    var bolusProgress: ApexBolusProgress?
    var mustProvideBLEHeartbeat = false
    private var lastStatus: PumpManagerStatus?
    private var basalKind = ""
    private var basalSince = Date()
    private var lastReservoir = -1.0
    private var activePumpAlarmCodes: Set<Int> = []
    private var lastSuspended: Bool?
    var waitingEvents: [NewPumpEvent] = []
    /// Whether the current overflow of `waitingEvents` has been logged already; guarded by `lock`.
    /// Reset when a delegate is set and the waiting events flush, so each episode logs once.
    private var waitingOverflowLogged = false
    private var started = false
    private var watch: DispatchSourceTimer?

    init(state: ApexManagerState, passwords: ApexPasswordStore = ApexKeychainPasswordStore()) {
        settings = ApexManagerSettings(state, passwords: passwords)
        log.tracePublic = settings.state.tracePublicInLog
        activePumpAlarmCodes = Set(state.activePumpAlarmCodes ?? [])
        let time = SystemTime()
        store = ApexStoreFile.open(log)
        rows = ApexHostRows(settings, log)
        link = ApexBluetoothLink(log, settings, alerts, ApexTrace(log, settings, time), time)
        driver = ApexDriver(
            link: link, store: store, preferences: settings, notifier: alerts, carrier: rows, history: rows, log: log, time: time
        )
        wire()
        if state.onboarded { startDriver() }
    }

    public convenience init?(rawState: RawStateValue) {
        guard let state = ApexManagerState(rawState: rawState) else { return nil }
        self.init(state: state)
    }

    public var rawState: RawStateValue { settings.rawState }

    public var isOnboarded: Bool { settings.state.onboarded }

    public var debugDescription: String {
        let state = settings.state
        return "ApexPumpManager serial=\(state.serialNumber) onboarded=\(state.onboarded) link=\(link.state) rows=\(state.rows.count)"
    }

    private func wire() {
        settings.onChange = { [weak self] in
            guard let self else { return }
            log.tracePublic = settings.state.tracePublicInLog
            pumpDelegate.notify { $0?.pumpManagerDidUpdateState(self) }
        }
        rows.emit = { [weak self] in self?.hand($0) }
        rows.onBolusAccepted = { [weak self] in self?.bolusAccepted() }
        rows.onNotice = { [weak self] in self?.alerts.notice($0) }
        rows.onOpenLoop = { [weak self] in
            self?.settings.update { $0.accountOpen = true }
            self?.alerts.accountOpened()
        }
        rows.scheduledRate = { [weak self] in self?.driver.pumpState.scheduledBasalRate ?? 0.0 }
        rows.insulinType = { [weak self] in self?.insulinType }
        rows.bolusIsSlow = { [weak self] in self?.driver.pumpState.bolusIsSlow ?? true }
        alerts.issue = { [weak self] alert in self?.enqueueAlert(.issue(alert)) }
        alerts.retract = { [weak self] identifier in self?.enqueueAlert(.retract(identifier)) }
        log.onProblem = { [weak self] message in
            guard let self else { return }
            let serial = settings.state.serialNumber
            pumpDelegate.notify {
                $0?.deviceManager(self, logEventForDeviceIdentifier: serial, type: .error, message: message, completion: nil)
            }
        }
        driver.pumpState.onChange = { [weak self] in self?.pumpChanged($0) }
    }

    /// Hand one alert operation to the sequencer. Enqueue only, so a caller holding `alarmQueue.sync` never waits:
    /// appending under `lock` and, for the first operation of a run, starting the one drain chain is all it does.
    /// The chain delivers operations one at a time, each to completion, in submission order.
    private func enqueueAlert(_ op: AlertOp) {
        lock.lock()
        pendingAlertOps.append(op)
        let startChain = !alertChainRunning
        if startChain { alertChainRunning = true }
        lock.unlock()
        guard startChain else { return }
        Task { [weak self] in
            while let self {
                guard let op = self.dequeueAlertOp() else { break }
                await self.deliverAlertOp(op)
            }
        }
    }

    /// The next alert operation in submission order, nil when none is waiting, which ends the run.
    private func dequeueAlertOp() -> AlertOp? {
        lock.lock()
        defer { lock.unlock() }
        guard !pendingAlertOps.isEmpty else {
            alertChainRunning = false
            return nil
        }
        return pendingAlertOps.removeFirst()
    }

    /// Whether the alerts are forgotten, readable synchronously from any thread under `lock`.
    private func areAlertsForgotten() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return alertsForgotten
    }

    private func markAlertsForgotten() {
        lock.lock()
        alertsForgotten = true
        lock.unlock()
    }

    /// Deliver one alert operation and suspend until that delivery has completed, so the chain
    /// starts the next operation only after this one is done: operations complete in submission
    /// order, not merely begin in it. The delegate is taken here, at this operation's turn,
    /// through the same `notify` hop as before, and the continuation is resumed on every path,
    /// forgotten or deallocated included, except a delegate call that never returns, which stalls
    /// the chain by design (FIFO ordering). An issue is dropped when the
    /// forgotten flag is set — checked here and again inside the `@MainActor` task, immediately
    /// before delivery, so an issue submitted before `teardown()` but not yet delivered goes
    /// nowhere; a retract is exempt at every check and always goes. The `.forget` marker keeps
    /// its place in the chain, behind the retracts `forgetPump` submitted ahead of it.
    private func deliverAlertOp(_ op: AlertOp) async {
        switch op {
        case let .issue(alert):
            guard !areAlertsForgotten() else { return }
            await withCheckedContinuation { (delivered: CheckedContinuation<Void, Never>) in
                pumpDelegate.notify { [weak self] delegate in
                    Task { @MainActor in
                        if let self, !self.areAlertsForgotten() {
                            await delegate?.issueAlert(alert)
                        }
                        delivered.resume()
                    }
                }
            }
        case let .retract(identifier):
            await withCheckedContinuation { (delivered: CheckedContinuation<Void, Never>) in
                pumpDelegate.notify { delegate in
                    Task { @MainActor in
                        await delegate?.retractAlert(identifier: identifier)
                        delivered.resume()
                    }
                }
            }
        case .forget:
            markAlertsForgotten()
        }
    }

    /// Start the driver, once: it asks for the link and holds it, and the watch over the heartbeat begins.
    func startDriver() {
        lock.lock()
        let first = !started
        started = true
        lock.unlock()
        if !first { return }
        driver.start()
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        let period = DispatchTimeInterval.milliseconds(HeartbeatOverdue.checkMs)
        timer.schedule(deadline: .now() + period, repeating: period)
        timer.setEventHandler { [weak self] in self?.look() }
        timer.resume()
        watch = timer
    }

    /// Whether a pump is paired and its password given: only then is the pump asked for anything.
    var ready: Bool {
        let state = settings.state
        return state.onboarded && ApexFrame.isValidSerial(state.serialNumber) && ApexBtPassword.isValid(settings.btPassword)
    }

    /// Looked at twice a minute, and when the app asks for fresh pump data.
    func look() {
        rows.settle()
        if ready && !link.isConnected && !link.isConnecting { link.connect("watch") }
        driver.checkHeartbeatOverdue(ready: ready)
        refreshStatus()
    }

    /// Tear down what `startDriver` set up: the watch stops and the link goes, and nothing asks for
    /// the pump again. Idempotent, and local only: no delegate or driver work runs from here, so it
    /// is safe from `deinit`.
    func teardown() {
        lock.lock()
        pairingGeneration += 1
        pairingSnapshot = nil
        pairingDone = nil
        // Set synchronously, before anything is enqueued: an issue submitted before this call
        // but still pending drops at drain (and again at delivery), not only at the marker below.
        alertsForgotten = true
        let timer = watch
        watch = nil
        lock.unlock()
        timer?.cancel()
        link.teardown()
        // Behind every alert already submitted, `forgetPump`'s own retracts included, preserving
        // FIFO for operations submitted around teardown; the flag above already drops pending
        // issues, and retracts still go. A repeat is a no-op.
        enqueueAlert(.forget)
    }

    deinit { teardown() }

    /// The pump is let go for good, in an order nothing can undo: the alarms are cleared with the
    /// sync that issues them, the watch and the link go before the state is emptied, the passwords
    /// are deleted while the serial they belong to is still the current one, and the store forgets
    /// the pump last, so a write already under way lands nowhere and cannot resurrect it.
    func forgetPump() {
        let serial = settings.state.serialNumber
        alarmQueue.sync {
            settings.update { state in
                state.onboarded = false
                state.setupPending = false
                state.activePumpAlarmCodes = []
                state.rows = []
                state.runningTbr = nil
            }
            clearPumpAlarmsOnQueue()
        }
        teardown()
        settings.deletePasswords()
        settings.update { state in
            state.onboarded = false
            state.setupPending = false
            state.activePumpAlarmCodes = []
            state.rows = []
            state.runningTbr = nil
            state.serialNumber = ""
            state.pumpAddress = ""
            state.insulinType = nil
            state.maxBolusUnits = 0.0
            state.maxBasalRate = 0.0
            state.limitsKnown = false
            state.accountOpen = false
        }
        driver.pumpState.reset()
        store.forgetPump(serial)
        lock.lock()
        lastSuspended = nil
        lock.unlock()
    }

    /// Tell the app the pump is being removed, then run `completion`.
    func notifyDelegateOfDeactivation(completion: @escaping () -> Void) {
        pumpDelegate.notify { [weak self] delegate in
            guard let self else {
                completion()
                return
            }
            Task {
                await delegate?.pumpManagerWantsDeletion(self)
                completion()
            }
        }
    }

    // What the driver tells

    private func pumpChanged(_ change: ApexPumpState.Change) {
        switch change {
        case .status:
            noteDeliveryChange()
            rows.settle()
            reportReservoir()
            refreshStatus()
            syncPumpAlarms()
        case .battery, .version:
            refreshStatus()
        case .reconcilePoint:
            fireHeartbeat()
        case .connection, .picture:
            break
        }
    }

    /// Issue alerts for newly active pump alarms and retract the ones that cleared.
    ///
    /// Serialized on `alarmQueue`: `forgetPump()` cannot interleave between the delta and the alert
    /// calls, and a status that arrives while forgetting sees `onboarded == false`.
    private func syncPumpAlarms() {
        alarmQueue.sync {
            guard isOnboarded else {
                clearPumpAlarmsOnQueue()
                return
            }
            let new = Set(driver.pumpState.activeAlarmCodes)
            let old = activePumpAlarmCodes
            guard new != old else { return }
            activePumpAlarmCodes = new
            let delta = ApexPumpAlarmDelta.between(old: old, new: new)
            for code in delta.retracted {
                alerts.dismissPumpAlarm(code: code)
            }
            for code in delta.issued {
                alerts.pumpAlarm(code: code)
            }
            settings.update { $0.activePumpAlarmCodes = new.sorted() }
        }
    }

    /// Retract every pump alarm alert the manager is tracking. Must run on `alarmQueue`.
    private func clearPumpAlarmsOnQueue() {
        let old = activePumpAlarmCodes
        guard !old.isEmpty else { return }
        activePumpAlarmCodes = []
        settings.update { $0.activePumpAlarmCodes = [] }
        for code in old {
            alerts.dismissPumpAlarm(code: code)
        }
    }

    /// A status transition is the proof and the moment of a delivery change. The first status after
    /// launch only sets the baseline: a suspend or resume from while the app was not running is not
    /// backfilled. A transition to suspended cuts a stale/running TBR row before the suspend event.
    private func noteDeliveryChange() {
        let pump = driver.pumpState
        guard let card = pump.statusCard else {
            lock.lock()
            lastSuspended = nil
            lock.unlock()
            return
        }
        let suspended = card.status.suspended
        lock.lock()
        let before = lastSuspended
        lastSuspended = suspended
        lock.unlock()
        guard let before else {
            if suspended {
                _ = rows.tbrStopped(serial: pump.serialNumber, endAtMs: card.readAtMs)
            }
            return
        }
        guard before != suspended else { return }
        if suspended {
            _ = rows.tbrStopped(serial: pump.serialNumber, endAtMs: card.readAtMs)
        }
        rows.carry(
            suspended ? .suspend(atMs: card.readAtMs) : .resume(atMs: card.readAtMs),
            serial: pump.serialNumber
        )
    }

    /// Pump events for the app. Without a delegate yet they wait for it: a row the driver wrote is not lost.
    private func hand(_ events: [NewPumpEvent]) {
        if events.isEmpty { return }
        lock.lock()
        let noDelegate = pumpDelegate.delegate == nil
        var dropped = 0
        var logOverflow = false
        if noDelegate {
            waitingEvents.append(contentsOf: events)
            if waitingEvents.count > ApexManagerState.rowsKept {
                dropped = waitingEvents.count - ApexManagerState.rowsKept
                waitingEvents.removeFirst(dropped)
                // Once per episode: further trims of the same overflow say nothing more until
                // the waiting events flush to a delegate.
                if !waitingOverflowLogged {
                    waitingOverflowLogged = true
                    logOverflow = true
                }
            }
        }
        lock.unlock()
        if logOverflow { log.error("Apex: dropped \(dropped) pump events while no delegate was set") }
        if noDelegate { return }
        let sync = lastSync
        pumpDelegate.notify { [weak self] delegate in
            guard let self, let delegate else { return }
            delegate.pumpManager(self, hasNewPumpEvents: events, lastReconciliation: sync, replacePendingEvents: false) { error in
                if let error { self.log.error("Apex: the app did not store \(events.count) pump events, \(error.localizedDescription)") }
            }
        }
        refreshStatus()
    }

    func delegateWasSet() {
        lock.lock()
        let waiting = waitingEvents
        waitingEvents = []
        // The waiting queue drained: the next overflow is a new episode and logs again.
        waitingOverflowLogged = false
        lock.unlock()
        hand(waiting)
    }

    private func reportReservoir() {
        guard driver.pumpState.isInitialized else { return }
        let units = driver.pumpState.reservoirUnits
        lock.lock()
        let same = abs(units - lastReservoir) < ApexProtocol.rounding
        lastReservoir = units
        lock.unlock()
        if same { return }
        pumpDelegate.notify { [weak self] delegate in
            guard let self else { return }
            delegate?.pumpManager(self, didReadReservoirValue: units, at: Date()) { _ in }
        }
    }

    /// The reservoir the pump last reported; nil until a pump is paired and has answered once.
    public var currentReservoir: Decimal? {
        guard isOnboarded, driver.pumpState.isInitialized else { return nil }
        return Decimal(driver.pumpState.reservoirUnits)
    }

    private func fireHeartbeat() {
        lock.lock()
        let wanted = mustProvideBLEHeartbeat
        lock.unlock()
        if !wanted { return }
        pumpDelegate.notify { [weak self] delegate in
            guard let self else { return }
            delegate?.pumpManagerBLEHeartbeatDidFire(self)
        }
    }

    // The status the app shows

    var insulinType: InsulinType? { settings.state.insulinType.flatMap { InsulinType(rawValue: $0) } }

    public var lastSync: Date? {
        let at = driver.pumpState.lastConnection
        return at > 0 ? ApexHostRows.date(at) : nil
    }

    public var status: PumpManagerStatus {
        let pump = driver.pumpState
        let temp = rows.runningDose()
        let kind = pump.suspended ? "suspended" : (temp != nil ? "temp" : "active")
        lock.lock()
        if kind != basalKind {
            basalKind = kind
            basalSince = Date()
        }
        let since = basalSince
        let phase = bolusPhase
        lock.unlock()
        let basal: PumpManagerStatus.BasalDeliveryState =
            if pump.suspended {
                .suspended(since)
            } else if let temp {
                .tempBasal(temp)
            } else {
                .active(since)
            }
        let bolus: PumpManagerStatus.BolusState = switch phase {
        case .none: .noBolus
        case .initiating: .initiating
        case let .running(dose): .inProgress(dose)
        case .canceling: .canceling
        }
        let device = HKDevice(
            name: localizedTitle, manufacturer: "Apex", model: "TruCare III", hardwareVersion: nil,
            firmwareVersion: pump.version?.firmwareText, softwareVersion: nil, localIdentifier: settings.state.serialNumber,
            udiDeviceIdentifier: nil
        )
        return PumpManagerStatus(
            timeZone: TimeZone.current, device: device, pumpBatteryChargeRemaining: pump.batteryPercent.map { Double($0) / 100.0 },
            basalDeliveryState: basal, bolusState: bolus, insulinType: insulinType,
            deliveryIsUncertain: driver.deliveryIsUncertain
        )
    }

    /// Tell the app the status when it is not the one told last.
    func refreshStatus() {
        let now = status
        lock.lock()
        let before = lastStatus
        lastStatus = now
        lock.unlock()
        guard let before else { return }
        if before == now { return }
        pumpDelegate.notify { [weak self] delegate in
            guard let self else { return }
            delegate?.pumpManager(self, didUpdate: now, oldStatus: before)
        }
        statusObservers.forEach { [weak self] observer in
            guard let self else { return }
            observer.pumpManager(self, didUpdate: now, oldStatus: before)
        }
    }

    // Alerts of the app

    public func acknowledgeAlert(alertIdentifier: LoopKit.Alert.AlertIdentifier) async throws {
        if alertIdentifier == ApexAlerts.accountOpen {
            settings.update { $0.accountOpen = false }
            log.info("Apex: the user read the alert of the bolus account, insulin commands go again")
        }
    }

    public func getSoundBaseURL() -> URL? { nil }

    public func getSounds() -> [LoopKit.Alert.Sound] { [] }
}
