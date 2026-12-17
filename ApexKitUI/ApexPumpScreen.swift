import ApexBluetooth
import ApexCore
import Foundation
import LoopKit
import SwiftUI
import UIKit

/// What the pump screen shows: read from the driver every two seconds while the screen is open.
final class ApexPumpScreenModel: ObservableObject {

    struct Line: Identifiable, Equatable {
        let name: String
        let value: String
        var id: String { name }
    }

    /// Where the connection text stands on the freshness ladder, see `connectionSummary`.
    enum ConnectionCategory: Equatable {
        case notConnected
        case connecting
        case connected
        case stale
        case updated
    }

    /// Where delivery stands, for announcements: a rate change within a category is not a
    /// delivery change worth speaking over VoiceOver, a change of category is.
    enum DeliveryCategory: Equatable {
        case uninitialized
        case suspended
        case temporary
        case active
    }

    @Published var settings: ApexSettings?
    @Published var batteryVolts: Double?
    @Published var batteryPercent: Int?
    @Published var deliveryText = "—"
    @Published var reservoirText = "—"
    @Published var batteryText = "—"
    @Published var connectionText = "—"
    @Published var connectionCategory: ConnectionCategory = .notConnected
    @Published var deliverySpokenText = ApexPumpScreenModel.deliverySpoken(rate: nil, suspended: false, temp: false)
    @Published var reservoirSpokenText = ApexPumpScreenModel.reservoirSpoken(units: nil)
    @Published var batterySpokenText = ApexPumpScreenModel.batterySpoken(volts: nil, percent: nil)
    @Published var alarmCount = 0
    @Published var activeAlarmCodes: [Int] = []
    @Published var pumpLines: [Line] = []
    @Published var heartbeatPeriod: Int
    @Published var tracePublicInLog: Bool
    @Published var deepLogging: Bool
    @Published var message = ""
    @Published var busy = false
    @Published var isSuspended = false
    @Published var isTempBasal = false
    @Published var pumpLocked = false
    @Published var hasAlarm = false
    @Published var unsupported = false
    @Published var initialized = false
    @Published var actionBusy = false
    @Published var actionName: String?
    @Published var actionError: String?
    @Published var passwordNotice: String?
    @Published var settingsBusy = false
    @Published var settingsError: String?

    private let pumpManager: ApexPumpManager
    private var timer: Timer?
    private var openCount = 0

    /// Seam for tests: production writes through the driver, which re-checks its blockers at
    /// apply time and reports a refusal as a failure.
    var settingsWriter: (@escaping (inout ApexSettings) -> Void, @escaping (ApexFailure?) -> Void) -> Void

    /// Seam for tests: post a VoiceOver announcement. At most one post per read, and only on a
    /// category transition, see `announcementText`.
    var announce: (String) -> Void = { text in
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    /// The categories the last read announced against; nil until the first read sets the
    /// baseline those comparisons are made from.
    private var announcedDeliveryCategory: DeliveryCategory?
    private var announcedConnectionCategory: ConnectionCategory?
    private var announcedHasAlarm: Bool?

    /// A change made while a write is in flight, queued behind it (composed, so the latest
    /// change to a field wins). Depth 1: further changes compose onto it.
    private var pendingSettingsChange: ((inout ApexSettings) -> Void)?
    /// The settings to show while a write is in flight: the displayed settings with the
    /// in-flight and queued changes applied, so the pickers never snap back.
    private var pendingSettingsOverlay: ApexSettings?

    init(_ pumpManager: ApexPumpManager) {
        self.pumpManager = pumpManager
        settingsWriter = { change, completion in
            pumpManager.driver.changeSettings(change, completion: completion)
        }
        heartbeatPeriod = ApexConst.heartbeatPeriod(pumpManager.settings.state.heartbeatPeriod)
        tracePublicInLog = pumpManager.settings.state.tracePublicInLog
        deepLogging = pumpManager.settings.state.deepLogging
        read()
    }

    deinit { timer?.invalidate() }

    func open() {
        openCount += 1
        read()
        guard openCount == 1 else { return }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in self?.read() }
    }

    func close() {
        openCount = max(0, openCount - 1)
        guard openCount == 0 else { return }
        timer?.invalidate()
        timer = nil
    }

    var logText: String { pumpManager.log.lines.joined(separator: "\n") }

    var alarmDuration: Int {
        settings?.alarmDuration ?? pumpManager.settings.state.alarmDuration
    }

    /// Every persistent reason settings cannot be changed, in the established order.
    var settingsDisabledReasons: [String] {
        var reasons: [String] = []
        if !initialized {
            reasons.append(String(localized: "Waiting for the pump.", comment: "Apex reason settings cannot be changed yet"))
        }
        if unsupported {
            reasons.append(String(localized: "This pump's protocol is not supported.", comment: "Apex reason settings cannot be changed: unsupported pump protocol"))
        }
        if isSuspended {
            reasons.append(String(localized: "Resume delivery to change settings.", comment: "Apex reason settings cannot be changed while delivery is suspended"))
        }
        if hasAlarm {
            reasons.append(String(localized: "Clear the pump's alarm to change settings.", comment: "Apex reason settings cannot be changed while a pump alarm is active"))
        }
        if pumpLocked {
            reasons.append(String(localized: "The pump is locked. Unlock it on the pump to change settings.", comment: "Apex reason settings cannot be changed while the pump is locked"))
        }
        if settings == nil {
            reasons.append(String(localized: "Waiting for the pump's settings.", comment: "Apex reason settings cannot be changed before they are read"))
        }
        return reasons
    }

    var canChangeSettings: Bool {
        // Not `!settingsBusy`: a change during a write is queued behind it, see `changeSettings`.
        settingsDisabledReasons.isEmpty && !busy && !actionBusy
    }

