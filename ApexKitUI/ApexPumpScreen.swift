import ApexBluetooth
import ApexCore
import Foundation
import LoopKit
import SwiftUI
import UIKit

// MARK: - Root screen: status + immediate actions

struct ApexPumpScreen: View {

    @ObservedObject var model: ApexPumpScreenModel
    let done: () -> Void
    let remove: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var askRemove = false
    @State private var askSuspend = false
    @State private var askResume = false

    var body: some View {
        Form {
            Section {
                VStack(spacing: 0) {
                    pumpImage
                    statusCard
                }
            }

            if model.hasAlarm {
                Section("Active alarms") {
                    ForEach(model.activeAlarmCodes, id: \.self) { code in
                        alarmRow(code)
                    }
                }
            }
            manageSection
            Section {
                NavigationLink("Pump settings") {
                    ApexPumpSettingsView(model: model)
                }
                NavigationLink("Driver") { ApexPumpDriverView(model: model) }
            }
            dangerSection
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

    // MARK: - Status card

    @ViewBuilder
    private var statusCard: some View {
        if dynamicTypeSize >= .accessibility1 {
            VStack(spacing: 0) {
                deliveryTile
                reservoirTile
                batteryTile
                connectionTile

                if !model.settingsDisabledReasons.isEmpty {
                    Divider()
                        .padding(.horizontal, 12)
                    settingsDisabledBanner
                }
                if model.settingsBusy {
                    Divider()
                        .padding(.horizontal, 12)
                    settingsWritingIndicator
                }
            }
            .padding(.top, 8)
        } else {
            Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    deliveryTile
                    reservoirTile
                }
                GridRow {
                    batteryTile
                    connectionTile
                }

                if !model.settingsDisabledReasons.isEmpty {
                    Divider()
                        .gridCellColumns(2)
                        .padding(.horizontal, 12)
                    settingsDisabledBanner
                        .gridCellColumns(2)
                }
                if model.settingsBusy {
                    Divider()
                        .gridCellColumns(2)
                        .padding(.horizontal, 12)
                    settingsWritingIndicator
                        .gridCellColumns(2)
                }
            }
            .padding(.top, 8)
        }
    }

    @ViewBuilder
    private var pumpImage: some View {
        if let image = UIImage(named: "apex-pump", in: Bundle(for: ApexPumpManager.self), compatibleWith: nil) {
            HStack {
                Spacer()
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(height: 100)
                    .padding(.vertical, 8)
                    .accessibilityHidden(true)
                Spacer()
            }
        }
    }


