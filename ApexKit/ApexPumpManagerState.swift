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
    var pumpRegisteredAtMs = 0
    var maxBolusUnits = 0.0
    var maxBasalRate = 0.0
    var limitsKnown = false
    var insulinType: Int?
    var onboarded = false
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
        case heartbeatPeriod, alarmDuration, traceEnabled, pumpRegisteredAtMs
        case maxBolusUnits, maxBasalRate, limitsKnown, insulinType, onboarded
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
        pumpRegisteredAtMs = try c.decodeIfPresent(Int.self, forKey: .pumpRegisteredAtMs) ?? 0
        maxBolusUnits = try c.decodeIfPresent(Double.self, forKey: .maxBolusUnits) ?? 0
        maxBasalRate = try c.decodeIfPresent(Double.self, forKey: .maxBasalRate) ?? 0
        limitsKnown = try c.decodeIfPresent(Bool.self, forKey: .limitsKnown) ?? false
        insulinType = try c.decodeIfPresent(Int.self, forKey: .insulinType)
        onboarded = try c.decodeIfPresent(Bool.self, forKey: .onboarded) ?? false
        rows = try c.decodeIfPresent([Row].self, forKey: .rows) ?? []
        runningTbr = try c.decodeIfPresent(RunningTbr.self, forKey: .runningTbr)
        accountOpen = try c.decodeIfPresent(Bool.self, forKey: .accountOpen) ?? false
        activePumpAlarmCodes = try c.decodeIfPresent([Int].self, forKey: .activePumpAlarmCodes)
    }

    var rawState: [String: Any] {
        let safe = sanitizedForStorage()
        do {
            let data = try JSONEncoder().encode(safe)
            guard let text = String(data: data, encoding: .utf8) else {
                apexStateLogger.error("Apex: the manager state encoded to non-UTF-8 data")
                return ["state": #"{"schemaVersion":1}"#]
            }
            return ["state": text]
        } catch {
            apexStateLogger.error("Apex: the manager state did not encode, \(error.localizedDescription)")
            return ["state": #"{"schemaVersion":1}"#]
        }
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
    var onChange: (() -> Void)?

    init(_ state: ApexManagerState) {
        value = state
    }

    var state: ApexManagerState {
        lock.lock()
        defer { lock.unlock() }
        return value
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
    var pumpRegisteredAtMs: Int { state.pumpRegisteredAtMs }
    var pumpAddress: String { state.pumpAddress }
    var maxBolusUnits: Double { state.maxBolusUnits }
    var maxBasalRate: Double { state.maxBasalRate }

    /// The app knows both limits, and they are values the pump can carry: a state whose flag survived
    /// but whose sanitized pair is zero is not known, and neither is a positive value below the pump's
    /// half step, which would round to a zero limit on the wire.
    var limitsKnown: Bool {
        state.limitsKnown &&
            state.maxBolusUnits.isFinite && state.maxBolusUnits >= ApexProtocol.halfStep &&
            state.maxBolusUnits <= ApexProtocol.maximumBolusUnits &&
            state.maxBasalRate.isFinite && state.maxBasalRate >= ApexProtocol.halfStep &&
            state.maxBasalRate <= ApexProtocol.maximumBolusUnits
    }

    /// Keep a pair of limits that the pump can carry; a nil or invalid value leaves the stored pair
    /// alone, and a known pair stays known.
    @discardableResult
    func applyLimits(maxBolusUnits: Double?, maxBasalRate: Double?) -> Bool {
        guard let bolus = maxBolusUnits, bolus.isFinite, bolus >= ApexProtocol.halfStep,
              bolus <= ApexProtocol.maximumBolusUnits,
              let basal = maxBasalRate, basal.isFinite, basal >= ApexProtocol.halfStep,
              basal <= ApexProtocol.maximumBolusUnits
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

    var btPassword: String {
        get { state.btPassword }
        set { update { $0.btPassword = newValue } }
    }

    var btPasswordAlternate: String {
        get { state.btPasswordAlternate }
        set { update { $0.btPasswordAlternate = newValue } }
    }
}

/// The driver's log: the system log, and the last lines kept for the pump screen.
final class ApexManagerLog: ApexLog {

    private let lock = NSLock()
    private var kept: [String] = []
    private let system = os.Logger(subsystem: "apex.kit", category: "driver")

    /// Called with every warning and error, for the app's own device log.
    var onProblem: ((String) -> Void)?

    /// The last lines, oldest first.
    var lines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return kept
    }

    private func keep(_ level: String, _ message: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        lock.lock()
        kept.append("\(stamp) \(level) \(message)")
        if kept.count > Self.linesKept { kept.removeFirst(kept.count - Self.linesKept) }
        lock.unlock()
    }

    func debug(_ message: String) {
        system.debug("\(message, privacy: .public)")
        keep("D", message)
    }

    func info(_ message: String) {
        system.info("\(message, privacy: .public)")
        keep("I", message)
    }

    func warn(_ message: String) {
        system.warning("\(message, privacy: .public)")
        keep("W", message)
        onProblem?(message)
    }

    func error(_ message: String) {
        system.error("\(message, privacy: .public)")
        keep("E", message)
        onProblem?(message)
    }

    private static let linesKept = 800
}