    private func read() {
        let pump = pumpManager.driver.pumpState
        let state = pumpManager.settings.state

        // Each `@Published` is assigned only when it changed: this read runs every two seconds
        // while the screen is open, and an unchanged assignment would still republish the screen.
        let newInitialized = pump.isInitialized
        let newIsSuspended = pump.isInitialized && pump.suspended
        let newPumpLocked = pump.locked
        let newActiveAlarmCodes = Array(Set(pump.activeAlarmCodes)).sorted()
        let newHasAlarm = !newActiveAlarmCodes.isEmpty
        let newUnsupported = pump.unsupported
        // While a write is in flight the overlay stands in for the pump's settings, which
        // have not caught up yet; every other value still comes from the pump.
        let newSettings = (settingsBusy ? pendingSettingsOverlay : nil) ?? pump.settings
        let newBatteryVolts = pump.statusV2?.batteryVolts
        let newBatteryPercent = pump.batteryPercent

        let newDeliveryText: String
        let newReservoirText: String
        if !pump.isInitialized {
            newDeliveryText = "—"
            newReservoirText = "—"
        } else if pump.suspended {
            newDeliveryText = "Suspended"
            newReservoirText = String(format: "%.1f U", pump.reservoirUnits)
        } else if pump.tbrActive {
            newDeliveryText = String(format: "%.3f U/h temp", pump.tbrRate)
            newReservoirText = String(format: "%.1f U", pump.reservoirUnits)
        } else {
            newDeliveryText = String(format: "%.3f U/h", pump.scheduledBasalRate)
            newReservoirText = String(format: "%.1f U", pump.reservoirUnits)
        }

        let newBatteryText: String
        if let volts = newBatteryVolts, let percent = newBatteryPercent {
            newBatteryText = String(format: "%.2f V (gauge %d%%)", volts, percent)
        } else if let volts = newBatteryVolts {
            newBatteryText = String(format: "%.2f V", volts)
        } else if let percent = newBatteryPercent {
            newBatteryText = "gauge \(percent)%"
        } else {
            newBatteryText = "—"
        }

        let newAlarmCount = newActiveAlarmCodes.count
        let ageSeconds: TimeInterval? = pump.lastConnection > 0
            ? max(0, Date().timeIntervalSince1970 - Double(pump.lastConnection) / 1_000)
            : nil
        let summary = Self.connectionSummary(
            linkConnected: pumpManager.link.isConnected,
            linkConnecting: pumpManager.link.isConnecting,
            initialized: pump.isInitialized,
            stale: pumpManager.pumpDataIsStale,
            ageSeconds: ageSeconds
        )
        let newConnectionText = summary.text
        let newConnectionCategory = summary.category

        let newDeliveryCategory: DeliveryCategory
        let newDeliverySpokenText: String
        if !pump.isInitialized {
            newDeliveryCategory = .uninitialized
            newDeliverySpokenText = Self.deliverySpoken(rate: nil, suspended: false, temp: false)
        } else if pump.suspended {
            newDeliveryCategory = .suspended
            newDeliverySpokenText = Self.deliverySpoken(rate: pump.scheduledBasalRate, suspended: true, temp: false)
        } else if pump.tbrActive {
            newDeliveryCategory = .temporary
            newDeliverySpokenText = Self.deliverySpoken(rate: pump.tbrRate, suspended: false, temp: true)
        } else {
            newDeliveryCategory = .active
            newDeliverySpokenText = Self.deliverySpoken(rate: pump.scheduledBasalRate, suspended: false, temp: false)
        }
        let newIsTempBasal = newDeliveryCategory == .temporary
        let newReservoirSpokenText = pump.isInitialized
            ? Self.reservoirSpoken(units: pump.reservoirUnits)
            : Self.reservoirSpoken(units: nil)
        let newBatterySpokenText = Self.batterySpoken(volts: newBatteryVolts, percent: newBatteryPercent)
        let newAlarmAnnouncementText = newHasAlarm
            ? Self.alarmText(alarmCount: newAlarmCount)
            : String(localized: "Pump alarm cleared", comment: "Apex announcement when the pump alarm is no longer active")

        var pumpNow: [Line] = []
        pumpNow.append(Line(name: "Serial number", value: state.serialNumber))
        if let version = pump.version {
            pumpNow.append(Line(name: "Firmware", value: version.firmwareText))
            pumpNow.append(Line(name: "Protocol", value: version.protocolText + (version.supported ? "" : ", not supported")))
        }
        pumpNow.append(Line(name: "Link", value: "\(pumpManager.link.state)"))
        pumpNow.append(Line(name: "Last answer", value: Self.time(pump.lastConnection)))
        pumpNow.append(Line(name: "Last heartbeat", value: Self.time(pump.lastHeartbeatAtMs)))

        if initialized != newInitialized { initialized = newInitialized }
        if isSuspended != newIsSuspended { isSuspended = newIsSuspended }
        if isTempBasal != newIsTempBasal { isTempBasal = newIsTempBasal }
        if pumpLocked != newPumpLocked { pumpLocked = newPumpLocked }
        if hasAlarm != newHasAlarm { hasAlarm = newHasAlarm }
        if alarmCount != newAlarmCount { alarmCount = newAlarmCount }
        if activeAlarmCodes != newActiveAlarmCodes { activeAlarmCodes = newActiveAlarmCodes }
        if unsupported != newUnsupported { unsupported = newUnsupported }
        if settings != newSettings { settings = newSettings }
        if batteryVolts != newBatteryVolts { batteryVolts = newBatteryVolts }
        if batteryPercent != newBatteryPercent { batteryPercent = newBatteryPercent }
        if deliveryText != newDeliveryText { deliveryText = newDeliveryText }
        if reservoirText != newReservoirText { reservoirText = newReservoirText }
        if batteryText != newBatteryText { batteryText = newBatteryText }
        if connectionText != newConnectionText { connectionText = newConnectionText }
        if connectionCategory != newConnectionCategory { connectionCategory = newConnectionCategory }
        if deliverySpokenText != newDeliverySpokenText { deliverySpokenText = newDeliverySpokenText }
        if reservoirSpokenText != newReservoirSpokenText { reservoirSpokenText = newReservoirSpokenText }
        if batterySpokenText != newBatterySpokenText { batterySpokenText = newBatterySpokenText }
        if pumpLines != pumpNow { pumpLines = pumpNow }

        let newHeartbeatPeriod = ApexConst.heartbeatPeriod(state.heartbeatPeriod)
        if heartbeatPeriod != newHeartbeatPeriod { heartbeatPeriod = newHeartbeatPeriod }
        if tracePublicInLog != state.tracePublicInLog { tracePublicInLog = state.tracePublicInLog }
        if deepLogging != state.deepLogging { deepLogging = state.deepLogging }
        // Announcements fire only on category transitions: the first read establishes the
        // baseline silently, and a read that changes several categories posts once, joined.
        let announcement = Self.announcementText(
            previousDelivery: announcedDeliveryCategory, delivery: newDeliveryCategory,
            deliverySpokenText: newDeliverySpokenText,
            previousConnection: announcedConnectionCategory, connection: newConnectionCategory,
            connectionText: newConnectionText,
            previousAlarm: announcedHasAlarm, alarm: newHasAlarm, alarmText: newAlarmAnnouncementText
        )
        announcedDeliveryCategory = newDeliveryCategory
        announcedConnectionCategory = newConnectionCategory
        announcedHasAlarm = newHasAlarm
        if let announcement { announce(announcement) }
    }

