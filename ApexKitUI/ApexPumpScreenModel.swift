import ApexCore
import Foundation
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

    /// Where delivery stands. Drives the tile icon, tint and badge, and announcement transitions:
    /// a rate change within a category is not a delivery change worth speaking over VoiceOver, a
    /// change of category is.
    enum DeliveryCategory: Equatable {
        case uninitialized
        case suspended
        case temporary
        case active
    }

    /// Where the reservoir level stands. Drives the progress bar tint.
    enum ReservoirCategory: Equatable {
        case unknown
        case normal
        case low
        case critical
        case empty
    }

    /// Where the battery stands. Drives the tile tint: critical at or below 10 percent, low at or
    /// below 20 percent.
    enum BatteryCategory: Equatable {
        case unknown
        case normal
        case low
        case critical
    }

    /// The pump does not report its reservoir capacity. 300 U matches the common reservoir
    /// size for this class of pump; adjust here if the hardware differs.
    static let reservoirCapacityUnits: Double = 300

    @Published var settings: ApexSettings?
    @Published var batteryVolts: Double?
    @Published var batteryPercent: Int?

    // Delivery tile
    @Published var deliveryValueText = "—"
    @Published var deliveryBadgeText: String?
    @Published var deliveryCategory: DeliveryCategory = .uninitialized

    // Reservoir tile
    @Published var reservoirValueText = "—"
    @Published var reservoirProgress: Double?
    @Published var reservoirCategory: ReservoirCategory = .unknown

    // Battery tile
    @Published var batteryValueText = "—"
    @Published var batteryDetailText: String?
    @Published var batteryCategory: BatteryCategory = .unknown

    // Connection tile
    @Published var connectionValueText = "—"
    @Published var connectionDetailText: String?
    @Published var connectionCategory: ConnectionCategory = .notConnected

    // Spoken (VoiceOver) values — kept separate from the visual split.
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
    /// Seam for previews: the canvas has no Bluetooth link, so previews supply the link state the
    /// connection tile and details row show. Nil reads the real link.
    private let linkStateOverride: (connected: Bool, connecting: Bool)?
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

    init(_ pumpManager: ApexPumpManager, linkStateOverride: (connected: Bool, connecting: Bool)? = nil) {
        self.pumpManager = pumpManager
        self.linkStateOverride = linkStateOverride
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

    // MARK: - Read

    private func read() {
        let pump = pumpManager.driver.pumpState
        let state = pumpManager.settings.state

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

        // ── Delivery ────────────────────────────────────────────────
        let newDeliveryValueText: String
        let newDeliveryBadgeText: String?
        let newDeliveryCategory: DeliveryCategory
        let newDeliverySpokenText: String
        if !pump.isInitialized {
            newDeliveryValueText = "—"
            newDeliveryBadgeText = nil
            newDeliveryCategory = .uninitialized
            newDeliverySpokenText = Self.deliverySpoken(rate: nil, suspended: false, temp: false)
        } else if pump.suspended {
            newDeliveryValueText = "\(Self.rateText(0)) U/h"
            newDeliveryBadgeText = String(localized: "Suspended", comment: "Apex delivery badge while delivery is suspended")
            newDeliveryCategory = .suspended
            newDeliverySpokenText = Self.deliverySpoken(rate: pump.scheduledBasalRate, suspended: true, temp: false)
        } else if pump.tbrActive {
            newDeliveryValueText = "\(Self.rateText(pump.tbrRate)) U/h"
            newDeliveryBadgeText = String(localized: "Temp Basal", comment: "Apex delivery badge during a temporary basal")
            newDeliveryCategory = .temporary
            newDeliverySpokenText = Self.deliverySpoken(rate: pump.tbrRate, suspended: false, temp: true)
        } else {
            newDeliveryValueText = "\(Self.rateText(pump.scheduledBasalRate)) U/h"
            newDeliveryBadgeText = String(localized: "Scheduled", comment: "Apex delivery badge running scheduled basal")
            newDeliveryCategory = .active
            newDeliverySpokenText = Self.deliverySpoken(rate: pump.scheduledBasalRate, suspended: false, temp: false)
        }

        // ── Reservoir ───────────────────────────────────────────────
        let newReservoirValueText: String
        let newReservoirProgress: Double?
        let newReservoirCategory: ReservoirCategory
        let newReservoirSpokenText: String
        if !pump.isInitialized {
            newReservoirValueText = "—"
            newReservoirProgress = nil
            newReservoirCategory = .unknown
            newReservoirSpokenText = Self.reservoirSpoken(units: nil)
        } else {
            let units = pump.reservoirUnits
            newReservoirValueText = String(format: "%.1f U", units)
            newReservoirProgress = min(1.0, max(0.0, units / Self.reservoirCapacityUnits))
            let lowThreshold = Double(newSettings?.lowInsulinUnits ?? 20)
            if units <= 0 {
                newReservoirCategory = .empty
            } else if units <= 5 {
                newReservoirCategory = .critical
            } else if units <= lowThreshold {
                newReservoirCategory = .low
            } else {
                newReservoirCategory = .normal
            }
            newReservoirSpokenText = Self.reservoirSpoken(units: units)
        }

        // ── Battery ─────────────────────────────────────────────────
        // Percent is an alkaline gauge derived from volts/bars; other chemistries are unsupported
        // and may display inaccurately.
        let newBatteryValueText: String
        let newBatteryDetailText: String?
        let newBatteryCategory: BatteryCategory
        if let volts = newBatteryVolts, let percent = newBatteryPercent {
            newBatteryValueText = "≈ \(percent)%"
            newBatteryDetailText = String(format: "%.2f V", volts)
        } else if let volts = newBatteryVolts {
            newBatteryValueText = String(format: "%.2f V", volts)
            newBatteryDetailText = nil
        } else if let percent = newBatteryPercent {
            newBatteryValueText = "≈ \(percent)%"
            newBatteryDetailText = nil
        } else {
            newBatteryValueText = "—"
            newBatteryDetailText = nil
        }
        if let percent = newBatteryPercent {
            if percent <= 10 { newBatteryCategory = .critical }
            else if percent <= 20 { newBatteryCategory = .low }
            else { newBatteryCategory = .normal }
        } else {
            newBatteryCategory = .unknown
        }
        let newBatterySpokenText = Self.batterySpoken(volts: newBatteryVolts, percent: newBatteryPercent)

        // ── Connection ──────────────────────────────────────────────
        let ageSeconds: TimeInterval? = pump.lastConnection > 0
            ? max(0, Date().timeIntervalSince1970 - Double(pump.lastConnection) / 1_000)
            : nil
        let summary = Self.connectionSummary(
            linkConnected: linkStateOverride?.connected ?? pumpManager.link.isConnected,
            linkConnecting: linkStateOverride?.connecting ?? pumpManager.link.isConnecting,
            initialized: pump.isInitialized,
            stale: pumpManager.pumpDataIsStale,
            ageSeconds: ageSeconds
        )
        let linkLabel: String
        if let override = linkStateOverride {
            linkLabel = override.connected ? "ready" : (override.connecting ? "connecting" : "idle")
        } else {
            linkLabel = "\(pumpManager.link.state)"
        }
        let newConnectionValueText = summary.statusText
        let newConnectionDetailText = summary.detailText
        let newConnectionCategory = summary.category
        let newConnectionText = summary.text // combined, for VoiceOver announcements

        let newAlarmCount = newActiveAlarmCodes.count

        let newAlarmAnnouncementText = newHasAlarm
            ? Self.alarmText(alarmCount: newAlarmCount)
            : String(localized: "Pump alarm cleared", comment: "Apex announcement when the pump alarm is no longer active")

        var pumpNow: [Line] = []
        pumpNow.append(Line(name: "Serial number", value: state.serialNumber))
        if let version = pump.version {
            pumpNow.append(Line(name: "Firmware", value: version.firmwareText))
            pumpNow.append(Line(name: "Protocol", value: version.protocolText + (version.supported ? "" : ", not supported")))
        }
        pumpNow.append(Line(name: "Link", value: linkLabel))
        pumpNow.append(Line(name: "Last answer", value: Self.time(pump.lastConnection)))
        pumpNow.append(Line(name: "Last heartbeat", value: Self.time(pump.lastHeartbeatAtMs)))

        // Each `@Published` is assigned only when it changed: this read runs every two seconds
        // while the screen is open, and an unchanged assignment would still republish the screen.
        if initialized != newInitialized { initialized = newInitialized }
        if isSuspended != newIsSuspended { isSuspended = newIsSuspended }
        if pumpLocked != newPumpLocked { pumpLocked = newPumpLocked }
        if hasAlarm != newHasAlarm { hasAlarm = newHasAlarm }
        if alarmCount != newAlarmCount { alarmCount = newAlarmCount }
        if activeAlarmCodes != newActiveAlarmCodes { activeAlarmCodes = newActiveAlarmCodes }
        if unsupported != newUnsupported { unsupported = newUnsupported }
        if settings != newSettings { settings = newSettings }
        if batteryVolts != newBatteryVolts { batteryVolts = newBatteryVolts }
        if batteryPercent != newBatteryPercent { batteryPercent = newBatteryPercent }

        if deliveryValueText != newDeliveryValueText { deliveryValueText = newDeliveryValueText }
        if deliveryBadgeText != newDeliveryBadgeText { deliveryBadgeText = newDeliveryBadgeText }
        if deliveryCategory != newDeliveryCategory { deliveryCategory = newDeliveryCategory }
        if deliverySpokenText != newDeliverySpokenText { deliverySpokenText = newDeliverySpokenText }

        if reservoirValueText != newReservoirValueText { reservoirValueText = newReservoirValueText }
        if reservoirProgress != newReservoirProgress { reservoirProgress = newReservoirProgress }
        if reservoirCategory != newReservoirCategory { reservoirCategory = newReservoirCategory }
        if reservoirSpokenText != newReservoirSpokenText { reservoirSpokenText = newReservoirSpokenText }

        if batteryValueText != newBatteryValueText { batteryValueText = newBatteryValueText }
        if batteryDetailText != newBatteryDetailText { batteryDetailText = newBatteryDetailText }
        if batteryCategory != newBatteryCategory { batteryCategory = newBatteryCategory }
        if batterySpokenText != newBatterySpokenText { batterySpokenText = newBatterySpokenText }

        if connectionValueText != newConnectionValueText { connectionValueText = newConnectionValueText }
        if connectionDetailText != newConnectionDetailText { connectionDetailText = newConnectionDetailText }
        if connectionCategory != newConnectionCategory { connectionCategory = newConnectionCategory }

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

    // MARK: - Writes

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

    // MARK: - Pure helpers

    /// Returns split status/detail for the UI plus the combined string for announcements. The
    /// connection freshness ladder: not connected, then connecting, then (once the pump has
    /// answered) no data while its heartbeat is overdue, then the age of the last answer.
    /// Connected with no answer yet keeps the plain link text.
    static func connectionSummary(
        linkConnected: Bool, linkConnecting: Bool, initialized: Bool, stale: Bool, ageSeconds: TimeInterval?
    ) -> (category: ConnectionCategory, statusText: String, detailText: String?, text: String) {
        if !linkConnected && !linkConnecting {
            let s = String(localized: "Not connected", comment: "Apex pump screen connection status when the link is down")
            return (.notConnected, s, nil, s)
        }
        if linkConnecting {
            let s = String(localized: "Connecting", comment: "Apex pump screen connection status while the link is coming up")
            return (.connecting, s, nil, s)
        }
        if initialized && stale {
            let s = String(localized: "Connected", comment: "Apex pump screen connection status when link is up")
            let d = String(localized: "No recent data", comment: "Apex connection detail when the pump has not answered recently")
            let combined = String(localized: "Connected, no data", comment: "Apex pump screen connection status when the pump has not answered recently")
            return (.stale, s, d, combined)
        }
        if initialized, let ageSeconds {
            let now = Date()
            let age = relativeDateFormatter.localizedString(
                for: now.addingTimeInterval(-max(0, ageSeconds)), relativeTo: now
            )
            let s = String(localized: "Connected", comment: "Apex pump screen connection status when link is up")
            let d = String(localized: "Updated \(age)", comment: "Apex connection detail with the age of the pump's last answer")
            let combined = String(localized: "Connected · updated \(age)", comment: "Apex pump screen connection status with the age of the pump's last answer")
            return (.updated, s, d, combined)
        }
        let s = String(localized: "Connected", comment: "Apex pump screen connection status when the link is up")
        return (.connected, s, nil, s)
    }

    /// The delivery value as VoiceOver should speak it: the visible rate's `U/h` expanded to
    /// "units per hour", and the suspended/unknown states named. A nil rate is the uninitialized pump.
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
        case 75...: return "battery.100"
        case 50..<75: return "battery.75"
        case 25..<50: return "battery.50"
        case 10..<25: return "battery.25"
        default: return "battery.0"
        }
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

    /// Visible basal rate at the pump's 0.025 U/h step: three decimals keep every step
    /// distinguishable.
    private static func rateText(_ rate: Double) -> String {
        String(format: "%.3f", rate)
    }

    /// The delivery rate at the visible text's precision, without the trailing zeros speech
    /// would otherwise read out ("0.650" for a 0.65 rate, which the card shows as `0.650 U/h`).
    private static func spokenRate(_ rate: Double) -> String {
        var text = rateText(rate)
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
