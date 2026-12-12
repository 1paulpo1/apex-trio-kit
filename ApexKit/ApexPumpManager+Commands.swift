import ApexCore
import Foundation
import HealthKit
import LoopKit

/// The app's commands, given to the driver. Each runs in its turn on the driver's one queue.
extension ApexPumpManager: PumpManager {

    // What the pump can do

    public static var onboardingMaximumBasalScheduleEntryCount: Int { ApexProtocol.basalSlots }

    /// The pump's step is 0.025 U and 0.025 U/h.
    public static var onboardingSupportedBasalRates: [Double] { (0...1000).map { Double($0) / 40.0 } }
    public static var onboardingSupportedBolusVolumes: [Double] { (1...1200).map { Double($0) / 40.0 } }
    public static var onboardingSupportedMaximumBolusVolumes: [Double] { onboardingSupportedBolusVolumes }

    public var supportedBasalRates: [Double] { Self.onboardingSupportedBasalRates }
    public var supportedBolusVolumes: [Double] { Self.onboardingSupportedBolusVolumes }
    public var supportedMaximumBolusVolumes: [Double] { Self.onboardingSupportedBolusVolumes }
    public var maximumBasalScheduleEntryCount: Int { ApexProtocol.basalSlots }
    public var minimumBasalScheduleEntryDuration: TimeInterval { TimeInterval(ApexProtocol.basalSlotSeconds) }
    public var pumpRecordsBasalProfileStartEvents: Bool { false }
    public var pumpReservoirCapacity: Double { 300.0 }

    public func roundToSupportedBolusVolume(units: Double) -> Double { ApexProtocol.onStep(units) }

    public func roundToSupportedBasalRate(unitsPerHour: Double) -> Double { ApexProtocol.onStep(unitsPerHour) }

    // The app's delegate and observers

    public var delegateQueue: DispatchQueue! {
        get { pumpDelegate.queue }
        set { pumpDelegate.queue = newValue }
    }

    public var pumpManagerDelegate: PumpManagerDelegate? {
        get { pumpDelegate.delegate }
        set {
            pumpDelegate.delegate = newValue
            if newValue != nil { delegateWasSet() }
        }
    }

    public func addStatusObserver(_ observer: PumpManagerStatusObserver, queue: DispatchQueue) {
        statusObservers.insert(observer, queue: queue)
    }

    public func removeStatusObserver(_ observer: PumpManagerStatusObserver) {
        statusObservers.removeElement(observer)
    }

    /// The pump's heartbeat brings the data: nothing is read here. The link and the heartbeat are looked at.
    public func ensureCurrentPumpData(completion: ((Date?) -> Void)?) {
        look()
        completion?(lastSync)
    }

    public func setMustProvideBLEHeartbeat(_ mustProvideBLEHeartbeat: Bool) {
        lock.lock()
        self.mustProvideBLEHeartbeat = mustProvideBLEHeartbeat
        lock.unlock()
    }

    // Bolus

    public func estimatedDuration(toBolus units: Double) -> TimeInterval {
        let slow = driver.pumpState.bolusIsSlow
        return Double(BolusTiming.durationMs(units: units, slowSpeed: slow)) / 1000.0
    }

    public func createBolusProgressReporter(reportingOn dispatchQueue: DispatchQueue) -> DoseProgressReporter? {
        lock.lock()
        defer { lock.unlock() }
        if case .none = bolusPhase { return nil }
        if bolusProgress == nil { bolusProgress = ApexBolusProgress(reportingOn: dispatchQueue) }
        return bolusProgress
    }

    /// The app is answered when the pump accepted the bolus, or when it is known that it did not.
    func enactBolus(units: Double, activationType: BolusActivationType, completion: @escaping (PumpManagerError?) -> Void) {
        if let closed = closedForInsulin() {
            completion(closed)
            return
        }
        let start = Date()
        let dose = DoseEntry(
            type: .bolus, startDate: start, endDate: start.addingTimeInterval(estimatedDuration(toBolus: units)), value: units,
            unit: .units, insulinType: insulinType, automatic: activationType.isAutomatic, isMutable: true
        )
        lock.lock()
        guard case .none = bolusPhase else {
            lock.unlock()
            completion(.deviceState(ApexKitError("a bolus of ours runs already")))
            return
        }
        bolusPhase = .initiating(dose)
        bolusStarted = completion
        bolusProgress = nil
        lock.unlock()
        refreshStatus()
        let type = activationType.isAutomatic ? ApexHostRows.smb : HostWrite.normal
        driver.deliverBolus(
            units: units, type: type,
            onProgress: { [weak self] delivered in self?.progress(delivered, of: units) },
            completion: { [weak self] result in self?.bolusEnded(result) }
        )
        // A cancel that arrived while the phase was `.initiating`, before the driver's
        // running flag was set, could not be forwarded by `cancelBolus` then. The flag is
        // set synchronously inside `deliverBolus`, so forward it now if the phase became
        // `.canceling` in that window.
        lock.lock()
        var canceling = false
        if case .canceling = bolusPhase { canceling = true }
        lock.unlock()
        if canceling { driver.requestStopBolus() }
    }