    func setHeartbeatPeriod(_ minutes: Int) {
        heartbeatPeriod = minutes
        pumpManager.settings.update { $0.heartbeatPeriod = minutes }
    }

    func setTracePublicInLog(_ value: Bool) {
        tracePublicInLog = value
        pumpManager.settings.update { $0.tracePublicInLog = value }
    }

    func setDeepLogging(_ value: Bool) {
        deepLogging = value
        pumpManager.settings.update { $0.deepLogging = value }
    }

    func changeSettings(_ change: @escaping (inout ApexSettings) -> Void) {
        // `canChangeSettings` no longer includes `settingsBusy`: a change made while a write
        // is in flight is queued behind it instead of being dropped silently. The persistent
        // blockers (and `busy`/`actionBusy`) still refuse here as before; a queued change that
        // meanwhile meets a new blocker is refused by the driver at apply time and surfaces
        // through `settingsError` on the completion path below.
        guard canChangeSettings else { return }
        if settingsBusy {
            if let previous = pendingSettingsChange {
                pendingSettingsChange = { settings in
                    previous(&settings)
                    change(&settings)
                }
            } else {
                pendingSettingsChange = change
            }
            if var overlay = pendingSettingsOverlay ?? settings ?? pumpManager.driver.pumpState.settings {
                change(&overlay)
                pendingSettingsOverlay = overlay
                settings = overlay
            }
            return
        }
        startSettingsWrite(change)
    }

    /// Start the one write in flight, showing `change` optimistically over the current settings.
    private func startSettingsWrite(_ change: @escaping (inout ApexSettings) -> Void) {
        settingsBusy = true
        settingsError = nil
        if var overlay = settings ?? pumpManager.driver.pumpState.settings {
            change(&overlay)
            pendingSettingsOverlay = overlay
            settings = overlay
        }
        settingsWriter(change) { [weak self] failure in
            DispatchQueue.main.async {
                guard let self else { return }
                if let failure {
                    // The queued change goes with the failure: dropped, but the error is shown
                    // and the display reverts to the pump's settings.
                    self.settingsBusy = false
                    self.settingsError = failure.text
                    self.pendingSettingsChange = nil
                    self.pendingSettingsOverlay = nil
                    self.read()
                } else if let pending = self.pendingSettingsChange {
                    self.pendingSettingsChange = nil
                    // Re-overlay from the now-current settings for the queued write, which
                    // starts inside this same hop so exactly one write stays in flight.
                    self.pendingSettingsOverlay = nil
                    self.read()
                    self.startSettingsWrite(pending)
                } else {
                    self.settingsBusy = false
                    self.pendingSettingsOverlay = nil
                    self.read()
                }
            }
        }
    }

    func suspend() { perform(.suspend) }
    func resume() { perform(.resume) }

    private enum Action { case suspend, resume }

