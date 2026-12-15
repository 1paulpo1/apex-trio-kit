import ApexCore
import Foundation
import LoopKit

/// An error of the kit with its text, for the app to show.
struct ApexKitError: LocalizedError {

    let text: String

    init(_ text: String) {
        self.text = text
    }

    var errorDescription: String? { text }
}

/// The driver's alerts and notices as alerts of the app, with their texts.
final class ApexAlerts: ApexNotifier {

    var issue: ((LoopKit.Alert) -> Void)?
    var retract: ((LoopKit.Alert.Identifier) -> Void)?

    /// The identifier of the alert that tells the bolus account is open.
    static let accountOpen = "accountOpen"

    /// The alert name for one active pump alarm code.
    static func pumpAlarmName(_ code: Int) -> String {
        "pumpAlarm-\(code)"
    }

    /// Post one active pump alarm. The pump is already signalling, so this is critical.
    func pumpAlarm(code: Int) {
        let alarm = ApexPumpAlarm(code: code)
        show(Self.pumpAlarmName(code), title: alarm.title, body: alarm.body, urgent: true)
    }

    /// Retract the alert for one pump alarm that has cleared.
    func dismissPumpAlarm(code: Int) {
        retract?(Self.identifier(Self.pumpAlarmName(code)))
    }

    static func identifier(_ name: String) -> LoopKit.Alert.Identifier {
        LoopKit.Alert.Identifier(managerIdentifier: ApexPumpManager.pluginIdentifier, alertIdentifier: name)
    }

    func post(_ alert: ApexAlert, detail: String, urgent: Bool) {
        show(alert.rawValue, title: Self.title(alert), body: detail, urgent: urgent)
    }

    func dismiss(_ alert: ApexAlert) {
        retract?(Self.identifier(alert.rawValue))
    }

    /// A notice of the bolus account. Each is its own alert, named by its kind and its moment.
    func notice(_ notice: HostWrite.Notice) {
        let time = DateFormatter.localizedString(from: ApexHostRows.date(notice.atMs), dateStyle: .none, timeStyle: .short)
        let units = String(format: "%.3f", notice.units)
        let body = switch notice.kind {
        case .journalFault: "The pump did not write the record of one bolus near \(time). Its amount, \(units) U, was taken from the pump's daily statistics."
        case .journalFaultUnknown: "The pump did not write the record of one bolus near \(time), and its statistics do not tell the amount. Nothing was written for it."
        case .faultsShared: "One day has more than one bolus record the pump did not write. \(units) U of that day went to the first of them, near \(time)."
        case .oursNoRecord: "The bolus ordered at \(time) left no record on the pump. By the pump's statistics it delivered \(units) U."
        case .implausibleRow: "The pump reported a bolus of \(units) U near \(time), more than its reservoir held. Nothing was written for it."
        case .journalMismatch: "The bolus records of the pump do not sum to its statistics: \(units) U has no record. No insulin command goes until you have read this."
        case .journalMismatchAgain: "The bolus records did not sum to the statistics a second time in one day, by \(units) U. This is an error of the driver: please tell the developer."
        }
        show("\(notice.kind.rawValue)-\(notice.atMs)", title: "Apex: bolus account", body: body, urgent: false)
    }

    /// The bolus account could not be settled: the app has no way to open its loop from a pump, so the
    /// kit takes no insulin command until the user has read this alert.
    func accountOpened() {
        show(
            Self.accountOpen, title: "Apex: bolus account not settled",
            body: "The driver could not settle the bolus account of the pump. It takes no bolus and no temporary basal until you confirm this alert. Check the pump's history first.",
            urgent: true
        )
    }

    private func show(_ name: String, title: String, body: String, urgent: Bool) {
        let foreground = LoopKit.Alert.Content(title: title, body: body, acknowledgeActionButtonLabel: "OK")
        // The lock screen shows the background content to anyone holding the phone, so it stays neutral:
        // no dose, rate or time from the detailed body above may reach it.
        let background = LoopKit.Alert.Content(title: title, body: "Tap to open Apex.", acknowledgeActionButtonLabel: "OK")
        issue?(LoopKit.Alert(
            identifier: Self.identifier(name), foregroundContent: foreground, backgroundContent: background, trigger: .immediate,
            interruptionLevel: urgent ? .critical : .timeSensitive
        ))
    }

