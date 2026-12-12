import Foundation
import LoopKit

extension ApexPumpManager {
    // Pairing

    /// Pair the pump found at `address`: the link is asked for and the status read once. `done` gets nil
    /// when the pump answered, else why it did not; it is called on the main queue.
    func pair(address: String, serial: String, password: String, insulin: InsulinType?, done: @escaping (String?) -> Void) {
        settings.update { state in
            state.pumpAddress = address
            state.serialNumber = serial
            state.insulinType = insulin?.rawValue
            state.pumpRegisteredAtMs = ApexHostRows.nowMs()
        }
        settings.btPassword = password
        settings.btPasswordAlternate = ""
        driver.pumpState.serialNumber = serial
        var refused = false
        link.onPasswordRefused = { refused = true }
        link.connect("pairing")
        driver.pair { [weak self] answered in
            DispatchQueue.main.async {
                guard let self else { return }
                self.link.onPasswordRefused = nil
                if answered {
                    self.store.activatePump(serial)
                    self.settings.update { $0.onboarded = true }
                    self.startDriver()
                    done(nil)
                } else {
                    self.link.release("pairing failed")
                    done(refused ? "The pump refused the password." : "The pump did not answer. Check the serial number and keep the pump near the phone.")
                }
            }
        }
    }
}