    private func perform(_ action: Action) {
        actionBusy = true
        actionName = action == .suspend
            ? String(localized: "Suspending delivery", comment: "Apex spinner label while a suspend is confirmed")
            : String(localized: "Resuming delivery", comment: "Apex spinner label while a resume is confirmed")
        actionError = nil
        let done: (Error?) -> Void = { [weak self] error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.actionBusy = false
                self.actionName = nil
                if let error { self.actionError = error.localizedDescription }
                self.read()
            }
        }
        switch action {
        case .suspend: pumpManager.suspendDelivery(completion: done)
        case .resume: pumpManager.resumeDelivery(completion: done)
        }
    }

    /// Set the pump up for the app: the settings the driver needs, see `ApexPumpSetup.setupForApp`.
    func setupForApp() {
        busy = true
        message = "Writing the pump's settings."
        pumpManager.driver.setupForApp { [weak self] outcome in
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                self.message = outcome.failure ?? (outcome.enacted ? "The pump is set up for the app." : "The pump was set up already.")
                self.read()
            }
        }
    }

    /// Give the pump a new random Bluetooth password: the driver stores the new one, so it is never
    /// shown. Success is reported through `passwordNotice` on the pump screen, failure through
    /// `actionError`.
    func changePassword() {
        busy = true
        passwordNotice = nil
        message = "Changing the pump password."
        pumpManager.changePumpPassword { [weak self] failure in
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                if let failure {
                    self.message = failure
                    self.actionError = failure
                } else {
                    let notice = String(
                        localized: "The pump has a new Bluetooth password. The app stores it.",
                        comment: "Apex success notice after the pump Bluetooth password was changed"
                    )
                    self.passwordNotice = notice
                    self.message = notice
                }
                self.read()
            }
        }
    }

    /// The connection text on the freshness ladder: not connected, then connecting, then (once the
    /// pump has answered) no data while its heartbeat is overdue, then the age of the last answer.
    /// Connected with no answer yet keeps the plain link text.
    static func connectionSummary(
        linkConnected: Bool, linkConnecting: Bool, initialized: Bool, stale: Bool, ageSeconds: TimeInterval?
    ) -> (category: ConnectionCategory, text: String) {
        if !linkConnected && !linkConnecting {
            return (.notConnected, String(localized: "Not connected", comment: "Apex pump screen connection status when the link is down"))
        }
        if linkConnecting {
            return (.connecting, String(localized: "Connecting", comment: "Apex pump screen connection status while the link is coming up"))
        }
        if initialized && stale {
            return (.stale, String(localized: "Connected, no data", comment: "Apex pump screen connection status when the pump has not answered recently"))
        }
        if initialized, let ageSeconds {
            let now = Date()
            let age = relativeDateFormatter.localizedString(
                for: now.addingTimeInterval(-max(0, ageSeconds)), relativeTo: now
            )
            return (.updated, String(localized: "Connected · updated \(age)", comment: "Apex pump screen connection status with the age of the pump's last answer"))
        }
        return (.connected, String(localized: "Connected", comment: "Apex pump screen connection status when the link is up"))
    }

    /// The delivery value as VoiceOver should speak it: the visible abbreviations (`U/h`,
    /// `temp`, `—`) expanded, at the visible precision. A nil rate is the uninitialized pump.
    static func deliverySpoken(rate: Double?, suspended: Bool, temp: Bool) -> String {
        if suspended {
            return String(localized: "Suspended", comment: "Apex spoken pump delivery status while delivery is suspended")
        }
        guard let rate else { return noDataSpoken }
        let rateText = spokenRate(rate)
        return temp
            ? String(localized: "\(rateText) units per hour, temporary", comment: "Apex spoken pump delivery rate during a temporary basal")
            : String(localized: "\(rateText) units per hour", comment: "Apex spoken pump delivery rate")
    }

    /// The reservoir value as VoiceOver should speak it.
    static func reservoirSpoken(units: Double?) -> String {
        guard let units else { return noDataSpoken }
        let unitsText = String(format: "%.1f", units)
        return String(localized: "\(unitsText) units", comment: "Apex spoken pump reservoir amount")
    }

    /// The battery value as VoiceOver should speak it: what the pump reported, expanded.
    static func batterySpoken(volts: Double?, percent: Int?) -> String {
        switch (volts, percent) {
        case let (volts?, percent?):
            let voltsText = String(format: "%.2f", volts)
            return String(localized: "\(voltsText) volts, estimated \(percent) percent", comment: "Apex spoken pump battery charge, percent qualified as an estimate")
        case let (volts?, nil):
            let voltsText = String(format: "%.2f", volts)
            return String(localized: "\(voltsText) volts", comment: "Apex spoken pump battery voltage")
        case let (nil, percent?):
            return String(localized: "estimated \(percent) percent", comment: "Apex spoken pump battery charge percent, qualified as an estimate")
        case (nil, nil):
            return noDataSpoken
        }
    }

    /// The battery gauge icon for a percent: unknown before any status, never a full or empty battery.
    static func batteryIcon(percent: Int?) -> String {
        guard let percent else { return "questionmark.circle" }
        switch percent {
        case 75...:
            return "battery.100"
        case 50..<75:
            return "battery.75"
        case 25..<50:
            return "battery.50"
        case 10..<25:
            return "battery.25"
        default:
            return "battery.0"
        }
    }

    /// Whether the battery gauge reads low: at or below 10 percent, and never for unknown.
    static func batteryIsLow(percent: Int?) -> Bool {
        guard let percent else { return false }
        return percent <= 10
    }

    /// The pump-alarm text of the announcement: the count is shown only when more than one
    /// alarm is active.
    static func alarmText(alarmCount: Int) -> String {
        let base = String(localized: "Pump alarm", comment: "Apex announcement of an active pump alarm")
        return alarmCount > 1 ? "\(base) (\(alarmCount))" : base
    }

    /// One announcement for the categories that changed in a read, joining their new summary
    /// texts; nil when nothing changed. Nil previous categories are the first read's baseline,
    /// which is silent. The comparison is on categories, not texts, so an exact-text change
    /// within a category (a rate wiggle, an advancing age) never announces. The one exception
    /// is connected -> updated: the first answer landing during bring-up stays silent, so the
    /// two rungs are not announced in successive reads.
    static func announcementText(
        previousDelivery: DeliveryCategory?, delivery: DeliveryCategory, deliverySpokenText: String,
        previousConnection: ConnectionCategory?, connection: ConnectionCategory, connectionText: String,
        previousAlarm: Bool?, alarm: Bool, alarmText: String
    ) -> String? {
        guard let previousDelivery, let previousConnection, let previousAlarm else { return nil }
        var parts: [String] = []
        if previousDelivery != delivery { parts.append(deliverySpokenText) }
        // Connected -> updated stays silent (the stored category still advances in `read()`),
        // so bring-up does not post "Connected" and then "Connected · updated …" in succession.
        let connectionChanged = previousConnection != connection
            && !(previousConnection == .connected && connection == .updated)
        if connectionChanged { parts.append(connectionText) }
        if previousAlarm != alarm { parts.append(alarmText) }
        return parts.isEmpty ? nil : parts.joined(separator: "; ")
    }

    private static var noDataSpoken: String {
        String(localized: "no data", comment: "Apex spoken value when the pump has not provided data")
    }

    /// The delivery rate at the visible text's precision, without the trailing zeros speech
    /// would otherwise read out ("0.650" for a 0.65 rate, which the card shows as `0.650 U/h`).
    private static func spokenRate(_ rate: Double) -> String {
        var text = String(format: "%.3f", rate)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") || text.hasSuffix(",") { text.removeLast() }
        return text
    }

    // Cached instead of a fresh formatter per read. A static formatter freezes the locale at
    // first use, so a mid-session system locale change applies on next launch — as it does for
    // this screen's other localized strings.
    private static let relativeDateFormatter = RelativeDateTimeFormatter()

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .medium
        return formatter
    }()

    private static func time(_ ms: Int) -> String {
        if ms <= 0 { return "never" }
        return timeFormatter.string(from: ApexHostRows.date(ms))
    }
}

/// The pump's auto power off choice: off, or a number of hours.
private enum AutoPowerOffChoice: Hashable {
    case off
    case hours(Int)
}

struct ApexPumpScreen: View {

    @ObservedObject var model: ApexPumpScreenModel
    let done: () -> Void
    let remove: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var askRemove = false
    @State private var askSuspend = false
    @State private var askResume = false
    @State private var askChangePassword = false

