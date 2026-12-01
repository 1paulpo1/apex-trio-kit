import ApexBluetooth
import ApexCore
import LoopKit
import SwiftUI

/// What the pump screen shows: read from the driver every two seconds while the screen is open.
final class ApexPumpScreenModel: ObservableObject {

    struct Line: Identifiable {
        let name: String
        let value: String
        var id: String { name }
    }

    @Published var lines: [Line] = []
    @Published var heartbeatPeriod: Int
    @Published var message = ""
    @Published var busy = false

    private let pumpManager: ApexPumpManager
    private var timer: Timer?

    init(_ pumpManager: ApexPumpManager) {
        self.pumpManager = pumpManager
        heartbeatPeriod = ApexConst.heartbeatPeriod(pumpManager.settings.state.heartbeatPeriod)
        read()
    }

    func open() {
        read()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in self?.read() }
    }

    func close() {
        timer?.invalidate()
        timer = nil
    }

    var logText: String { pumpManager.log.lines.joined(separator: "\n") }

    private func read() {
        let pump = pumpManager.driver.pumpState
        let state = pumpManager.settings.state
        var now: [Line] = []
        now.append(Line(name: "Serial number", value: state.serialNumber))
        now.append(Line(name: "Link", value: "\(pumpManager.link.state)"))
        now.append(Line(name: "Last answer", value: Self.time(pump.lastConnection)))
        now.append(Line(name: "Last heartbeat", value: Self.time(pump.lastHeartbeatAtMs)))
        if pump.isInitialized {
            now.append(Line(name: "Reservoir", value: String(format: "%.1f U", pump.reservoirUnits)))
            now.append(Line(name: "Basal rate", value: String(format: "%.3f U/h", pump.scheduledBasalRate)))
            if pump.tbrActive { now.append(Line(name: "Temporary basal", value: String(format: "%.3f U/h", pump.tbrRate))) }
            if pump.suspended { now.append(Line(name: "Delivery", value: "stopped")) }
            if pump.locked { now.append(Line(name: "Keypad", value: "locked")) }
            if !pump.activeAlarmCodes.isEmpty {
                now.append(Line(name: "Alarms", value: pump.activeAlarmCodes.map { String($0) }.joined(separator: ", ")))
            }
        }
        if let battery = pump.batteryPercent { now.append(Line(name: "Battery", value: "\(battery) %")) }
        if let version = pump.version {
            now.append(Line(name: "Firmware", value: version.firmwareText))
            now.append(Line(name: "Protocol", value: version.protocolText + (version.supported ? "" : ", not supported")))
        }
        if let point = pump.reconcilePoint {
            now.append(Line(name: "Reconciled at", value: Self.time(point.atMs)))
            if let bolus = point.dayBolusUnits { now.append(Line(name: "Boluses today, pump", value: String(format: "%.3f U", bolus))) }
            if let basal = point.dayBasalUnits { now.append(Line(name: "Basal today, pump", value: String(format: "%.3f U", basal))) }
        }
        if state.accountOpen { now.append(Line(name: "Bolus account", value: "not settled")) }
        lines = now
    }

    func setHeartbeatPeriod(_ minutes: Int) {
        heartbeatPeriod = minutes
        pumpManager.settings.update { $0.heartbeatPeriod = minutes }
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
            }
        }
    }

    private static func time(_ ms: Int) -> String {
        if ms <= 0 { return "never" }
        return DateFormatter.localizedString(from: ApexHostRows.date(ms), dateStyle: .none, timeStyle: .medium)
    }
}

struct ApexPumpScreen: View {

    @ObservedObject var model: ApexPumpScreenModel
    let done: () -> Void
    let remove: () -> Void

    @State private var askRemove = false

    var body: some View {
        Form {
            Section(header: Text("Pump")) {
                ForEach(model.lines) { line in
                    HStack {
                        Text(line.name)
                        Spacer()
                        Text(line.value).foregroundColor(.secondary)
                    }
                }
            }
            Section(
                header: Text("Driver"),
                footer: Text("The pump tells the driver it is there once a period. A short period keeps the app's data fresh and uses more of the pump's battery.")
            ) {
                Picker("Heartbeat period", selection: Binding(get: { model.heartbeatPeriod }, set: { model.setHeartbeatPeriod($0) })) {
                    ForEach(ApexConst.heartbeatPeriods, id: \.self) { minutes in
                        Text("\(minutes) min").tag(minutes)
                    }
                }
                NavigationLink("Driver log") { ApexLogView(model: model) }
            }
            Section(footer: Text(model.message)) {
                Button("Set the pump up for the app") { model.setupForApp() }
                    .disabled(model.busy)
            }
            Section(footer: Text("This driver is for bench tests only. It is not tested for use on a person.")) {
                Button("Remove pump", role: .destructive) { askRemove = true }
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("Done") { done() }
            }
        }
        .alert("Remove the pump from the app?", isPresented: $askRemove) {
            Button("Remove", role: .destructive) { remove() }
            Button("Cancel", role: .cancel) {}
        }
        .onAppear { model.open() }
        .onDisappear { model.close() }
    }
}

/// The last lines of the driver's log, to read and to send.
struct ApexLogView: View {

    let model: ApexPumpScreenModel
    @State private var text = ""

    var body: some View {
        ScrollView {
            Text(text)
                .font(.system(size: 10, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .textSelection(.enabled)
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