    private static func title(_ alert: ApexAlert) -> String {
        switch alert {
        case .pumpNoAnswer: "Apex: the pump does not answer"
        case .codeFault: "Apex: error of the driver"
        case .startFailed: "Apex: no start with the pump"
        case .unsupportedPump: "Apex: this pump is not supported"
        case .limitsBelowHost: "Apex: the pump's limits are too low"
        case .passwordRefused: "Apex: the pump refused the password"
        case .pumpSettings: "Apex: pump settings"
        case .versionUnread: "Apex: the pump's version was not read"
        }
    }
}

/// How urgently a pump alarm needs attention on the pump screen.
enum ApexAlarmSeverity: Equatable {
    case critical, attention
}

/// A pump alarm as the app names it. Codes without a confirmed label stay generic.
struct ApexPumpAlarm: Equatable {

    let code: Int

    var title: String {
        switch code {
        case 3: "Apex: button error"
        case 5: "Apex: pump battery depleted"
        case 13: "Apex: reservoir empty"
        // Code 14 is confirmed by the pump screen label, not by a second observation.
        case 14: "Apex: daily limit reached"
        default: "Apex: pump alarm (code \(code))"
        }
    }

    var body: String {
        switch code {
        case 3: "The pump reports a button error. Clear the alarm on the pump."
        case 5: "Replace the pump battery now."
        case 13: "Change the reservoir now."
        case 14: "The pump's daily insulin limit has been reached. Check the pump."
        default: "The pump reports alarm code \(code). Check the pump and clear the alarm."
        }
    }

    var severity: ApexAlarmSeverity {
        switch code {
        case 5, 13: .critical
        default: .attention
        }
    }

    var screenTitle: String {
        switch code {
        case 3, 5, 13, 14:
            let stripped = title.hasPrefix("Apex: ") ? String(title.dropFirst(6)) : title
            return stripped.prefix(1).uppercased() + String(stripped.dropFirst())
        default:
            return "Alarm code \(code)"
        }
    }
}

/// The pump alarm codes that appeared or cleared between two status reports.
struct ApexPumpAlarmDelta: Equatable {

    let issued: [Int]
    let retracted: [Int]

    static func between(old: Set<Int>, new: Set<Int>) -> ApexPumpAlarmDelta {
        ApexPumpAlarmDelta(
            issued: new.subtracting(old).sorted(),
            retracted: old.subtracting(new).sorted()
        )
    }
}

/// The progress of our bolus, as the app's bolus screen reads it.
final class ApexBolusProgress: DoseProgressReporter {

    private final class Weak {
        weak var observer: DoseProgressObserver?

        init(_ observer: DoseProgressObserver) {
            self.observer = observer
        }
    }

    private let lock = NSLock()
    private var observers: [Weak] = []
    private var value = DoseProgress(deliveredUnits: 0.0, percentComplete: 0.0)
    private let queue: DispatchQueue

    init(reportingOn queue: DispatchQueue) {
        self.queue = queue
    }

    var progress: DoseProgress {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func addObserver(_ observer: DoseProgressObserver) {
        lock.lock()
        observers.removeAll { $0.observer == nil }
        observers.append(Weak(observer))
        lock.unlock()
    }

    func removeObserver(_ observer: DoseProgressObserver) {
        lock.lock()
        observers.removeAll { $0.observer == nil || $0.observer === observer }
        lock.unlock()
    }

    /// The pump reported `delivered` U of the `ordered` U.
    func update(delivered: Double, ordered: Double) {
        lock.lock()
        value = DoseProgress(deliveredUnits: delivered, percentComplete: ordered > 0.0 ? min(delivered / ordered, 1.0) : 1.0)
        let told = observers.compactMap { $0.observer }
        lock.unlock()
        queue.async { told.forEach { $0.doseProgressReporterDidUpdate(self) } }
    }
}