    var body: some View {
        Form {
            Section {
                headerCard
                    .listRowInsets(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
            }
            if model.hasAlarm {
                Section {
                    ForEach(model.activeAlarmCodes, id: \.self) { code in
                        alarmRow(code)
                    }
                } header: {
                    Text("Active alarms")
                }
            }
            manageSection
            notificationsSection
            displaySection
            languageSection
            Section(header: Text("More")) {
                NavigationLink("Pump details") { ApexPumpDetailsView(model: model) }
                NavigationLink("Driver settings") { ApexPumpDriverView(model: model) }
            }
            Section(
                header: Text(String(
                    localized: "Security",
                    comment: "Apex pump screen section header for pump security settings"
                ))
            ) {
                Button {
                    askChangePassword = true
                } label: {
                    Text(String(
                        localized: "Change pump password",
                        comment: "Apex button that starts changing the pump Bluetooth password"
                    ))
                }
                .disabled(model.busy || model.actionBusy || model.settingsBusy)
                .alert(
                    Text(String(
                        localized: "Change the pump password?",
                        comment: "Apex confirmation title before changing the pump password"
                    )),
                    isPresented: $askChangePassword
                ) {
                    Button(String(
                        localized: "Change password",
                        comment: "Apex confirmation button that changes the pump password"
                    )) { model.changePassword() }
                    Button(String(
                        localized: "Cancel",
                        comment: "Apex confirmation alert cancel button"
                    ), role: .cancel) {}
                } message: {
                    Text(String(
                        localized: "The pump will get a new random Bluetooth password and the old one will stop working. The app stores the new password.",
                        comment: "Apex confirmation message before changing the pump password"
                    ))
                }
                if let notice = model.passwordNotice {
                    Text(notice)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Section(
                header: Text(String(
                    localized: "Danger zone",
                    comment: "Apex pump screen section header for destructive pump actions"
                ))
            ) {
                Button(role: .destructive) { askRemove = true }
                label: {
                    Text(String(
                        localized: "Remove pump",
                        comment: "Button to remove Apex Pump"
                    ))
                    .frame(maxWidth: .infinity)
                }
                if model.busy { ProgressView() }
            }
        }
        .navigationTitle("Apex TruCare III")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("Done") { done() }
            }
        }
        .alert("Remove the pump from the app?", isPresented: $askRemove) {
            Button("Remove", role: .destructive) { remove() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(String(
                localized: "The pump will keep delivering its current schedule. The app will no longer show its alarms or record insulin from it, and pairing the pump again will start fresh.",
                comment: "Apex confirmation message stating what removing the pump changes"
            ))
        }
        .onAppear { model.open() }
        .onDisappear { model.close() }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let image = UIImage(named: "apex-pump", in: Bundle(for: ApexPumpManager.self), compatibleWith: nil) {
                HStack {
                    Spacer()
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(height: 100)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 8)
                        .accessibilityHidden(true)
                    Spacer()
                }
            }

            if dynamicTypeSize >= .accessibility1 {
                // At accessibility sizes the two-column grid would squeeze the values; one
                // column keeps every block fully visible, in the grid's reading order.
                VStack(spacing: 10) {
                    primaryMetricTile(
                        title: "Delivery",
                        value: model.deliveryText,
                        spoken: model.deliverySpokenText,
                        icon: deliveryIcon,
                        tint: deliveryTint,
                        sensitive: true
                    )
                    primaryMetricTile(
                        title: "Reservoir",
                        value: model.reservoirText,
                        spoken: model.reservoirSpokenText,
                        icon: "cylinder.fill",
                        tint: .blue,
                        sensitive: true
                    )
                }
            } else {
                HStack(alignment: .top, spacing: 10) {
                    primaryMetricTile(
                        title: "Delivery",
                        value: model.deliveryText,
                        spoken: model.deliverySpokenText,
                        icon: deliveryIcon,
                        tint: deliveryTint,
                        sensitive: true
                    )
                    Divider()
                    primaryMetricTile(
                        title: "Reservoir",
                        value: model.reservoirText,
                        spoken: model.reservoirSpokenText,
                        icon: "cylinder.fill",
                        tint: .blue,
                        sensitive: true
                    )
                }
            }

            // Secondary telemetry: Battery & Connection
            VStack(spacing: 0) {
                telemetryRow(
                    title: "Battery",
                    value: model.batteryText,
                    spoken: model.batterySpokenText,
                    icon: batteryIcon,
                    tint: batteryTint
                )
                Divider()
                    .padding(.leading, 40)
                telemetryRow(
                    title: "Connection",
                    value: model.connectionText,
                    spoken: model.connectionText,
                    icon: connectionIcon,
                    tint: connectionTint
                )
            }
    
            if !model.settingsDisabledReasons.isEmpty {
                Text(model.settingsDisabledReasons.joined(separator: "; "))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if model.settingsBusy {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Writing settings…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 4)
                .transition(.opacity)
            }
        }
        .padding(8)
    }

    private func alarmRow(_ code: Int) -> some View {
        let alarm = ApexPumpAlarm(code: code)
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(alarm.severity == .critical ? .red : .orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(alarm.screenTitle)
                    .fontWeight(.semibold)
                Text(alarm.body)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(alarm.screenTitle))
        .accessibilityValue(Text(alarm.body))
    }

