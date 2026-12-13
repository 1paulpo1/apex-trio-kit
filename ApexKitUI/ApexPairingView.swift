import ApexBluetooth
import ApexCore
import LoopKit
import SwiftUI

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
    @Published var message = ""
    @Published var busy = false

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

    /// Look for the pump that advertises the serial on screen, then connect to it.
    func find() {
        guard canFind else { return }
        let wanted = serial.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = ApexFrame.identityPrefix + wanted
        busy = true
        message = "Looking for \(name). Keep the pump near the phone and wake its screen."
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
            message = "\(name) was not found nearby."
        }
    }

    private func connect(_ address: String, _ serial: String) {
        message = "Found. Connecting."
        pumpManager.pair(address: address, serial: serial, password: password, insulin: insulin) { [weak self] failure in
            guard let self else { return }
            busy = false
            if let failure {
                message = failure
            } else {
                message = "Connected."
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

    var body: some View {
        Form {
            Section(
                header: Text("Pump"),
                footer: Text("The serial number is printed on the pump: eight digits. If the pump has a Bluetooth password, type it. If it has none, type 000000 and tick 'no password' below.")
            ) {
                TextField("Serial number", text: $model.serial)
                    .keyboardType(.numberPad)
                    .disabled(model.busy)
                    .privacySensitive()
                SecureField("Bluetooth password", text: $model.password)
                    .keyboardType(.numberPad)
                    .disabled(model.busy)
                    .privacySensitive()
                if model.password == ApexBtPassword.none {
                    Text("This pump will have no Bluetooth password protection. Anyone nearby who knows the serial can connect.")
                    Toggle("This pump has no Bluetooth password", isOn: $model.acknowledgeNoPassword)
                }
            }
            if !model.insulinTypes.isEmpty {
                Section(header: Text("Insulin")) {
                    Picker("Insulin type", selection: $model.insulin) {
                        ForEach(model.insulinTypes, id: \.rawValue) { type in
                            Text(type.brandName).tag(Optional(type))
                        }
                    }
                }
            }
            Section(footer: Text(model.message)) {
                Button("Find and connect") { model.find() }
                    .disabled(!model.canFind)
                if model.busy { ProgressView() }
            }
            Section(
                footer: Text("This driver is for bench tests only. It is not tested for use on a person.")
            ) {
                Button("Cancel", role: .cancel) {
                    model.stop()
                    cancel()
                }
            }
        }
        .onDisappear { model.stop() }
    }
}
