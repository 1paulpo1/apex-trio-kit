import ApexBluetooth
import ApexCore
import Foundation
import LoopKit
import SwiftUI
import UIKit

/// Pairing a pump. The pump accepts anyone who names its serial, so pumps are told apart by the number
/// printed on them: the user types the serial and the password, the pump that advertises that serial is
/// looked for, and it is kept only when it answers.
final class ApexPairingModel: ObservableObject {

    @Published var serial = ""
    @Published var password = "" {
        // An acknowledgement made for the no-password reading does not carry to a later one:
        // coming back to 000000 after a real password asks for it again.
        didSet {
            if password != ApexBtPassword.none { acknowledgeNoPassword = false }
        }
    }
    @Published var acknowledgeNoPassword = false
    @Published var insulin: InsulinType?
    @Published var message = "" {
        // A new message is announced once; re-setting the same one, or clearing it, posts nothing.
        didSet {
            if message != oldValue, !message.isEmpty { announce(message) }
        }
    }
    @Published var busy = false

    /// Seam for tests: post a VoiceOver announcement when `message` changes, see `message`.
    var announce: (String) -> Void = { text in
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    let insulinTypes: [InsulinType]
    private let pumpManager: ApexPumpManager
    private let paired: () -> Void
    private let scanner = ApexScanner()
    private var search = 0

    init(_ pumpManager: ApexPumpManager, _ insulinTypes: [InsulinType], paired: @escaping () -> Void) {
        self.pumpManager = pumpManager
        self.insulinTypes = insulinTypes
        self.paired = paired
        insulin = insulinTypes.first
    }

    var serialComplete: Bool { ApexFrame.isValidSerial(serial) }
    var passwordComplete: Bool { ApexBtPassword.isValid(password) }
    var canFind: Bool { serialComplete && passwordComplete && !busy && (password != ApexBtPassword.none || acknowledgeNoPassword) }

    /// Why Find is still disabled, in the order `canFind` checks its inputs; nil when Find can run,
    /// and while busy, when the progress label speaks instead.
    var findHint: String? {
        if busy { return nil }
        if !serialComplete {
            return String(localized: "Enter the serial number.", comment: "Apex pairing hint when the serial number is missing")
        }
        if !passwordComplete {
            return String(localized: "Enter the Bluetooth password.", comment: "Apex pairing hint when the Bluetooth password is missing")
        }
        if password == ApexBtPassword.none, !acknowledgeNoPassword {
            return String(localized: "Confirm this pump has no Bluetooth password.", comment: "Apex pairing hint when the no-password acknowledgement is needed")
        }
        return nil
    }

    /// Look for the pump that advertises the serial on screen, then connect to it.
    func find() {
        guard canFind else { return }
        let wanted = serial.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = ApexFrame.identityPrefix + wanted
        busy = true
        message = String(
            localized: "Looking for \(name). Keep the pump near the phone and wake its screen.",
            comment: "Apex pairing message while looking for the pump"
        )
        search += 1
        let this = search
        scanner.start { [weak self] found in
            guard let self, busy, search == this, found.name == name else { return }
            search += 1
            scanner.stop()
            connect(found.address, wanted)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.searchSeconds) { [weak self] in
            guard let self, busy, search == this else { return }
            search += 1
            scanner.stop()
            busy = false
            message = String(localized: "\(name) was not found nearby.", comment: "Apex pairing message when the pump was not found")
        }
    }

    private func connect(_ address: String, _ serial: String) {
        message = String(localized: "Found. Connecting.", comment: "Apex pairing message when the pump is found and connecting")
        pumpManager.pair(address: address, serial: serial, password: password, insulin: insulin) { [weak self] failure in
            guard let self else { return }
            busy = false
            if let failure {
                message = failure
            } else {
                message = String(localized: "Connected.", comment: "Apex pairing message when the pump is connected")
                paired()
            }
        }
    }

    func stop() {
        search += 1
        scanner.stop()
        pumpManager.cancelPairing()
    }

    /// How long the pump is looked for: time enough to bring it close and wake its screen.
    private static let searchSeconds = 30.0
}

struct ApexPairingView: View {

    @ObservedObject var model: ApexPairingModel
    let cancel: () -> Void

    private var busyLabel: String {
        String(localized: "Looking for the pump", comment: "Apex pairing progress label while looking for the pump")
    }

    var body: some View {
        Form {
            Section(
                header: Text(String(localized: "Pump", comment: "Apex pairing section header for the pump serial and password")),
                footer: Text(String(
                    localized: "The serial number is printed on the pump: eight digits. If the pump has a Bluetooth password, type it. If it has none, type 000000 and tick 'no password' below.",
                    comment: "Apex pairing guidance on the serial number and Bluetooth password"
                ))
            ) {
                TextField("Serial number", text: $model.serial)
                    .accessibilityLabel(String(localized: "Serial number", comment: "Apex pairing serial number field label"))
                    .keyboardType(.numberPad)
                    .disabled(model.busy)
                    .privacySensitive()
                SecureField("Bluetooth password", text: $model.password)
                    .accessibilityLabel(String(localized: "Bluetooth password", comment: "Apex pairing Bluetooth password field label"))
                    .keyboardType(.numberPad)
                    .disabled(model.busy)
                    .privacySensitive()
                if model.password == ApexBtPassword.none {
                    Text(String(localized: "This pump will have no Bluetooth password protection. Anyone nearby who knows the serial can connect.", comment: "Apex pairing warning when the pump has no Bluetooth password"))
                    Toggle(String(localized: "This pump has no Bluetooth password", comment: "Apex pairing toggle confirming the pump has no Bluetooth password"), isOn: $model.acknowledgeNoPassword)
                }
            }
            if !model.insulinTypes.isEmpty {
                Section(header: Text(String(localized: "Insulin", comment: "Apex pairing section header for the insulin type"))) {
                    Picker(String(localized: "Insulin type", comment: "Apex pairing insulin type picker label"), selection: $model.insulin) {
                        ForEach(model.insulinTypes, id: \.rawValue) { type in
                            Text(type.brandName).tag(Optional(type))
                        }
                    }
                }
            }
            Section(footer: Text(model.message)) {
                Button(String(localized: "Find and connect", comment: "Apex pairing button that finds and connects to the pump")) { model.find() }
                    .disabled(!model.canFind)
                if let hint = model.findHint, !model.busy {
                    Text(hint)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if model.busy { ProgressView().accessibilityLabel(busyLabel) }
            }
            Section(
                footer: Text(String(localized: "This driver is for bench tests only. It is not tested for use on a person.", comment: "Apex pairing bench-test disclaimer"))
            ) {
                Button(String(localized: "Cancel", comment: "Apex pairing cancel button"), role: .cancel) {
                    model.stop()
                    cancel()
                }
            }
        }
        .onDisappear { model.stop() }
    }
}