    private func primaryMetricTile(
        title: String,
        value: String,
        spoken: String,
        icon: String,
        tint: Color,
        sensitive: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
            }

            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .lineLimit(dynamicTypeSize >= .accessibility1 ? nil : 1)
                .minimumScaleFactor(0.7)
                .fixedSize(horizontal: false, vertical: true)
                .privacySensitive(sensitive)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(12)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(spoken))
    }

    @ViewBuilder
    private func telemetryRow(
        title: String,
        value: String,
        spoken: String,
        icon: String,
        tint: Color
    ) -> some View {
        if dynamicTypeSize >= .accessibility1 {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(tint)
                        .accessibilityHidden(true)
                    Text(title)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Text(value)
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(spoken))
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(tint)
                    .frame(width: 18, alignment: .center)
                    .accessibilityHidden(true)

                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Spacer(minLength: 8)

                Text(value)
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(title))
            .accessibilityValue(Text(spoken))
        }
    }

    private var deliveryIcon: String {
        if model.isSuspended { return "pause.circle" }
        if model.isTempBasal { return "clock.arrow.circlepath" }
        return "arrow.right.square"
    }

    private var deliveryTint: Color {
        if !model.initialized { return .secondary }
        if model.isSuspended { return .orange }
        if model.isTempBasal { return .blue }
        return .accentColor
    }

    // Percent is an alkaline gauge derived from volts/bars; other chemistries are unsupported and may display inaccurately.
    private var batteryIcon: String {
        ApexPumpScreenModel.batteryIcon(percent: model.batteryPercent)
    }
    private var batteryTint: Color {
        ApexPumpScreenModel.batteryIsLow(percent: model.batteryPercent) ? .red : .secondary
    }

    private var connectionIcon: String {
        switch model.connectionCategory {
        case .notConnected: return "antenna.radiowaves.left.and.right.slash"
        case .connecting: return "ellipsis"
        case .connected, .updated: return "antenna.radiowaves.left.and.right"
        case .stale: return "exclamationmark.triangle"
        }
    }

    private var connectionTint: Color {
        switch model.connectionCategory {
        case .notConnected, .stale: return .orange
        case .connecting: return .secondary
        case .connected, .updated: return .green
        }
    }
    
    @ViewBuilder
    private func actionLabel(_ title: String, busy: String?) -> some View {
        if let busy {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
                Text(busy)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(busy))
        } else {
            Text(title).frame(maxWidth: .infinity)
        }
    }

    private var manageSection: some View {
        Section(
            header: Text("Manage"),
            footer: Text(String(
                localized: "Suspending stops all insulin until you resume it. The app does not restart delivery on its own. Bolus speed selects how fast the pump delivers a bolus: Normal or Slow.",
                comment: "Apex pump screen footer explaining indefinite suspend and the bolus speed choice"
            ))
        ) {
            if model.isSuspended {
                Button {
                    askResume = true
                } label: {
                    actionLabel(
                        String(localized: "Resume Delivery", comment: "Apex button that starts insulin delivery again"),
                        busy: model.actionBusy ? model.actionName ?? String(
                            localized: "Resuming delivery", comment: "Apex spinner label while a resume is confirmed"
                        ) : nil
                    )
                }
                .disabled(model.actionBusy || model.busy || model.settingsBusy)
                .alert(
                    Text(String(
                        localized: "Resume insulin delivery?",
                        comment: "Apex confirmation title before resuming delivery"
                    )),
                    isPresented: $askResume
                ) {
                    Button(String(
                        localized: "Resume Delivery",
                        comment: "Apex confirmation button that starts insulin delivery"
                    )) {
                        model.resume()
                    }
                    Button(String(
                        localized: "Cancel",
                        comment: "Apex confirmation alert cancel button"
                    ), role: .cancel) {}
                } message: {
                    Text(String(
                        localized: "The pump will resume the scheduled basal rate. The loop may then set a temporary basal.",
                        comment: "Apex confirmation message before resuming delivery"
                    ))
                }
            } else {
                // SUSPEND
                Button(role: .destructive) {
                    askSuspend = true
                } label: {
                    actionLabel(
                        String(localized: "Suspend Delivery", comment: "Apex button that stops all insulin delivery"),
                        busy: model.actionBusy ? model.actionName ?? String(
                            localized: "Suspending delivery", comment: "Apex spinner label while a suspend is confirmed"
                        ) : nil
                    )
                }
                .disabled(model.actionBusy || model.busy || model.settingsBusy)
                .alert(
                    Text(String(
                        localized: "Suspend insulin delivery?",
                        comment: "Apex confirmation title before stopping delivery"
                    )),
                    isPresented: $askSuspend
                ) {
                    Button(String(
                        localized: "Suspend Delivery",
                        comment: "Apex confirmation button that stops all insulin delivery"
                    ), role: .destructive) {
                        model.suspend()
                    }
                    Button(String(
                        localized: "Cancel",
                        comment: "Apex confirmation alert cancel button"
                    ), role: .cancel) {}
                } message: {
                    Text(String(
                        localized: "The pump will stop all insulin delivery until you resume it. The app will not restart it on its own.",
                        comment: "Apex confirmation message before stopping delivery"
                    ))
                }
            }
            if model.settings == nil {
                Text(String(
                    localized: "Waiting for the pump's settings.",
                    comment: "Apex manage section note while the pump's settings have not been read"
                ))
                .foregroundColor(.secondary)
            } else {
                Picker(String(
                    localized: "Bolus speed",
                    comment: "Apex manage section picker label for the pump's bolus delivery speed"
                ), selection: bolusSpeedBinding) {
                    Text(String(
                        localized: "Normal",
                        comment: "Apex bolus speed picker choice for the normal delivery speed"
                    )).tag(false)
                    Text(String(
                        localized: "Slow",
                        comment: "Apex bolus speed picker choice for the slow delivery speed"
                    )).tag(true)
                }
                .disabled(!model.canChangeSettings)
            }
        }
        .alert(
            Text(String(
                localized: "Delivery not changed",
                comment: "Apex alert title after a suspend or resume failure"
            )),
            isPresented: Binding(
                get: { model.actionError != nil },
                set: { if !$0 { model.actionError = nil } }
            )
        ) {
            Button(String(
                localized: "OK",
                comment: "Apex delivery error alert dismiss button"
            ), role: .cancel) {}
        } message: {
            Text(model.actionError ?? "")
        }
    }

    @State private var isLowReservoirPickerExpanded = false
    private var notificationsSection: some View {
        Section(
            header: Text("Notifications"),
            footer: Text("The pump warns on its own when the reservoir falls below this level. Trio only writes the setting and does not create an app alert for it.")
        ) {
            if model.settings == nil {
                Text("Waiting for the pump's settings.").foregroundColor(.secondary)
            } else {
                Group {
                    Picker("Signal", selection: signalBinding) {
                        Text("Sound").tag(ApexSettings.alarmTypeSound)
                        Text("Vibration").tag(ApexSettings.alarmTypeVibration)
                        Text("Sound + Vibration").tag(ApexSettings.alarmTypeBoth)
                    }
                    Picker("Duration", selection: durationBinding) {
                        Text("Long").tag(ApexSettings.alarmDurationLong)
                        Text("Normal").tag(ApexSettings.alarmDurationNormal)
                        Text("Short").tag(ApexSettings.alarmDurationShort)
                    }
                    HStack {
                        Text("Low reservoir")
                        Spacer()
                        Button {
                            withAnimation {
                                isLowReservoirPickerExpanded.toggle()
                            }
                        } label: {
                            HStack {
                                Text("\(lowReservoirUnits) U")
                                    .privacySensitive()
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.footnote)
                                    .fontWeight(.medium)
                            }
                        }
                    }
                    if isLowReservoirPickerExpanded {
                        Picker("Low reservoir", selection: lowReservoirUnitsBinding) {
                            ForEach(ApexSettings.lowInsulinUnitsRange, id: \.self) { units in
                                Text("\(units) U")
                                    .privacySensitive()
                                    .tag(units)
                            }
                        }
                        .pickerStyle(.wheel)
                        .labelsHidden()
                    }
                }
                .disabled(!model.canChangeSettings)
            }
        }
        .alert(
            "Settings not confirmed",
            isPresented: Binding(
                get: { model.settingsError != nil },
                set: { if !$0 { model.settingsError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.settingsError ?? "")
        }
    }

    private var displaySection: some View {
        Section(
            header: Text("Display"),
            footer: Text("Screen off turns off the display. Auto power off pushes the pump into deep sleep after inactivity.")
        ) {
            if model.settings == nil {
                Text("Waiting for the pump's settings.").foregroundColor(.secondary)
            } else {
                Group {
                    Picker("Brightness", selection: brightnessBinding) {
                        Text("10%").tag(0)
                        Text("30%").tag(1)
                        Text("50%").tag(2)
                        Text("60%").tag(3)
                        Text("80%").tag(4)
                        Text("100%").tag(5)
                    }
                    Picker("Screen off", selection: screenOffBinding) {
                        ForEach(ApexSettings.screenTimeoutOptions, id: \.raw) { option in
                            Text("\(option.seconds) s").tag(option.raw)
                        }
                    }
                    Picker("Auto power off", selection: autoPowerOffBinding) {
                        Text("Off").tag(AutoPowerOffChoice.off)
                        ForEach(1...8, id: \.self) { Text("\($0) h").tag(AutoPowerOffChoice.hours($0)) }
                    }
                }
                .disabled(!model.canChangeSettings)
            }
        }
    }

    private var languageSection: some View {
        Section(
            header: Text("Other"),
            footer: Text("Full pump lock is not provided here for safety reasons.")
        ) {
            if model.settings == nil {
                Text("Waiting for the pump's settings.").foregroundColor(.secondary)
            } else {
                Group {
                    Picker("Language", selection: languageBinding) {
                        Text("English").tag(true)
                        Text("Русский").tag(false)
                    }
                    Toggle("Keypad lock", isOn: keypadLockBinding)
                }
                .disabled(!model.canChangeSettings)
            }
        }
    }

    private var signalBinding: Binding<Int> {
        Binding(
            get: { model.settings?.alarmSignalType ?? ApexSettings.alarmTypeVibration },
            set: { value in model.changeSettings { $0.alarmSignalType = value } }
        )
    }

    private var durationBinding: Binding<Int> {
        Binding(
            get: { model.alarmDuration },
            set: { value in model.changeSettings { $0.alarmDuration = value } }
        )
    }

    private var lowReservoirUnits: Int {
        let range = ApexSettings.lowInsulinUnitsRange
        return min(max(model.settings?.lowInsulinUnits ?? range.lowerBound, range.lowerBound), range.upperBound)
    }

    private var lowReservoirUnitsBinding: Binding<Int> {
        Binding(
            get: { lowReservoirUnits },
            set: { value in model.changeSettings { $0.lowInsulinUnits = value } }
        )
    }

    private var brightnessBinding: Binding<Int> {
        Binding(
            get: { model.settings?.brightnessLevel ?? 0 },
            set: { value in model.changeSettings { $0.brightnessLevel = value } }
        )
    }

    private var screenOffBinding: Binding<Int> {
        Binding(
            get: { model.settings?.screenTimeoutRaw ?? 150 },
            set: { value in model.changeSettings { $0.screenTimeoutRaw = value } }
        )
    }

    private var languageBinding: Binding<Bool> {
        Binding(
            get: { model.settings?.english ?? true },
            set: { value in model.changeSettings { $0.english = value } }
        )
    }

    private var keypadLockBinding: Binding<Bool> {
        Binding(
            get: { model.settings?.keypadLock ?? false },
            set: { value in model.changeSettings { $0.keypadLock = value } }
        )
    }

    private var bolusSpeedBinding: Binding<Bool> {
        Binding(
            get: { model.settings?.lowBolusSpeed ?? false },
            set: { value in model.changeSettings { $0.lowBolusSpeed = value } }
        )
    }

    private var autoPowerOffBinding: Binding<AutoPowerOffChoice> {
        Binding(
            get: {
                guard let settings = model.settings, settings.autoOff else { return .off }
                return .hours(settings.autoOffHours)
            },
            set: { choice in
                switch choice {
                case .off:
                    model.changeSettings { $0.autoOff = false }
                case .hours(let hours):
                    model.changeSettings {
                        $0.autoOff = true
                        $0.autoOffHours = hours
                    }
                }
            }
        )
    }
}

