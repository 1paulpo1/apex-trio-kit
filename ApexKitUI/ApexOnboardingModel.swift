import ApexBluetooth
import ApexCore
import Foundation
import LoopKit
import UIKit

/// The three steps of onboarding a pump: an introduction, pairing (find the pump before asking for
/// the password, then connect), and the mandatory setup step. The pump is paired and flagged
/// pending setup in the same transaction; Set pump is what completes onboarding, and cancel on the
/// setup step forgets the pump again. One step machine, so the transitions are unit-testable.
final class ApexOnboardingModel: ObservableObject {

    enum Step: Equatable {
        case intro, pairing, setup
    }

    /// Where the search for the pump is: nothing yet, scanning, or the pump found, carrying the
    /// address to connect to and the advertisement's signal, dBm, when the phone reported one.
    enum Search: Equatable {
        case idle, searching, found(address: String, signal: Int?)
    }

    /// What the coordinator does as the flow reaches its ends. `didCreate` fires when the pump is
    /// paired (the manager exists and Trio's UI may need it while the onboarding sheet is open);
    /// `didFinish` when Set pump completes; `didCancel` on every cancel path, so the coordinator
    /// can roll back and close.
    struct Events {
        var didCreate: (ApexPumpManager) -> Void
        var didFinish: (ApexPumpManager) -> Void
        var didCancel: (ApexPumpManager) -> Void
    }

    @Published private(set) var step: Step
    @Published var serial = "" {
        // A serial number is eight digits: anything else typed or pasted is dropped and the rest
        // kept up to eight, so the field cannot hold a value Search would refuse. The sanitized
        // assignment re-enters this observer and does the invalidation below.
        didSet {
            let digits = String(serial.filter { $0 >= "0" && $0 <= "9" }.prefix(ApexFrame.serialLength))
            if serial != digits {
                serial = digits
                return
            }
            // The found address, and the scan looking for the serial that was searched for,
            // belong to that serial: editing it makes both stale, so the flow returns to idle
            // instead of connecting to, or settling on, the pump the old serial named. A
            // same-value commit is not an edit.
            guard serial != oldValue else { return }
            switch search {
            case .found:
                search = .idle
            case .searching:
                searchAttempt += 1
                scanner.stop()
                search = .idle
                busy = false
            case .idle:
                break
            }
        }
    }
    @Published var password = "" {
        // A manual edit means the pump does have a password: any no-password acknowledgement
        // is dropped, so the toggle (which owns the 000000 sentinel) must be switched on again.
        didSet {
            if password != ApexBtPassword.none { acknowledgeNoPassword = false }
        }
    }
    @Published private(set) var acknowledgeNoPassword = false
    @Published var insulin: InsulinType?
    @Published var heartbeat: Int
    @Published private(set) var search: Search
    @Published private(set) var busy = false
    @Published var message = "" {
        // A new message is announced once; re-setting the same one, or clearing it, posts nothing.
        didSet {
            if message != oldValue, !message.isEmpty { announce(message) }
        }
    }
    @Published private(set) var setupError: String?
    @Published private(set) var pairingError: String?

    let insulinTypes: [InsulinType]
    /// Started at the setup step (the pump was paired and the mandatory setup is still pending):
    /// the flow offers no Back, because there are no pairing inputs to go back to.
    let recovered: Bool

