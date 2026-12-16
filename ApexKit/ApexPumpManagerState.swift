import ApexCore
import Foundation
import os

private let apexStateLogger = os.Logger(subsystem: "apex.kit", category: "state")

/// What the Apex pump manager keeps of itself in the app: the pump paired, what the user chose, and a
/// short ledger of the rows it handed to the app. It is saved by the app as the manager's raw state.
struct ApexManagerState: Codable, Equatable {

    /// One bolus row handed to the app: its sync identifier, its moment, its amount, the key of the
    /// pump's record when it has one, and whether the row still waits for its record.
    struct Row: Codable, Equatable {
        var syncId: String
        var atMs: Int
        var units: Double
        var key: Int?
        var waits: Bool

        init(syncId: String, atMs: Int, units: Double, key: Int?, waits: Bool) {
            self.syncId = syncId
            self.atMs = atMs
            self.units = units
            self.key = key
            self.waits = waits
        }

        private enum CodingKeys: String, CodingKey {
            case syncId, atMs, units, key, waits
        }

        /// A row saved before `key` and `waits` existed reads as keyless and settled.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            syncId = try c.decodeIfPresent(String.self, forKey: .syncId) ?? ""
            atMs = try c.decodeIfPresent(Int.self, forKey: .atMs) ?? 0
            units = try c.decodeIfPresent(Double.self, forKey: .units) ?? 0
            key = try c.decodeIfPresent(Int.self, forKey: .key)
            waits = try c.decodeIfPresent(Bool.self, forKey: .waits) ?? false
        }
    }

    /// The temporary basal row that runs in the app, as the manager last told it.
    struct RunningTbr: Codable, Equatable {
        var syncId: String
        var startMs: Int
        var rate: Double
        var endMs: Int

        init(syncId: String, startMs: Int, rate: Double, endMs: Int) {
            self.syncId = syncId
            self.startMs = startMs
            self.rate = rate
            self.endMs = endMs
        }

        private enum CodingKeys: String, CodingKey {
            case syncId, startMs, rate, endMs
        }

        /// A basal saved with a field missing reads it as nothing rather than failing the state.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            syncId = try c.decodeIfPresent(String.self, forKey: .syncId) ?? ""
            startMs = try c.decodeIfPresent(Int.self, forKey: .startMs) ?? 0
            rate = try c.decodeIfPresent(Double.self, forKey: .rate) ?? 0
            endMs = try c.decodeIfPresent(Int.self, forKey: .endMs) ?? 0
        }
    }

    /// The schema this state was written with; a build reads only what it knows.
    static let currentSchemaVersion = 1
    var schemaVersion = currentSchemaVersion

    var serialNumber = ""
    var pumpAddress = ""
    var btPassword = ""
    var btPasswordAlternate = ""
    var heartbeatPeriod = ApexConst.heartbeatPeriodDefault
    var alarmDuration = ApexSettings.alarmDurationNormal
    var traceEnabled = true
    var tracePublicInLog = false
    var deepLogging = false
    var pumpRegisteredAtMs = 0
    var maxBolusUnits = 0.0
    var maxBasalRate = 0.0
    var limitsKnown = false
    var insulinType: Int?
    var onboarded = false

    /// Paired but the mandatory setup step not done yet: the app shows the setup step and a
    /// "Pump setup incomplete" highlight until Set pump clears it.
    var setupPending = false
    var rows: [Row] = []
    var runningTbr: RunningTbr?

    /// The bolus account could not be settled: no insulin command goes until the user has read the alert.
    var accountOpen = false

    /// Active pump alarm codes already issued as app alerts, so a relaunch can retract them.
    var activePumpAlarmCodes: [Int]?

    /// How many rows the ledger keeps: more than the pump's journal holds.
    static let rowsKept = 300

    init() {}

    init?(rawState: [String: Any]) {
        guard let text = rawState["state"] as? String, let data = text.data(using: .utf8),
              let state = try? JSONDecoder().decode(ApexManagerState.self, from: data) else { return nil }
        self = state
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, serialNumber, pumpAddress, btPassword, btPasswordAlternate
        case heartbeatPeriod, alarmDuration, traceEnabled, tracePublicInLog, deepLogging, pumpRegisteredAtMs
        case maxBolusUnits, maxBasalRate, limitsKnown, insulinType, onboarded, setupPending
        case rows, runningTbr, accountOpen, activePumpAlarmCodes
    }

    /// A state saved before a field existed reads it with the default a fresh state has. A state
    /// written by a newer build is refused: this build cannot know what it would lose.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let version = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        guard version <= Self.currentSchemaVersion else {
            throw DecodingError.dataCorruptedError(
                forKey: .schemaVersion, in: c,
                debugDescription: "state schema \(version) is newer than \(Self.currentSchemaVersion)"
            )
        }
        schemaVersion = version
        serialNumber = try c.decodeIfPresent(String.self, forKey: .serialNumber) ?? ""
        pumpAddress = try c.decodeIfPresent(String.self, forKey: .pumpAddress) ?? ""
        btPassword = try c.decodeIfPresent(String.self, forKey: .btPassword) ?? ""
        btPasswordAlternate = try c.decodeIfPresent(String.self, forKey: .btPasswordAlternate) ?? ""
        heartbeatPeriod = try c.decodeIfPresent(Int.self, forKey: .heartbeatPeriod) ?? ApexConst.heartbeatPeriodDefault
        alarmDuration = try c.decodeIfPresent(Int.self, forKey: .alarmDuration) ?? ApexSettings.alarmDurationNormal
        traceEnabled = try c.decodeIfPresent(Bool.self, forKey: .traceEnabled) ?? true
        tracePublicInLog = try c.decodeIfPresent(Bool.self, forKey: .tracePublicInLog) ?? false
        deepLogging = try c.decodeIfPresent(Bool.self, forKey: .deepLogging) ?? false
        pumpRegisteredAtMs = try c.decodeIfPresent(Int.self, forKey: .pumpRegisteredAtMs) ?? 0
        maxBolusUnits = try c.decodeIfPresent(Double.self, forKey: .maxBolusUnits) ?? 0
        maxBasalRate = try c.decodeIfPresent(Double.self, forKey: .maxBasalRate) ?? 0
        limitsKnown = try c.decodeIfPresent(Bool.self, forKey: .limitsKnown) ?? false
        insulinType = try c.decodeIfPresent(Int.self, forKey: .insulinType)
        onboarded = try c.decodeIfPresent(Bool.self, forKey: .onboarded) ?? false
        setupPending = try c.decodeIfPresent(Bool.self, forKey: .setupPending) ?? false
        rows = try c.decodeIfPresent([Row].self, forKey: .rows) ?? []
        runningTbr = try c.decodeIfPresent(RunningTbr.self, forKey: .runningTbr)
        accountOpen = try c.decodeIfPresent(Bool.self, forKey: .accountOpen) ?? false
        activePumpAlarmCodes = try c.decodeIfPresent([Int].self, forKey: .activePumpAlarmCodes)
    }

    /// Mirrors `init(from:)` field for field, except the passwords: they are written only while
    /// non-empty — that is, only while a password whose Keychain write failed is still pending
    /// migration. Once stored in the Keychain the state field is empty and no password is encoded.
    func encode(to encoder: Encoder) throws {
        var c = try encoder.container(keyedBy: CodingKeys.self)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        try c.encode(serialNumber, forKey: .serialNumber)
        try c.encode(pumpAddress, forKey: .pumpAddress)
        try c.encodeIfPresent(btPassword.isEmpty ? nil : btPassword, forKey: .btPassword)
        try c.encodeIfPresent(btPasswordAlternate.isEmpty ? nil : btPasswordAlternate, forKey: .btPasswordAlternate)
        try c.encode(heartbeatPeriod, forKey: .heartbeatPeriod)
        try c.encode(alarmDuration, forKey: .alarmDuration)
        try c.encode(traceEnabled, forKey: .traceEnabled)
        try c.encode(tracePublicInLog, forKey: .tracePublicInLog)
        try c.encode(deepLogging, forKey: .deepLogging)
        try c.encode(pumpRegisteredAtMs, forKey: .pumpRegisteredAtMs)
        try c.encode(maxBolusUnits, forKey: .maxBolusUnits)
        try c.encode(maxBasalRate, forKey: .maxBasalRate)
        try c.encode(limitsKnown, forKey: .limitsKnown)
        try c.encodeIfPresent(insulinType, forKey: .insulinType)
        try c.encode(onboarded, forKey: .onboarded)
        try c.encode(setupPending, forKey: .setupPending)
        try c.encode(rows, forKey: .rows)
        try c.encodeIfPresent(runningTbr, forKey: .runningTbr)
        try c.encode(accountOpen, forKey: .accountOpen)
        try c.encodeIfPresent(activePumpAlarmCodes, forKey: .activePumpAlarmCodes)
    }

    var rawState: [String: Any] {
        do {
            return ["state": try encodedForStorage()]
        } catch {
            apexStateLogger.error("Apex: the manager state did not encode, \(error.localizedDescription)")
            return ["state": #"{"schemaVersion":1}"#]
        }
    }

    /// The sanitized state as the JSON string the app keeps; throws when it cannot be encoded.
    func encodedForStorage() throws -> String {
        let data = try JSONEncoder().encode(sanitizedForStorage())
        guard let text = String(data: data, encoding: .utf8) else {
            throw EncodingError.invalidValue(
                data, EncodingError.Context(codingPath: [], debugDescription: "state encoded to non-UTF-8 data")
            )
        }
        return text
    }

    /// The state with every non-finite value replaced by zero, so that JSON encoding cannot fail and
    /// a corrupt value cannot take the whole state with it.
    func sanitizedForStorage() -> ApexManagerState {
        var copy = self
        copy.maxBolusUnits = Self.finite(maxBolusUnits)
        copy.maxBasalRate = Self.finite(maxBasalRate)
        copy.rows = rows.map { row in
            var row = row
            row.units = Self.finite(row.units)
            return row
        }
        if var tbr = copy.runningTbr {
            tbr.rate = Self.finite(tbr.rate)
            copy.runningTbr = tbr
        }
        return copy
    }

    private static func finite(_ value: Double) -> Double {
        value.isFinite ? value : 0
    }
}

