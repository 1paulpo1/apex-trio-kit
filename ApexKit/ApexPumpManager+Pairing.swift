import Foundation
import LoopKit

extension ApexPumpManager {

    /// What pairing puts back when the pump does not answer or the attempt is cancelled: the settings
    /// values as they were, the passwords read through their getters, and how many pump events were
    /// already waiting for a delegate.
    struct PairingSnapshot {
        var address: String
        var serial: String
        var attemptedSerial: String
        var insulinType: Int?
        var registeredAtMs: Int
        var onboarded: Bool
        var setupPending: Bool
        var btPassword: String
        var btPasswordAlternate: String
        var waitingCount: Int
    }

    // Pairing

    /// Pair the pump found at `address`, as a transaction: the values a pairing writes are kept only
    /// when the pump answers, cancelled or unanswered ones are rolled back to the snapshot.
    /// `done` gets nil when the pump answered, else why it did not; it is called on the main queue
    /// (from `cancelPairing`, on the caller's queue), exactly once. Serial, main-queue calls only.
    func pair(address: String, serial: String, password: String, insulin: InsulinType?, done: @escaping (String?) -> Void) {
        // A pairing already in progress settles first, through the cancel path: its `done` is
        // answered once and its snapshot is rolled back, so the snapshot taken below is the
        // settings as they were before that attempt, not its half-written values.
        lock.lock()
        let previousPairingActive = pairingSnapshot != nil
        lock.unlock()
        if previousPairingActive { cancelPairing() }

        lock.lock()
        let state = settings.state
        let snapshot = PairingSnapshot(
            address: state.pumpAddress,
            serial: state.serialNumber,
            attemptedSerial: serial,
            insulinType: state.insulinType,
            registeredAtMs: state.pumpRegisteredAtMs,
            onboarded: state.onboarded,
            setupPending: state.setupPending,
            btPassword: settings.btPassword,
            btPasswordAlternate: settings.btPasswordAlternate,
            waitingCount: waitingEvents.count
        )
        pairingGeneration += 1
        let generation = pairingGeneration
        pairingSnapshot = snapshot
        pairingDone = done
        lock.unlock()

        settings.update { state in
            state.pumpAddress = address
            state.serialNumber = serial
            state.insulinType = insulin?.rawValue
            state.pumpRegisteredAtMs = ApexHostRows.nowMs()
            // Cleared here so an interim save cannot carry the previous pump's pending password
            // under the attempted serial; the setters below re-establish the attempted values.
            state.btPassword = ""
            state.btPasswordAlternate = ""
        }
        settings.btPassword = password
        settings.btPasswordAlternate = ""
        driver.pumpState.serialNumber = serial
        link.connect("pairing")
        driver.pair { [weak self] answered, refused in
            DispatchQueue.main.async {
                guard let self else { return }
                self.lock.lock()
                guard self.pairingGeneration == generation, let snapshot = self.pairingSnapshot, let done = self.pairingDone else {
                    self.lock.unlock()
                    return
                }
                self.pairingSnapshot = nil
                self.pairingDone = nil
                self.lock.unlock()
                if answered {
                    self.store.activatePump(serial)
                    self.settings.update { state in
                        state.onboarded = true
                        // The mandatory setup step is next: a crash between pair and Set pump
                        // must not lose it, so the flag is persisted with the pairing.
                        state.setupPending = true
                    }
                    self.startDriver()
                    done(nil)
                } else {
                    self.rollbackPairing(snapshot)
                    self.link.release("pairing failed")
                    done(refused
                        ? String(localized: "The pump refused the password.", comment: "Apex pairing failure when the pump refuses the password")
                        : String(localized: "The pump did not answer. Check the serial number and keep the pump near the phone.", comment: "Apex pairing failure when the pump does not answer"))
                }
            }
        }
    }

    /// Cancel a pairing in progress: the snapshot is put back and `done` is answered once with the
    /// cancellation. With no pairing in progress, or after it already settled, this does nothing.
    func cancelPairing() {
        lock.lock()
        guard let snapshot = pairingSnapshot, let done = pairingDone else {
            lock.unlock()
            return
        }
        pairingGeneration += 1
        pairingSnapshot = nil
        pairingDone = nil
        lock.unlock()
        // The waiting driver turn may run for a long while yet: pairing mode goes off now, so a
        // refusal of the restored pump is not read as this cancelled pairing's.
        driver.endPairing()
        link.release("pairing cancelled")
        rollbackPairing(snapshot)
        done(String(localized: "Pairing was cancelled.", comment: "Apex pairing message when pairing is cancelled"))
    }

    /// Give the pump a new random Bluetooth password, in its turn: the driver stores both readings the
    /// pump may hold before the link the pump drops comes back, so the new password needs no showing.
    /// `completion` gets nil when the pump took the change, else why it did not.
    func changePumpPassword(completion: @escaping (String?) -> Void) {
        driver.changeBtPassword { outcome, _ in
            completion(outcome.failure)
        }
    }

    /// Put the snapshot back. The attempted pump's passwords go while its serial is still the current
    /// one, so no password for a pump that was not paired is left behind; the snapshot's are then
    /// written back through their setters, so the store follows.
    private func rollbackPairing(_ snapshot: PairingSnapshot) {
        settings.deletePasswords()
        settings.update { state in
            state.pumpAddress = snapshot.address
            state.serialNumber = snapshot.serial
            state.insulinType = snapshot.insulinType
            state.pumpRegisteredAtMs = snapshot.registeredAtMs
            state.onboarded = snapshot.onboarded
            state.setupPending = snapshot.setupPending
        }
        if settings.btPassword != snapshot.btPassword {
            settings.btPassword = snapshot.btPassword
        }
        if settings.btPasswordAlternate != snapshot.btPasswordAlternate {
            settings.btPasswordAlternate = snapshot.btPasswordAlternate
        }
        if snapshot.serial.isEmpty {
            driver.pumpState.reset()
        } else {
            driver.pumpState.serialNumber = snapshot.serial
        }
        lock.lock()
        if waitingEvents.count > snapshot.waitingCount {
            waitingEvents.removeLast(waitingEvents.count - snapshot.waitingCount)
        }
        lock.unlock()
        // Forgetting the attempted pump purges and tombstones its store bucket. When it is the
        // restored pump itself, that bucket must stay intact: the pump being put back is the
        // same pump, already paired.
        if snapshot.attemptedSerial != snapshot.serial {
            store.forgetPump(snapshot.attemptedSerial)
        }
    }
}