    /// Seam for tests: post a VoiceOver announcement when `message` changes, see `message`.
    var announce: (String) -> Void = { text in
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    /// Seam for tests: `setupForApp` without Bluetooth. Nil runs the driver's.
    var setupForApp: ((@escaping (ApexPumpSetup.Outcome) -> Void) -> Void)?

    /// Seam for tests: schedule the search timeout, so no test waits the 30 s scan.
    var scheduleSearchTimeout: (TimeInterval, @escaping () -> Void) -> Void = { seconds, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private let pumpManager: ApexPumpManager
    private let events: Events
    private let scanner = ApexScanner()
    /// Generation of the search attempt: a found or timed-out search, or a stop, invalidates the
    /// attempt still waiting, like the pairing generation.
    private var searchAttempt = 0
    /// Generation of the Connect attempt: cancel, Back or stop increments it, so the cancellation
    /// `cancelPairing()` publishes synchronously can still be announced but never sets
    /// `pairingError`.
    private var pairAttempt = 0
    /// Generation of the Set pump write: cancel increments it, and a stale outcome is ignored, so
    /// a late success can neither clear `setupPending` nor call the delegates after cancel.
    private var setupWrite = 0
    /// The `APEX<serial>` name of the pump being searched for, for the timeout message.
    private var searchedName = ""

    init(pumpManager: ApexPumpManager, insulinTypes: [InsulinType], startAtSetup: Bool, events: Events) {
        self.pumpManager = pumpManager
        self.insulinTypes = insulinTypes
        self.events = events
        // No insulin preselect: the setup step requires an explicit choice when LoopKit offers
        // types, and a preselected default would make that gate unreachable.
        self.insulin = nil
        self.heartbeat = ApexConst.heartbeatPeriodDefault
        self.recovered = startAtSetup
        self.step = startAtSetup ? .setup : .intro
        self.search = .idle
    }

    var serialComplete: Bool { ApexFrame.isValidSerial(serial) }
    var passwordComplete: Bool { ApexBtPassword.isValid(password) }

    /// The address of the found pump, nil until the search finds it and again after `searchAgain`.
    var foundAddress: String? {
        if case let .found(address, _) = search { return address }
        return nil
    }

    /// The signal of the found pump's advertisement, dBm; nil until found, after `searchAgain`, or
    /// when the phone reported no signal.
    var foundSignal: Int? {
        if case let .found(_, signal) = search { return signal }
        return nil
    }

    /// The pump the search found, as it advertises itself: the serial behind the `APEX` prefix.
    var foundPumpName: String? {
        foundAddress == nil ? nil : ApexFrame.identityPrefix + serial
    }

    var canSearch: Bool {
        search == .idle && serialComplete && !busy
    }

    var canConnect: Bool {
        if case .found = search {} else { return false }
        return passwordComplete && (password != ApexBtPassword.none || acknowledgeNoPassword) && !busy
    }

    var canSetPump: Bool {
        (insulinTypes.isEmpty || insulin != nil) && heartbeat > 0 && !busy
    }

    /// Whether Cancel may run now. A Set pump write owns the pump while it runs: cancelling then
    /// would forget a pump still being reconfigured, so Cancel waits for the write to settle. A
    /// search or a pair in flight is safe to cancel — their generations roll the attempt back —
    /// and a 30 s scan must never trap the user.
    var canCancel: Bool {
        !(step == .setup && busy)
    }

    /// Why Search is still disabled while the serial is incomplete; the pairing screen shows it
    /// in its status section.
    var serialHint: String? {
        if serialComplete { return nil }
        return String(localized: "Enter the 8-digit serial number.", comment: "Apex pairing hint when the serial number is incomplete")
    }

    /// Why Search or Connect is still disabled: the serial first, then, once the pump was found,
    /// the password and its no-password acknowledgement; nil when the next action can run, and
    /// while busy, when the progress label speaks instead.
    var findHint: String? {
        if busy { return nil }
        if let serialHint { return serialHint }
        if case .found = search {
            if !passwordComplete {
                return String(localized: "Enter the Bluetooth password.", comment: "Apex pairing hint when the Bluetooth password is missing")
            }
            if password == ApexBtPassword.none, !acknowledgeNoPassword {
                return String(localized: "Confirm this pump has no Bluetooth password.", comment: "Apex pairing hint when the no-password acknowledgement is needed")
            }
        }
        return nil
    }

    func continueToPairing() {
        guard step == .intro else { return }
        step = .pairing
    }

    /// The no-password toggle: turning it on sets the sentinel a pump without a password expects
    /// and marks it acknowledged, while the view disables the field so the sentinel stays what it
    /// is; turning it off clears the password so a real one can be typed. Editing the password by
    /// hand turns the toggle off, see `password`'s observer.
    func setNoPassword(_ noPassword: Bool) {
        if noPassword {
            acknowledgeNoPassword = true
            password = ApexBtPassword.none
        } else {
            acknowledgeNoPassword = false
            password = ""
        }
    }

    /// Clear a found pump so another serial can be tried: the found address and the password
    /// typed for it go, and the serial field becomes editable again. Refused while a search or a
    /// pair is in flight, which owns the screen.
    func searchAgain() {
        guard step == .pairing, !busy else { return }
        searchAttempt += 1
        scanner.stop()
        search = .idle
        password = ""
        acknowledgeNoPassword = false
        pairingError = nil
        message = ""
    }

    /// Go back one step: pairing returns to the introduction and abandons the attempt in flight;
    /// setup returns to the pairing screen with its inputs kept. The recovered start has no pairing
    /// inputs to return to, so there Back is refused, as it is while Set pump is in flight. Going
    /// back never rolls the pump back: Cancel is what forgets it.
    func back() {
        switch step {
        case .intro:
            break
        case .pairing:
            searchAttempt += 1
            pairAttempt += 1
            scanner.stop()
            pumpManager.cancelPairing()
            search = .idle
            busy = false
            step = .intro
        case .setup:
            guard !recovered, !busy else { return }
            setupError = nil
            step = .pairing
        }
    }

    /// Look for the pump that advertises the serial on screen, for `searchSeconds`: on found, the
    /// scanner stops and the flow moves to the password step, keeping the found address; on
    /// timeout, a not-found message is published and the flow stays at pairing.
    func searchForPump() {
        guard step == .pairing, canSearch else { return }
        let wanted = serial.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = ApexFrame.identityPrefix + wanted
        searchedName = name
        busy = true
        search = .searching
        message = String(
            localized: "Looking for \(name)...",
            comment: "Apex pairing message while looking for the pump"
        )
        searchAttempt += 1
        let this = searchAttempt
        scanner.start { [weak self] found in
            guard let self, busy, searchAttempt == this, found.name == name else { return }
            self.searchFound(address: found.address, signal: found.signal)
        }
        scheduleSearchTimeout(Self.searchSeconds) { [weak self] in
            guard let self, busy, searchAttempt == this else { return }
            self.searchTimedOut()
        }
    }

    /// The search found the pump: the scanner stops, the announcement tells the user to enter the
    /// password, and the flow moves to the password step.
    private func searchFound(address: String, signal: Int?) {
        guard busy, search == .searching else { return }
        searchAttempt += 1          // the pending timeout stops mattering
        scanner.stop()
        search = .found(address: address, signal: signal)
        busy = false
        message = String(
            localized: "Found. Enter the Bluetooth password.",
            comment: "Apex pairing announcement when the pump is found"
        )
    }

    /// The search ran out of time: the not-found alert is published and the flow stays at pairing,
    /// ready to search again.
    private func searchTimedOut() {
        guard busy, search == .searching else { return }
        searchAttempt += 1
        scanner.stop()
        search = .idle
        busy = false
        let notFound = String(
            localized: "\(searchedName) was not found nearby.",
            comment: "Apex pairing message when the pump was not found"
        )
        message = notFound
        pairingError = notFound
    }

    #if DEBUG
    /// Test entry points for the search's found and timeout transitions: the scanner is not
    /// injectable, so the state machine is driven through these, which land on the same paths
    /// the scanner callback and the scheduled timeout take.
    func foundForTesting(address: String, signal: Int? = nil) { searchFound(address: address, signal: signal) }
    func searchTimedOutForTesting() { searchTimedOut() }

    /// Preview entry point: show the found state with no search behind it, so the previews can
    /// show the password screen. Previews have no scanner and must not wait out a search.
    func foundForPreview(address: String, signal: Int? = -63) {
        search = .found(address: address, signal: signal)
        busy = false
    }
    #endif

    /// Connect to the found pump, which accepts anyone who names its serial: the password is what
    /// proves the pump is the one the user means. A successful pair is a transaction that already
    /// set `setupPending` (Task 1); the flow moves to the setup step. A failure keeps the flow at
    /// the password step with the pairing message: a pump that vanished after the find is never
    /// silently proceeded past.
    func connect() {
        guard step == .pairing, canConnect, case let .found(address, _) = search else { return }
        let wanted = serial.trimmingCharacters(in: .whitespacesAndNewlines)
        busy = true
        message = String(localized: "Found. Connecting.", comment: "Apex pairing message when the pump is found and connecting")
        pairAttempt += 1
        let this = pairAttempt
        pumpManager.pair(address: address, serial: wanted, password: password, insulin: insulin) { [weak self] failure in
            guard let self else { return }
            guard pairAttempt == this else {
                // Cancelled by cancel, Back or stop: the cancellation may be announced, but it is
                // not an alert for the pairing screen.
                if let failure { message = failure }
                return
            }
            busy = false
            if let failure {
                message = failure
                pairingError = failure
            } else {
                message = String(localized: "Connected.", comment: "Apex pairing message when the pump is connected")
                events.didCreate(pumpManager)
                step = .setup
            }
        }
    }

    /// Write the pump's baseline for the app, and with it complete onboarding: `setupForApp` in its
    /// turn, then, on success, one settings write of the insulin type, the heartbeat period, and
    /// clearing `setupPending`; on failure, the alert text with nothing persisted. All on the main
    /// queue, and outcomes are ignored once the write generation moved on (a cancel, a retry).
    func setPump() {
        guard step == .setup, canSetPump else { return }
        busy = true
        message = String(
            localized: "Setting the pump up for the app.",
            comment: "Apex setup progress message while setting the pump up for the app"
        )
        setupWrite += 1
        let this = setupWrite
        let manager = pumpManager
        let write: (@escaping (ApexPumpSetup.Outcome) -> Void) -> Void =
            // The flow shows its own completion message: the driver's "already set up" notice
            // would contradict it on a pump configured before.
            setupForApp ?? { completion in manager.driver.setupForApp(notify: false, completion: completion) }
        DispatchQueue.main.async { [weak self] in
            guard let self, setupWrite == this else { return }
            write { [weak self] outcome in
                DispatchQueue.main.async { [weak self] in
                    guard let self, setupWrite == this else { return }
                    busy = false
                    if let failure = outcome.failure {
                        setupError = failure
                        message = failure
                    } else {
                        pumpManager.settings.update { state in
                            state.insulinType = self.insulin?.rawValue
                            state.heartbeatPeriod = self.heartbeat
                            state.setupPending = false
                        }
                        message = String(
                            localized: "The pump is set up for the app.",
                            comment: "Apex setup message when the pump is set up for the app"
                        )
                        events.didFinish(pumpManager)
                    }
                }
            }
        }
    }

    /// Try Set pump again after a failure: the alert goes and the write runs anew.
    func retry() {
        setupError = nil
        setPump()
    }

    /// Dismiss the failed-Set alert without running the write again, so the view can close it
    /// without a second attempt behind the user's back.
    func clearSetupError() {
        setupError = nil
    }

    /// Dismiss the pairing alert, clearing the failure it reports.
    func clearPairingError() {
        pairingError = nil
    }

    /// Cancel onboarding, rolling back everything the flow did. Before a pair there is nothing to
    /// forget; once a pair succeeded the pump is forgotten even if Back brought the flow back to
    /// pairing or the introduction, so a cancel never leaves a half-set-up pump behind. The search
    /// and any pair in flight are invalidated here, not left to the view's teardown; from setup the
    /// write generation also moves on, so a late Set pump outcome can neither clear the flag nor
    /// call the delegates.
    func cancel() {
        switch step {
        case .intro, .pairing:
            searchAttempt += 1
            pairAttempt += 1
            scanner.stop()
            search = .idle
            busy = false
            pumpManager.cancelPairing()
            if pumpManager.isOnboarded { pumpManager.forgetPump() }
            events.didCancel(pumpManager)
        case .setup:
            setupWrite += 1
            pumpManager.forgetPump()
            events.didCancel(pumpManager)
        }
    }

    /// View teardown: the search stops and any pairing in flight is cancelled. A Set pump write in
    /// flight is invalidated too, so its late outcome can neither persist nor call the delegates;
    /// unlike cancel, the pump is not forgotten.
    func stop() {
        searchAttempt += 1
        pairAttempt += 1
        setupWrite += 1
        scanner.stop()
        pumpManager.cancelPairing()
    }

    /// How long the pump is looked for: time enough to bring it close and wake its screen.
    private static let searchSeconds = 30.0
}