/// The driver's settings, read from and written to the manager's state. Every change is told to
/// `onChange`, so that the app saves the state.
final class ApexManagerSettings: ApexPreferences {

    private let lock = NSLock()
    private var value: ApexManagerState
    private let passwords: ApexPasswordStore
    var onChange: (() -> Void)?

    /// The last state JSON that encoded successfully, handed back when an encode fails so that a
    /// corrupt value cannot make the app keep only the schema stub and lose the paired pump.
    private var lastGoodStateJSON: String?

    /// How a state is encoded for storage: the real encoder by default. Tests replace it to force
    /// a failure, because every double in the state is already sanitized and no value can make
    /// the real encoder throw. Internal only; never part of a public surface.
    var stateEncoder: (ApexManagerState) throws -> String = { try $0.encodedForStorage() }

    init(_ state: ApexManagerState, passwords: ApexPasswordStore = ApexKeychainPasswordStore()) {
        self.passwords = passwords
        value = state
        // Migrate any legacy password out of the state before `onChange` can be wired: a field
        // whose write succeeded is cleared, one whose write failed stays (and keeps encoding)
        // until a later launch migrates it.
        var primaryFailed = false
        var alternateFailed = false
        lock.lock()
        if !value.serialNumber.isEmpty {
            if !value.btPassword.isEmpty {
                if passwords.setPassword(value.btPassword, forSerial: value.serialNumber, alternate: false) {
                    value.btPassword = ""
                } else {
                    primaryFailed = true
                }
            }
            if !value.btPasswordAlternate.isEmpty {
                if passwords.setPassword(value.btPasswordAlternate, forSerial: value.serialNumber, alternate: true) {
                    value.btPasswordAlternate = ""
                } else {
                    alternateFailed = true
                }
            }
        }
        lock.unlock()
        if primaryFailed { logPasswordWriteFailure() }
        if alternateFailed { logPasswordWriteFailure() }
    }