    private func tileHeader(icon: String, tint: Color, title: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 18, height: 18, alignment: .center)
                .accessibilityHidden(true)
            Text(title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private var deliveryTile: some View {
        let category = model.deliveryCategory
        let tint = deliveryTint(category)
        return VStack(alignment: .leading, spacing: 6) {
            tileHeader(icon: deliveryIcon(category), tint: tint, title: "Delivery")
            Text(model.deliveryValueText)
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .privacySensitive()
            if let badge = model.deliveryBadgeText {
                Text(badge)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(tint.opacity(0.15), in: Capsule())
                    .privacySensitive()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Delivery"))
        .accessibilityValue(Text(model.deliverySpokenText))
    }

    private var reservoirTile: some View {
        let category = model.reservoirCategory
        let tint = reservoirTint(category)
        return VStack(alignment: .leading, spacing: 6) {
            tileHeader(icon: reservoirIcon(category), tint: tint, title: "Reservoir")
            Text(model.reservoirValueText)
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .privacySensitive()
            if let progress = model.reservoirProgress {
                LinearProgressView(value: progress, shape: Capsule())
                    .padding(.vertical, 2)
                    .frame(height: 16)
                    .tint(tint)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Reservoir"))
        .accessibilityValue(Text(model.reservoirSpokenText))
    }

    private var batteryTile: some View {
        let category = model.batteryCategory
        let tint = batteryTint(category)
        let icon = ApexPumpScreenModel.batteryIcon(percent: model.batteryPercent)
        return VStack(alignment: .leading, spacing: 6) {
            tileHeader(icon: icon, tint: tint, title: "Battery")
            Text(model.batteryValueText)
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .privacySensitive()
            if let detail = model.batteryDetailText {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .privacySensitive()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Battery"))
        .accessibilityValue(Text(model.batterySpokenText))
    }

    private var connectionTile: some View {
        let category = model.connectionCategory
        let tint = connectionTint(category)
        return VStack(alignment: .leading, spacing: 6) {
            tileHeader(icon: connectionIcon(category), tint: tint, title: "Connection")
            Text(model.connectionValueText)
                .font(.title2.weight(.semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            if let detail = model.connectionDetailText {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Connection"))
        .accessibilityValue(Text(
            model.connectionDetailText.map { "\(model.connectionValueText), \($0)" } ?? model.connectionValueText
        ))
    }

    private var settingsDisabledBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(model.settingsDisabledReasons, id: \.self) { reason in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "info.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(reason)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private var settingsWritingIndicator: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("Writing settings…")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    // MARK: - Icon/tint system (unified)

    private func deliveryIcon(_ category: ApexPumpScreenModel.DeliveryCategory) -> String {
        switch category {
        case .uninitialized: return "questionmark.circle"
        case .suspended:     return "pause.circle.fill"
        case .temporary:     return "clock.arrow.circlepath"
        case .active:        return "arrow.right.circle.fill"
        }
    }

    private func deliveryTint(_ category: ApexPumpScreenModel.DeliveryCategory) -> Color {
        switch category {
        case .uninitialized: return .secondary
        case .suspended:     return .orange
        case .temporary:     return .blue
        case .active:        return .green
        }
    }

    private func reservoirIcon(_ category: ApexPumpScreenModel.ReservoirCategory) -> String {
        switch category {
        case .unknown: return "questionmark.circle"
        default:       return "cylinder.fill"
        }
    }

    private func reservoirTint(_ category: ApexPumpScreenModel.ReservoirCategory) -> Color {
        switch category {
        case .unknown:          return .secondary
        case .normal:           return .blue
        case .low:              return .orange
        case .critical, .empty: return .red
        }
    }

    private func batteryTint(_ category: ApexPumpScreenModel.BatteryCategory) -> Color {
        switch category {
        case .unknown:  return .secondary
        case .normal:   return .secondary
        case .low:      return .orange
        case .critical: return .red
        }
    }

    private func connectionIcon(_ category: ApexPumpScreenModel.ConnectionCategory) -> String {
        switch category {
        case .notConnected:    return "antenna.radiowaves.left.and.right.slash"
        case .connecting:      return "ellipsis"
        case .connected, .updated: return "antenna.radiowaves.left.and.right"
        case .stale:           return "exclamationmark.triangle"
        }
    }

    private func connectionTint(_ category: ApexPumpScreenModel.ConnectionCategory) -> Color {
        switch category {
        case .notConnected, .stale: return .orange
        case .connecting:           return .secondary
        case .connected, .updated:  return .green
        }
    }

    // MARK: - Alarms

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

    // MARK: - Manage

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
                localized: "Suspending stops all insulin until you resume it. The app does not restart delivery on its own.",
                comment: "Apex pump screen footer explaining indefinite suspend"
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
                    Text(String(localized: "Resume insulin delivery?", comment: "Apex confirmation title before resuming delivery")),
                    isPresented: $askResume
                ) {
                    Button(String(localized: "Resume Delivery", comment: "Apex confirmation button that starts insulin delivery")) {
                        model.resume()
                    }
                    Button(String(localized: "Cancel", comment: "Apex confirmation alert cancel button"), role: .cancel) {}
                } message: {
                    Text(String(
                        localized: "The pump will resume the scheduled basal rate. The loop may then set a temporary basal.",
                        comment: "Apex confirmation message before resuming delivery"
                    ))
                }
            } else {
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
                    Text(String(localized: "Suspend insulin delivery?", comment: "Apex confirmation title before stopping delivery")),
                    isPresented: $askSuspend
                ) {
                    Button(String(localized: "Suspend Delivery", comment: "Apex confirmation button that stops all insulin delivery"), role: .destructive) {
                        model.suspend()
                    }
                    Button(String(localized: "Cancel", comment: "Apex confirmation alert cancel button"), role: .cancel) {}
                } message: {
                    Text(String(
                        localized: "The pump will stop all insulin delivery until you resume it. The app will not restart it on its own.",
                        comment: "Apex confirmation message before stopping delivery"
                    ))
                }
            }
        }
        .alert(
            Text(String(localized: "Delivery not changed", comment: "Apex alert title after a suspend or resume failure")),
            isPresented: Binding(
                get: { model.actionError != nil },
                set: { if !$0 { model.actionError = nil } }
            )
        ) {
            Button(String(localized: "OK", comment: "Apex delivery error alert dismiss button"), role: .cancel) {}
        } message: {
            Text(model.actionError ?? "")
        }
    }

    // MARK: - Danger zone

    private var dangerSection: some View {
        Section(
            header: Text(String(localized: "Danger zone", comment: "Apex pump screen section header for destructive pump actions"))
        ) {
            Button(role: .destructive) {
                askRemove = true
            } label: {
                Text(String(localized: "Remove pump", comment: "Button to remove Apex Pump"))
                    .frame(maxWidth: .infinity)
            }
            if model.busy { ProgressView() }
        }
    }
}

// MARK: - Details / Driver / Log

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

            Section {
                NavigationLink("Pump details") { ApexPumpDetailsView(model: model) }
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

// MARK: Helper
private struct LinearProgressView<Shape: SwiftUI.Shape>: View {
    var value: Double
    var shape: Shape

    var body: some View {
        shape.fill(.foreground.quaternary)
             .overlay(alignment: .leading) {
                 GeometryReader { proxy in
                     shape.fill(.tint)
                          .frame(width: proxy.size.width * value)
                 }
             }
             .clipShape(shape)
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
    NavigationStack {
        ApexPumpScreen(
            model: ApexPumpPreview.model(tbrActive: true, tbrRate: 0),
            done: {}, remove: {}
        )
    }
}

#Preview("Apex pump uninitialized") {
    NavigationStack {
        ApexPumpScreen(model: ApexPumpPreview.model(initialized: false), done: {}, remove: {})
    }
}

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
    NavigationStack {
        ApexPumpScreen(model: ApexPumpPreview.model(batteryVolts: nil), done: {}, remove: {})
    }
}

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

#Preview("Apex pump worst case") {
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

#Preview("Apex pump settings") {
    NavigationStack {
        ApexPumpSettingsView(model: ApexPumpPreview.model())
    }
}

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
