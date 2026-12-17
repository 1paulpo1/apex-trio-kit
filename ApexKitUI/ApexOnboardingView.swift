import ApexBluetooth
import ApexCore
import Foundation
import LoopKit
import SwiftUI

/// Onboarding a pump, in three screens: an introduction, pairing (the pump is found before the
/// password is asked, then connected), and the mandatory setup step. One `NavigationStack` over the
/// model's step, so the system back button walks the flow back and Cancel is available on every
/// step. The model owns the steps, the search and the setup write; this view only lays them out.
struct ApexOnboardingView: View {

    @ObservedObject var model: ApexOnboardingModel
    /// The coordinator's cancel action: it runs the model's rollback, which ends in the
    /// coordinator's deactivation and completion, and with it the close of the sheet.
    let cancel: () -> Void

    @State private var askCancel = false
    @State private var askSetPump = false
    @State private var pairingAlert: PairingAlert?

    /// The screens the stack pushes over the introduction, which is its root.
    private enum Screen: Hashable {
        case pairing, setup
    }

    /// A failure the pairing screen reports as an alert: a search that found nothing, or a
    /// connection that failed. The flow stays on the screen, ready to search or connect again.
    private enum PairingAlert {
        case notFound(String)
        case failed(String)

        var title: String {
            switch self {
            case .notFound:
                return String(localized: "Pump not found", comment: "Apex pairing alert title when the search found no pump")
            case .failed:
                return String(localized: "Could not connect", comment: "Apex pairing alert title when connecting to the found pump failed")
            }
        }

        var message: String {
            switch self {
            case let .notFound(message), let .failed(message):
                return message
            }
        }
    }

    private let introLines: [String] = [
        String(localized: "Turn on the pump's Bluetooth and its pairing mode.", comment: "Apex introduction guidance: turn the pump's Bluetooth and pairing mode on"),
        String(localized: "Keep the pump nearby and its screen awake.", comment: "Apex introduction guidance: keep the pump close with its screen awake"),
        String(localized: "Keep the pump's serial number and Bluetooth password at hand.", comment: "Apex introduction guidance: have the pump serial and password ready")
    ]

    /// The stack's path, derived from the model's step: it is the one state machine, so a forward
    /// transition pushes and a back pop asks the model to move one step back.
    private var path: Binding<[Screen]> {
        Binding(
            get: {
                switch model.step {
                case .intro: return []
                case .pairing: return [.pairing]
                case .setup: return [.pairing, .setup]
                }
            },
            set: { newPath in
                // Only pops arrive here; forward pushes follow the model's step.
                switch (model.step, newPath.last) {
                case (.setup, .pairing):
                    model.back()
                case (.setup, nil):
                    model.back()
                    model.back()
                case (.pairing, nil):
                    model.back()
                default:
                    break
                }
            }
        )
    }

    var body: some View {
        NavigationStack(path: path) {
            introScreen
                .navigationDestination(for: Screen.self) { screen in
                    switch screen {
                    case .pairing: pairingScreen
                    case .setup: setupScreen
                    }
                }
        }
        .alert(
            String(localized: "Cancel onboarding?", comment: "Apex onboarding alert title before cancelling onboarding"),
            isPresented: $askCancel
        ) {
            Button(String(localized: "Cancel onboarding", comment: "Apex onboarding alert button that cancels onboarding and rolls back"), role: .destructive) {
                cancel()
            }
            Button(String(localized: "Keep onboarding", comment: "Apex onboarding alert button that stays in onboarding"), role: .cancel) {}
        } message: {
            Text(String(
                localized: "Onboarding will be cancelled and all changes rolled back. A pump that was paired will be forgotten and will keep delivering its current schedule.",
                comment: "Apex onboarding alert message explaining that cancelling rolls everything back"
            ))
        }
        // A message that settles while the flow is on the pairing screen is a failure there: the
        // search found nothing, or the found pump refused the connection. Progress messages are
        // busy, and the connection's success moves the step to setup before this runs.
        .onChange(of: model.message) { _, message in
            guard model.step == .pairing, !model.busy, !message.isEmpty else { return }
            switch model.search {
            case .idle: pairingAlert = .notFound(message)
            case .found: pairingAlert = .failed(message)
            case .searching: break
            }
        }
        .onDisappear { model.stop() }
    }