    /// The pump accepted our bolus: the app's command is answered, and the bolus runs.
    func bolusAccepted() {
        lock.lock()
        let answer = bolusStarted
        bolusStarted = nil
        if case let .initiating(dose) = bolusPhase { bolusPhase = .running(dose) }
        lock.unlock()
        answer?(nil)
        refreshStatus()
    }

    private func progress(_ delivered: Double, of units: Double) {
        lock.lock()
        let reporter = bolusProgress
        lock.unlock()
        reporter?.update(delivered: delivered, ordered: units)
    }

    private func bolusEnded(_ result: BolusCommand.Result) {
        lock.lock()
        let answer = bolusStarted
        bolusStarted = nil
        let cancel = pendingCancel
        pendingCancel = nil
        bolusPhase = .none
        bolusProgress = nil
        lock.unlock()
        // Not answered yet: the pump never accepted the bolus, or it ended with no first row.
        if result.success {
            answer?(nil)
        } else {
            answer?(Self.error(result.failure, otherwise: "the bolus was not delivered"))
        }
        if let cancel {
            if result.uncertain && !result.cancelAccepted && !result.completed {
                cancel(.failure(.uncertainDelivery))
            } else if result.cancelWasConfirmed {
                cancel(.success(nil))
            } else {
                cancel(.failure(Self.error(result.failure, otherwise: "the bolus was not cancelled")))
            }
        }
        refreshStatus()
    }

    /// Stop our bolus. What the pump delivered is in the row the driver writes when the bolus ends.
    public func cancelBolus(completion: @escaping (PumpManagerResult<DoseEntry?>) -> Void) {
        lock.lock()
        guard case .none = bolusPhase else {
            if pendingCancel != nil {
                lock.unlock()
                completion(.failure(.deviceState(ApexKitError("a cancel of this bolus is already waiting for the pump"))))
                return
            }
            pendingCancel = completion
            bolusPhase = .canceling
            let active = driver.bolusCommandActive
            lock.unlock()
            if active { driver.requestStopBolus() }
            refreshStatus()
            return
        }
        lock.unlock()
        completion(.success(nil))
    }

    // Temporary basal

    /// A length of nothing is the app's way to ask for the cancel.
    func enactTempBasal(unitsPerHour: Double, for duration: TimeInterval, completion: @escaping (PumpManagerError?) -> Void) {
        if duration < 1.0 {
            driver.cancelTempBasal { [weak self] outcome in self?.tempBasalAnswered(outcome, completion) }
            return
        }
        if let closed = closedForInsulin() {
            completion(closed)
            return
        }
        let minutes = Int((duration / 60.0).rounded())
        driver.setTempBasal(rate: unitsPerHour, minutes: minutes) { [weak self] outcome in self?.tempBasalAnswered(outcome, completion) }
    }

    private func tempBasalAnswered(_ outcome: TbrCommand.Outcome, _ completion: (PumpManagerError?) -> Void) {
        completion(outcome.failure.map { Self.error($0, otherwise: "") })
        refreshStatus()
    }

    /// Stop delivery in the driver's turn. The pump's status, not the acknowledgement, is the proof.
    public func suspendDelivery(completion: @escaping (Error?) -> Void) {
        guard isOnboarded else {
            completion(PumpManagerError.configuration(ApexKitError(String(
                localized: "No pump is paired.",
                comment: "Apex suspend error when there is no pump"
            ))))
            return
        }
        driver.suspendDelivery { [weak self] outcome in
            if let failure = outcome.failure {
                completion(Self.deliveryError(failure))
            } else {
                completion(nil)
            }
            self?.refreshStatus()
        }
    }