    var state: ApexManagerState {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    /// The current state as the app keeps it: encoded fresh, and the last good blob when that
    /// encode fails (the schema stub only before the first success).
    var rawState: [String: Any] {
        lock.lock()
        let snapshot = value
        lock.unlock()
        do {
            let json = try encodeStateForStorage(snapshot)
            lock.lock()
            // The state may have moved on while encoding outside the lock: only a blob that is
            // still the current state's becomes the last good one a later failure falls back to.
            if value == snapshot { lastGoodStateJSON = json }
            lock.unlock()
            return ["state": json]
        } catch {
            apexStateLogger.error("Apex: the manager state did not encode, \(error.localizedDescription)")
            lock.lock()
            let lastGood = lastGoodStateJSON
            lock.unlock()
            return ["state": lastGood ?? #"{"schemaVersion":1}"#]
        }
    }

    /// Encode one state for storage through `stateEncoder`, captured under `lock` so the closure
    /// a caller relies on is the one in place when the encode starts.
    func encodeStateForStorage(_ state: ApexManagerState) throws -> String {
        lock.lock()
        let encoder = stateEncoder
        lock.unlock()
        return try encoder(state)
    }

    /// Change the state and tell that it changed.
    func update(_ change: (inout ApexManagerState) -> Void) {
        lock.lock()
        let before = value
        change(&value)
        let changed = value != before
        lock.unlock()
        if changed { onChange?() }
    }

    var serialNumber: String { state.serialNumber }
    var heartbeatPeriod: Int { state.heartbeatPeriod }
    var traceEnabled: Bool { state.traceEnabled }
    var deepLogging: Bool { state.deepLogging }
    var pumpRegisteredAtMs: Int { state.pumpRegisteredAtMs }
    var pumpAddress: String { state.pumpAddress }
    var maxBolusUnits: Double { state.maxBolusUnits }
    var maxBasalRate: Double { state.maxBasalRate }

    /// The app knows both limits, and they are values the pump can carry: a state whose flag survived
    /// but whose sanitized pair is zero is not known, and neither is a positive value below the pump's
    /// half step, which would round to a zero limit on the wire.
    var limitsKnown: Bool {
        let current = state
        return ApexLimits.limitsAreKnown(
            bolus: current.maxBolusUnits, basal: current.maxBasalRate, known: current.limitsKnown
        )
    }

    /// Keep a pair of limits that the pump can carry; a nil or invalid value leaves the stored pair
    /// alone, and a known pair stays known.
    @discardableResult
    func applyLimits(maxBolusUnits: Double?, maxBasalRate: Double?) -> Bool {
        guard let bolus = maxBolusUnits, let basal = maxBasalRate,
              ApexLimits.limitsAreKnown(bolus: bolus, basal: basal, known: true)
        else { return limitsKnown }
        update { state in
            state.maxBolusUnits = bolus
            state.maxBasalRate = basal
            state.limitsKnown = true
        }
        return true
    }

    /// The basal is written as the commands ordered it: the app does not let a pump take rows out again.
    var exactBasal: String { ExactBasalMode.off.rawValue }

    /// A refill is not told to the app: the reservoir value is.
    var refillEvent: Bool { false }

    var alarmDuration: Int {
        get { state.alarmDuration }
        set { update { $0.alarmDuration = newValue } }
    }

    /// The stored password for the current serial when there is one, else the password still
    /// held in the state (a migration whose write failed, or no serial to store under yet).
    /// A non-empty state field is newer than any stored value — the setter clears it on success,
    /// so it is only non-empty when the last write failed — and wins over the store. This revises
    /// the spec's getter-priority settlement: the store-first rule shadowed a newer fallback
    /// after a failed write left a stale entry behind.
    private func storedPassword(alternate: Bool) -> String {
        lock.lock()
        let serial = value.serialNumber
        let fallback = alternate ? value.btPasswordAlternate : value.btPassword
        lock.unlock()
        if !fallback.isEmpty { return fallback }
        guard !serial.isEmpty, let stored = passwords.password(forSerial: serial, alternate: alternate) else {
            return fallback
        }
        return stored
    }

    /// A failed Keychain write keeps the value in the state and retries on the next load or setter
    /// call, so it is logged (never the password itself) rather than failing silently.
    private func logPasswordWriteFailure() {
        apexStateLogger.error("Apex: the pump password could not be kept in the Keychain; it stays in the state until the next try")
    }

    /// Write through to the store under `lock`; the state field is cleared on success and holds
    /// the value otherwise (including an empty value, which clears the stored entry). `onChange`
    /// fires exactly when the state changed, and never under `lock`.
    private func setStoredPassword(_ newValue: String, alternate: Bool) {
        lock.lock()
        let before = value
        var stored = false
        var writeFailed = false
        if !value.serialNumber.isEmpty {
            stored = passwords.setPassword(newValue, forSerial: value.serialNumber, alternate: alternate)
            writeFailed = !stored && !newValue.isEmpty
        }
        if alternate {
            value.btPasswordAlternate = stored ? "" : newValue
        } else {
            value.btPassword = stored ? "" : newValue
        }
        let changed = value != before
        lock.unlock()
        if writeFailed { logPasswordWriteFailure() }
        if changed { onChange?() }
    }

    var btPassword: String {
        get { storedPassword(alternate: false) }
        set { setStoredPassword(newValue, alternate: false) }
    }

    var btPasswordAlternate: String {
        get { storedPassword(alternate: true) }
        set { setStoredPassword(newValue, alternate: true) }
    }

    /// Forget both passwords for the current serial: the stored entries and the state fields.
    func deletePasswords() {
        lock.lock()
        let before = value
        if !value.serialNumber.isEmpty {
            passwords.deletePasswords(forSerial: value.serialNumber)
        }
        value.btPassword = ""
        value.btPasswordAlternate = ""
        let changed = value != before
        lock.unlock()
        if changed { onChange?() }
    }
}

/// The driver's log: the system log, and the last lines kept for the pump screen.
final class ApexManagerLog: ApexLog {

    private let lock = NSLock()
    private var kept: [String] = []
    private let system = os.Logger(subsystem: "apex.kit", category: "driver")

    /// Called with every warning and error, for the app's own device log.
    var onProblem: ((String) -> Void)?

    @Atomic var tracePublic = false

    /// The last lines, oldest first.
    var lines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return kept
    }

    private func keep(_ level: String, _ message: String) {
        // Format under `stampLock` (the formatter is shared across instances), then release it
        // before taking the instance lock, which guards only `kept`.
        Self.stampLock.lock()
        let stamp = Self.stampFormatter.string(from: Date())
        Self.stampLock.unlock()
        lock.lock()
        kept.append("\(stamp) \(level) \(message)")
        if kept.count > Self.linesKept { kept.removeFirst(kept.count - Self.linesKept) }
        lock.unlock()
    }

    func debug(_ message: String) {
        system.debug("\(message, privacy: .private)")
        keep("D", message)
    }

    func info(_ message: String) {
        system.info("\(message, privacy: .private)")
        keep("I", message)
    }

    func trace(_ message: String) {
        if tracePublic {
            system.notice("\(message, privacy: .public)")
        } else {
            system.info("\(message, privacy: .private)")
        }
        keep("I", message)
    }

    func deep(_ message: String) {
        system.notice("\(message, privacy: .public)")
    }

    func warn(_ message: String) {
        system.warning("\(message, privacy: .private)")
        keep("W", message)
        onProblem?(message)
    }

    func error(_ message: String) {
        system.error("\(message, privacy: .private)")
        keep("E", message)
        onProblem?(message)
    }

    /// Guards `stampFormatter`, shared across instances; the instance `lock` guards only `kept`.
    private static let stampLock = NSLock()

    private static let stampFormatter = ISO8601DateFormatter()

    private static let linesKept = 800
}