    // MARK: Introduction

    private var introScreen: some View {
        Form {
            Section {
                Text(String(
                    localized: "This pairs an Apex TruCare III pump and sets it up for the app.",
                    comment: "Apex introduction summary of the onboarding flow"
                ))
            }
            Section(header: Text(String(localized: "Before you start", comment: "Apex introduction section header for the preparation guidance"))) {
                ForEach(introLines, id: \.self) { line in
                    Label(line, systemImage: "checkmark.circle")
                }
            }
            Section(footer: Text(String(
                localized: "This driver is for bench tests only. It is not tested for use on a person.",
                comment: "Apex onboarding bench-test disclaimer"
            ))) {
                Button {
                    model.continueToPairing()
                } label: {
                    Text(String(localized: "Continue", comment: "Apex introduction button that moves to the pairing step"))
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .navigationTitle(String(localized: "Apex TruCare III", comment: "Apex onboarding navigation title naming the pump"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { cancelToolbar }
    }

    // MARK: Pairing

    private var pairingScreen: some View {
        Form {
            Section(
                header: Text(String(localized: "Pump", comment: "Apex pairing section header for the pump serial")),
                footer: Text(String(
                    localized: "The serial number is printed on the pump: eight digits. The app looks for the pump that advertises it.",
                    comment: "Apex pairing guidance on the serial number"
                ))
            ) {
                TextField(
                    String(localized: "Serial number", comment: "Apex pairing serial number field label"),
                    text: $model.serial
                )
                .keyboardType(.numberPad)
                .disabled(model.busy)
                .privacySensitive()
            }
            if case .found = model.search {
                passwordSection
            } else {
                searchSection
            }
        }
        .navigationTitle(String(localized: "Pair the pump", comment: "Apex pairing screen title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { cancelToolbar }
        .alert(pairingAlert?.title ?? "", isPresented: pairingAlertPresented) {
            Button(String(localized: "OK", comment: "Apex pairing alert dismiss button"), role: .cancel) { pairingAlert = nil }
        } message: {
            Text(pairingAlert?.message ?? "")
        }
    }

    private var searchSection: some View {
        Section(footer: Text(String(
            localized: "Keep the pump near the phone and wake its screen while the app looks for it.",
            comment: "Apex pairing guidance while looking for the pump"
        ))) {
            Button(String(localized: "Search", comment: "Apex pairing button that looks for the pump")) {
                model.searchForPump()
            }
            .disabled(!model.canSearch)
            if let hint = model.findHint, !model.busy {
                hintText(hint)
            }
            if model.busy {
                progressRow
            }
        }
    }

    private var passwordSection: some View {
        Group {
            Section(
                header: Text(String(localized: "Bluetooth password", comment: "Apex pairing section header for the Bluetooth password")),
                footer: Text(String(
                    localized: "If the pump has a Bluetooth password, type it. If it has none, type 000000 and tick 'no password' below.",
                    comment: "Apex pairing guidance on the Bluetooth password"
                ))
            ) {
                SecureField(
                    String(localized: "Bluetooth password", comment: "Apex pairing Bluetooth password field label"),
                    text: $model.password
                )
                .keyboardType(.numberPad)
                .disabled(model.busy)
                .privacySensitive()
                if model.password == ApexBtPassword.none {
                    Text(String(
                        localized: "This pump will have no Bluetooth password protection. Anyone nearby who knows the serial can connect.",
                        comment: "Apex pairing warning when the pump has no Bluetooth password"
                    ))
                    Toggle(
                        String(localized: "This pump has no Bluetooth password", comment: "Apex pairing toggle confirming the pump has no Bluetooth password"),
                        isOn: $model.acknowledgeNoPassword
                    )
                }
            }
            Section {
                Button(String(localized: "Connect", comment: "Apex pairing button that connects to the found pump")) {
                    model.connect()
                }
                .disabled(!model.canConnect)
                if let hint = model.findHint, !model.busy {
                    hintText(hint)
                }
                if model.busy {
                    progressRow
                }
            }
        }
    }

    // MARK: Setup

    private var setupScreen: some View {
        Form {
            if !model.insulinTypes.isEmpty {
                Section(header: Text(String(localized: "Insulin", comment: "Apex setup section header for the insulin type"))) {
                    Picker(
                        String(localized: "Insulin type", comment: "Apex setup insulin type picker label"),
                        selection: $model.insulin
                    ) {
                        ForEach(model.insulinTypes, id: \.rawValue) { type in
                            Text(type.brandName).tag(Optional(type))
                        }
                    }
                    .disabled(model.busy)
                }
            }
            Section(
                header: Text(String(localized: "Heartbeat", comment: "Apex setup section header for the heartbeat period")),
                footer: Text(String(
                    localized: "The pump tells the driver it is there once a period. A short period keeps the app's data fresh and uses more of the pump's battery.",
                    comment: "Apex setup footer explaining the heartbeat period trade-off"
                ))
            ) {
                Picker(
                    String(localized: "Heartbeat period", comment: "Apex setup heartbeat period picker label"),
                    selection: $model.heartbeat
                ) {
                    ForEach(ApexConst.heartbeatPeriods, id: \.self) { minutes in
                        Text(String(localized: "\(minutes) min", comment: "Apex setup heartbeat period picker row, minutes"))
                            .tag(minutes)
                    }
                }
                .disabled(model.busy)
            }
            Section(footer: Text(setupWarning)) {
                Button {
                    askSetPump = true
                } label: {
                    Text(String(localized: "Set pump", comment: "Apex setup button that writes the pump's baseline and completes onboarding"))
                        .frame(maxWidth: .infinity)
                }
                .disabled(!model.canSetPump)
                .alert(
                    String(localized: "Set up the pump for the app?", comment: "Apex setup confirmation title before writing the pump's baseline"),
                    isPresented: $askSetPump
                ) {
                    Button(String(localized: "Set up", comment: "Apex setup confirmation button that writes the pump's baseline")) {
                        model.setPump()
                    }
                    Button(String(localized: "Cancel", comment: "Apex setup confirmation alert cancel button"), role: .cancel) {}
                } message: {
                    Text(setupWarning)
                }
                if model.busy {
                    progressRow
                }
            }
        }
        .navigationTitle(String(localized: "Set up the pump", comment: "Apex setup screen title"))
        .navigationBarTitleDisplayMode(.inline)
        // The recovered start has no pairing inputs to go back to: Set pump and Cancel only.
        .navigationBarBackButtonHidden(model.recovered)
        .toolbar { cancelToolbar }
        .alert(
            String(localized: "The pump was not set up", comment: "Apex setup alert title after a failed Set pump"),
            isPresented: Binding(
                get: { model.setupError != nil },
                set: { if !$0 { model.clearSetupError() } }
            )
        ) {
            Button(String(localized: "Retry", comment: "Apex setup alert button that runs Set pump again")) {
                model.retry()
            }
            Button(String(localized: "OK", comment: "Apex setup alert dismiss button"), role: .cancel) {
                model.clearSetupError()
            }
        } message: {
            Text(model.setupError ?? "")
        }
    }

    private var setupWarning: String {
        String(
            localized: "This writes extended boluses off, brightness 10%, vibration alarms, and screen off after 15 s. It can overwrite your Display and Notifications choices.",
            comment: "Apex setup warning that writing the baseline overwrites pump settings"
        )
    }

    // MARK: Shared pieces

    @ToolbarContentBuilder
    private var cancelToolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(String(localized: "Cancel", comment: "Apex onboarding toolbar cancel button")) {
                askCancel = true
            }
        }
    }

    private var progressRow: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
                .accessibilityHidden(true)
            Text(model.message)
        }
        .accessibilityElement(children: .combine)
    }

    private func hintText(_ hint: String) -> some View {
        Text(hint)
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    private var pairingAlertPresented: Binding<Bool> {
        Binding(
            get: { pairingAlert != nil },
            set: { if !$0 { pairingAlert = nil } }
        )
    }
}