    /// Start delivery in the driver's turn. The pump's status, not the acknowledgement, is the proof.
    public func resumeDelivery(completion: @escaping (Error?) -> Void) {
        guard isOnboarded else {
            completion(PumpManagerError.configuration(ApexKitError(String(
                localized: "No pump is paired.",
                comment: "Apex resume error when there is no pump"
            ))))
            return
        }
        driver.resumeDelivery { [weak self] outcome in
            if let failure = outcome.failure {
                completion(Self.deliveryError(failure))
            } else {
                completion(nil)
            }
            self?.refreshStatus()
        }
    }

    // Basal schedule and limits

    public func syncBasalRateSchedule(
        items scheduleItems: [RepeatingScheduleValue<Double>], completion: @escaping (Result<BasalRateSchedule, Error>) -> Void
    ) {
        guard let schedule = BasalRateSchedule(dailyItems: scheduleItems, timeZone: TimeZone.current) else {
            completion(.failure(ApexKitError("the basal schedule is empty")))
            return
        }
        let sorted = scheduleItems.sorted { $0.startTime < $1.startTime }
        let rates = ApexPumpState.buildBasalSlots(
            rateAtSecondsFromMidnight: { seconds in
                (sorted.last { Int($0.startTime) <= seconds } ?? sorted[0]).value
            },
            roundToPumpStep: ApexProtocol.onStep
        )
        driver.setBasalSchedule(rates) { mismatch in
            if let mismatch {
                completion(.failure(ApexKitError("the basal schedule was not written to the pump: \(mismatch)")))
            } else {
                completion(.success(schedule))
            }
        }
    }

    /// The limits are kept; the driver writes them to the pump at its next heartbeat, see `ApexLimits`.
    /// A nil or invalid value leaves the stored pair alone, and a known pair stays known.
    public func syncDeliveryLimits(limits deliveryLimits: DeliveryLimits, completion: @escaping (Result<DeliveryLimits, Error>) -> Void) {
        let bolus = deliveryLimits.maximumBolus?.doubleValue(for: .internationalUnit)
        let basal = deliveryLimits.maximumBasalRate?.doubleValue(for: .internationalUnitsPerHour)
        _ = settings.applyLimits(maxBolusUnits: bolus, maxBasalRate: basal)
        completion(.success(deliveryLimits))
    }

    // Helpers

    /// Why no insulin command goes now by the kit's own state, or nil when one may.
    private func closedForInsulin() -> PumpManagerError? {
        if !isOnboarded { return .configuration(ApexKitError("no pump is paired")) }
        if settings.state.accountOpen {
            return .deviceState(ApexKitError("the bolus account of the pump is not settled; read the alert of the Apex driver first"))
        }
        return nil
    }

    /// The driver's typed delivery failure as localized text for the app. The driver's
    /// `ApexMessage.text` is for the log only and is never shown here.
    private static func deliveryError(_ failure: ApexMessage) -> PumpManagerError {
        let text: String
        switch failure {
        case .notConnected:
            text = String(
                localized: "The pump is not connected. Move closer and try again.",
                comment: "Apex suspend or resume error when the pump is out of range"
            )
        case .pumpLocked:
            text = String(
                localized: "The pump's keypad is locked. Unlock it on the pump and try again.",
                comment: "Apex suspend or resume error when the pump keypad is locked"
            )
        case .pumpAlarm:
            text = String(
                localized: "The pump has an active alarm. Clear it on the pump and try again.",
                comment: "Apex suspend or resume error when the pump has an alarm"
            )
        case .pumpUnsupported:
            text = String(
                localized: "This pump's protocol is not supported by the Apex driver.",
                comment: "Apex suspend or resume error for an unsupported pump"
            )
        case .refusedByPump:
            text = String(
                localized: "The pump refused the command.",
                comment: "Apex suspend or resume error when the pump refuses"
            )
        case .deliveryNotConfirmed:
            text = String(
                localized: "The pump did not confirm that delivery changed. Check the pump before relying on the app.",
                comment: "Apex suspend or resume error when the pump does not confirm the new state"
            )
        default:
            text = String(
                localized: "The pump did not change delivery. Check the pump and try again.",
                comment: "Apex suspend or resume error for any other failure"
            )
        }
        let error = ApexKitError(text)
        return failure == .notConnected ? .connection(error) : .deviceState(error)
    }

    private static func error(_ failure: ApexMessage?, otherwise text: String) -> PumpManagerError {
        if failure == .deliveryUncertain { return .uncertainDelivery }
        let error = ApexKitError(failure?.text ?? text)
        if failure == .notConnected { return .connection(error) }
        return .deviceState(error)
    }
}