struct ApexPumpDetailsView: View {

    @ObservedObject var model: ApexPumpScreenModel

    var body: some View {
        Form {
            Section(header: Text("Pump")) {
                ForEach(model.pumpLines) { ApexLineRow(line: $0) }
            }
        }
        .navigationTitle("Pump details")
        .onAppear { model.open() }
        .onDisappear { model.close() }
    }
}

private struct ApexLineRow: View {

    let line: ApexPumpScreenModel.Line

    var body: some View {
        HStack {
            Text(line.name)
            Spacer()
            Text(line.value)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.trailing)
                .privacySensitive()
        }
    }
}

struct ApexPumpDriverView: View {

    @ObservedObject var model: ApexPumpScreenModel
    @State private var askSetup = false

    private let setupWarning = "This writes extended boluses off, brightness 10%, vibration alarms, and screen off after 15 s. It can overwrite your Display and Notifications choices."

    var body: some View {
        Form {
            Section(
                header: Text("Heartbeat"),
                footer: Text("The pump tells the driver it is there once a period. A short period keeps the app's data fresh and uses more of the pump's battery.")
            ) {
                Picker("Heartbeat period", selection: Binding(get: { model.heartbeatPeriod }, set: { model.setHeartbeatPeriod($0) })) {
                    ForEach(ApexConst.heartbeatPeriods, id: \.self) { minutes in
                        Text("\(minutes) min").tag(minutes)
                    }
                }
            }
            
            Section(
                header: Text("Deep logging"),
                footer: Text("Exports then contain verbatim pump traffic, including the serial and any "
                     + "password-change payload. Logs may grow by roughly 1–2 MB per day. "
                     + "Turn off when the test is done.")
            ) {
                Toggle("Readable trace in exported log", isOn: Binding(get: { model.tracePublicInLog }, set: { model.setTracePublicInLog($0) }))
                Toggle("Deep BLE logging (raw traffic)", isOn: Binding(
                    get: { model.deepLogging },
                    set: { model.setDeepLogging($0) }
                ))
            }
            Section {
                NavigationLink("Driver log") { ApexLogView(model: model) }
            }
            Section(footer: Text(setupWarning + (model.message.isEmpty ? "" : "\n\n" + model.message))) {
                Button { askSetup = true } label: {
                    Text("Set up the pump for the app")
                        .frame(maxWidth: .infinity)
                }
                    .disabled(!model.canChangeSettings || model.settingsBusy)
                if model.busy { ProgressView() }
            }
        }
        .navigationTitle("Driver")
        .alert("Set up the pump for the app?", isPresented: $askSetup) {
            Button("Set up") { model.setupForApp() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(setupWarning)
        }
    }
}

/// The last lines of the driver's log, to read and to send.
struct ApexLogView: View {

    let model: ApexPumpScreenModel
    @State private var text = ""
    @ScaledMetric(relativeTo: .body) private var logFontSize: CGFloat = 10

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("This log contains the pump serial and dose history. Share it only with someone you trust.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.top, 8)
            ScrollView {
                Text(text)
                    .font(.system(size: logFontSize, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .textSelection(.enabled)
                    .privacySensitive()
            }
        }
        .navigationTitle("Driver log")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                ShareLink(item: text)
            }
        }
        .onAppear { text = model.logText }
    }
}

#if DEBUG
private enum ApexPumpPreview {


