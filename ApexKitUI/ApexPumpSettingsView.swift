import ApexCore
import Foundation
import SwiftUI

/// The pump's auto power off choice: off, or a number of hours.
private enum AutoPowerOffChoice: Hashable {
    case off
    case hours(Int)
}

// MARK: - Settings screen (pushed)

struct ApexPumpSettingsView: View {

    @ObservedObject var model: ApexPumpScreenModel

    @State private var askChangePassword = false
    @State private var isLowReservoirPickerExpanded = false

    var body: some View {
        Form {
            deliverySection
            notificationsSection
            displaySection
            languageSection
            securitySection
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .alert(
            Text(String(localized: "Change the pump password?", comment: "Apex confirmation title before changing the pump password")),
            isPresented: $askChangePassword
        ) {
            Button(String(localized: "Change password", comment: "Apex confirmation button that changes the pump password")) {
                model.changePassword()
            }
            Button(String(localized: "Cancel", comment: "Apex confirmation alert cancel button"), role: .cancel) {}
        } message: {
            Text(String(
                localized: "The pump will get a new random Bluetooth password and the old one will stop working. The app stores the new password.",
                comment: "Apex confirmation message before changing the pump password"
            ))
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
        .onAppear { model.open() }
        .onDisappear { model.close() }
    }

    private var waitingText: some View {
        Text(String(
            localized: "Waiting for the pump's settings.",
            comment: "Apex settings note while the pump's settings have not been read"
        ))
        .foregroundColor(.secondary)
    }

    // MARK: Delivery

    private var deliverySection: some View {
        Section("Delivery") {
            if model.settings == nil {
                waitingText
            } else {
                Picker(String(
                    localized: "Bolus speed",
                    comment: "Apex manage section picker label for the pump's bolus delivery speed"
                ), selection: bolusSpeedBinding) {
                    Text(String(localized: "Normal", comment: "Apex bolus speed picker choice for the normal delivery speed")).tag(false)
                    Text(String(localized: "Slow", comment: "Apex bolus speed picker choice for the slow delivery speed")).tag(true)
                }
                .disabled(!model.canChangeSettings)
            }
        }
    }

    // MARK: Notifications

    private var notificationsSection: some View {
        Section(
            header: Text("Notifications"),
            footer: Text("The pump warns on its own when the reservoir falls below this level. Trio only writes the setting and does not create an app alert for it.")
        ) {
            if model.settings == nil {
                waitingText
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
                            withAnimation { isLowReservoirPickerExpanded.toggle() }
                        } label: {
                            HStack {
                                Text("\(lowReservoirUnits) U").privacySensitive()
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.footnote)
                                    .fontWeight(.medium)
                            }
                        }
                    }
                    if isLowReservoirPickerExpanded {
                        Picker("Low reservoir", selection: lowReservoirUnitsBinding) {
                            ForEach(ApexSettings.lowInsulinUnitsRange, id: \.self) { units in
                                Text("\(units) U").privacySensitive().tag(units)
                            }
                        }
                        .pickerStyle(.wheel)
                        .labelsHidden()
                    }
                }
                .disabled(!model.canChangeSettings)
            }
        }
    }

    // MARK: Display

    private var displaySection: some View {
        Section(
            header: Text("Display"),
            footer: Text("Screen off turns off the display. Auto power off pushes the pump into deep sleep after inactivity.")
        ) {
            if model.settings == nil {
                waitingText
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

    // MARK: Language

    private var languageSection: some View {
        Section(
            header: Text("Language"),
            footer: Text("Full pump lock is not provided here for safety reasons.")
        ) {
            if model.settings == nil {
                waitingText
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

    // MARK: Security

    private var securitySection: some View {
        Section(
            header: Text(String(localized: "Security", comment: "Apex pump screen section header for pump security settings"))
        ) {
            Button(role: .destructive) {
                askChangePassword = true
            } label: {
                Text(String(localized: "Change pump password", comment: "Apex button that starts changing the pump Bluetooth password"))
                    .frame(maxWidth: .infinity)
            }
            .disabled(model.busy || model.actionBusy || model.settingsBusy)
            if let notice = model.passwordNotice {
                Text(notice)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Bindings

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