    static func model(
        suspended: Bool = false,
        tbrActive: Bool = false,
        tbrRate: Double = 0,
        initialized: Bool = true,
        reservoirUnits: Double = 161.9,
        scheduledBasalRate: Double = 0.65,
        batteryVolts: Double? = 1.38,
        batteryBars: Int = 2,
        activeAlarmCodes: [Int] = [],
        locked: Bool = false,
        heartbeatPeriod: Int = 5,
        lastConnectionAgeSeconds: Int = 0
    ) -> ApexPumpScreenModel {
        var state = ApexManagerState()
        state.serialNumber = "12345678"
        state.heartbeatPeriod = heartbeatPeriod
        let manager = ApexPumpManager(state: state)

        let settings = ApexSettings(
            lowBolusSpeed: false,
            keypadLock: true,
            autoOff: true,
            basalPatterns: false,
            dailyLimitEnabled: true,
            english: true,
            alarmSignalType: ApexSettings.alarmTypeVibration,
            brightnessLevel: 2,
            autoOffHours: 4,
            lowInsulinUnits: 35,
            lowInsulinHalfHours: 10,
            extendedBolusAllowed: false,
            bgReminder: true,
            alarmDuration: ApexSettings.alarmDurationNormal,
            screenTimeoutRaw: 150,
            dailyLimitUnits: 250,
            maxBasalRaw: 100,
            maxBolusRaw: 240
        )

        if initialized {
            let status = ApexStatusV1(
                activeProfileIndex: 0,
                clockSeconds: 0,
                reservoirUnits: reservoirUnits,
                deliveredTodayUnits: 0,
                lastStop: nil,
                tbrElapsedMinutes: 0,
                scheduledBasalRate: scheduledBasalRate,
                suspended: suspended,
                locked: locked,
                tbrActive: tbrActive,
                tbrRate: tbrRate,
                tbrMode: 0,
                activeAlarmCodes: activeAlarmCodes,
                tbrDurationMinutes: 0,
                batteryBars: batteryBars
            )
            let now = Int(Date().timeIntervalSince1970 * 1000)
            let readAtMs = now - lastConnectionAgeSeconds * 1000
            manager.driver.pumpState.applyStatus(status, raw: [], readAtMs: readAtMs, settings: settings)
            if let batteryVolts {
                manager.driver.pumpState.applyStatusV2(
                    ApexStatusV2(activeInsulinUnits: 0, batteryVolts: batteryVolts)
                )
            }
        }
        return ApexPumpScreenModel(manager)
    }
}

// MARK: - Header: delivery

#Preview("Apex pump") {
    NavigationStack {
        ApexPumpScreen(model: ApexPumpPreview.model(), done: {}, remove: {})
    }
}

#Preview("Apex pump suspended") {
    NavigationStack {
        ApexPumpScreen(model: ApexPumpPreview.model(suspended: true), done: {}, remove: {})
    }
}

#Preview("Apex pump temp basal") {
    NavigationStack {
        ApexPumpScreen(
            model: ApexPumpPreview.model(tbrActive: true, tbrRate: 1.25),
            done: {}, remove: {}
        )
    }
}

#Preview("Apex pump zero temp basal") {
    // Точный кейс со скриншота: "0.000 U/h temp" ломался на две строки.
    NavigationStack {
        ApexPumpScreen(
            model: ApexPumpPreview.model(tbrActive: true, tbrRate: 0),
            done: {}, remove: {}
        )
    }
}

#Preview("Apex pump uninitialized") {
    // Delivery / Reservoir / Battery = "—", секции настроек ждут данных.
    NavigationStack {
        ApexPumpScreen(model: ApexPumpPreview.model(initialized: false), done: {}, remove: {})
    }
}

// MARK: - Header: reservoir

#Preview("Apex pump low reservoir") {
    NavigationStack {
        ApexPumpScreen(model: ApexPumpPreview.model(reservoirUnits: 12.5), done: {}, remove: {})
    }
}

#Preview("Apex pump empty reservoir") {
    NavigationStack {
        ApexPumpScreen(model: ApexPumpPreview.model(reservoirUnits: 0.5), done: {}, remove: {})
    }
}

// MARK: - Header: battery

#Preview("Apex pump low battery") {
    NavigationStack {
        ApexPumpScreen(
            model: ApexPumpPreview.model(batteryVolts: 1.20, batteryBars: 1),
            done: {}, remove: {}
        )
    }
}

#Preview("Apex pump full battery") {
    NavigationStack {
        ApexPumpScreen(
            model: ApexPumpPreview.model(batteryVolts: 1.45, batteryBars: 4),
            done: {}, remove: {}
        )
    }
}

#Preview("Apex pump V1 battery only") {
    // Нет statusV2 → volts = nil; показываем gauge по V1 bars, а не "—".
    // Случай unknown ("—") покрывает превью uninitialized.
    NavigationStack {
        ApexPumpScreen(model: ApexPumpPreview.model(batteryVolts: nil), done: {}, remove: {})
    }
}

// MARK: - Header: alarms & lock

#Preview("Apex pump alarm") {
    NavigationStack {
        ApexPumpScreen(
            model: ApexPumpPreview.model(activeAlarmCodes: [1]),
            done: {}, remove: {}
        )
    }
}

#Preview("Apex pump multiple alarms") {
    NavigationStack {
        ApexPumpScreen(
            model: ApexPumpPreview.model(activeAlarmCodes: [1, 2, 3]),
            done: {}, remove: {}
        )
    }
}

#Preview("Apex pump alarms accessibility size") {
    NavigationStack {
        ApexPumpScreen(model: ApexPumpPreview.model(activeAlarmCodes: [5, 8]), done: {}, remove: {})
            .environment(\.dynamicTypeSize, .accessibility1)
    }
}

#Preview("Apex pump locked") {
    NavigationStack {
        ApexPumpScreen(model: ApexPumpPreview.model(locked: true), done: {}, remove: {})
    }
}

// MARK: - Header: stress combinations

#Preview("Apex pump worst case") {
    // Всё сразу: suspended + пустой резервуар + низкая батарея + две тревоги + lock.
    // Проверяет, как header и список причин блокировки переживают максимальную высоту.
    NavigationStack {
        ApexPumpScreen(
            model: ApexPumpPreview.model(
                suspended: true,
                reservoirUnits: 2.0,
                batteryVolts: 1.20,
                batteryBars: 1,
                activeAlarmCodes: [1, 2],
                locked: true
            ),
            done: {}, remove: {}
        )
    }
}

#Preview("Apex pump last connection age") {
    // Старый lastConnection при коротком heartbeat: в превью Connection всё ещё
    // "Not connected" (нет BLE); это не проверка staleness.
    NavigationStack {
        ApexPumpScreen(
            model: ApexPumpPreview.model(
                heartbeatPeriod: 1,
                lastConnectionAgeSeconds: 180
            ),
            done: {}, remove: {}
        )
    }
}

// MARK: - Secondary screens

#Preview("Apex pump details") {
    NavigationStack {
        ApexPumpDetailsView(model: ApexPumpPreview.model())
    }
}

#Preview("Apex driver") {
    NavigationStack {
        ApexPumpDriverView(model: ApexPumpPreview.model())
    }
}
#endif
