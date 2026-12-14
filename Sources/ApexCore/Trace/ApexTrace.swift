import Foundation

/// Which part of the driver, or of the app around it, a trace line came from.
public enum ApexTraceCat: String {

    /// The Bluetooth link itself: connecting, ready, dropped, bytes each way.
    case ble = "BLE"
    /// One request and its answer, the driver's unit of work with the pump.
    case exch = "EXCH"
    /// A connection, from the moment something asked for one until the link closed.
    case sess = "SESS"
    /// What the pump said about itself, once per status read.
    case state = "STATE"
}

/// A machine readable account of what the driver and the app do, one line per event, for questions of
/// cadence a script has to add up. Every line has one shape:
///
/// ```
/// APXT|1|1756100000123|42|r8a3cs3|EXCH|done|what=read_0x12 ok=1 ms=214
/// ```
///
/// marker, format version, epoch milliseconds, sequence number, run and connection, category, event,
/// then `key=value` pairs. Its own time, since the log's has no date; its own sequence, so that a gap
/// shows a hole in the log rather than a quiet stretch.
public final class ApexTrace {

    private let log: ApexLog
    private let preferences: ApexPreferences
    private let time: ApexTime
    private let lock = NSLock()

    private var seq = 0
    private var session = 0
    private var sessionStartedAt = 0
    private var exchanges = 0
    private var exchangeFailures = 0
    private var bytesOut = 0
    private var bytesIn = 0
    private var foreignFrames = 0

    /// Which run of the app a line belongs to: sequence and connection number start again with the process.
    private let run: String

    public init(_ log: ApexLog, _ preferences: ApexPreferences, _ time: ApexTime) {
        self.log = log
        self.preferences = preferences
        self.time = time
        var digits = String((time.nowMs() / 1000) & 0xFFFF, radix: 16)
        while digits.count < 4 { digits = "0" + digits }
        run = "r" + digits
    }

    /// The connection every line is currently attributed to, zero before the first one.
    public var sessionId: Int {
        lock.lock()
        defer { lock.unlock() }
        return session
    }

    /// False when the user has turned the trace off; nothing is written and nothing is counted.
    public var enabled: Bool { preferences.traceEnabled }

    public func now() -> Int {
        time.nowMs()
    }

    public func since(_ startMs: Int) -> Int {
        time.nowMs() - startMs
    }

    public func event(_ category: ApexTraceCat, _ event: String, _ fields: KeyValuePairs<String, Any?> = [:]) {
        if !enabled { return }
        lock.lock()
        seq += 1
        var body = "\(Self.marker)|\(Self.version)|\(time.nowMs())|\(seq)|\(run)s\(session)|\(category.rawValue)|\(Self.clean(event))"
        lock.unlock()
        if !fields.isEmpty {
            body += "|" + fields.map { "\(Self.clean($0.key))=\(Self.clean($0.value))" }.joined(separator: " ")
        }
        log.trace(body)
    }

    public func deepChunk(_ direction: String, _ bytes: [UInt8]) {
        guard preferences.deepLogging else { return }
        lock.lock()
        seq += 1
        let capturedSeq = seq
        let capturedSession = session
        let nowMs = time.nowMs()
        lock.unlock()
        let body = "\(Self.markerDeep)|\(Self.version)|\(nowMs)|\(capturedSeq)|\(run)s\(capturedSession)|\(Self.clean(direction))|len=\(bytes.count)|\(ApexFrame.hex(bytes))"
        log.deep(body)
    }

    /// Begin a connection, counted from the asking: failing to connect is part of what it costs.
    public func sessionOpen(_ reason: String) {
        lock.lock()
        session += 1
        sessionStartedAt = time.nowMs()
        exchanges = 0
        exchangeFailures = 0
        bytesOut = 0
        bytesIn = 0
        foreignFrames = 0
        lock.unlock()
        event(.sess, "open", ["reason": reason])
    }

    /// End the connection and report what it cost: the line the report adds up.
    public func sessionClose(_ reason: String) {
        lock.lock()
        let ms = sessionStartedAt == 0 ? -1 : time.nowMs() - sessionStartedAt
        let counts = (exchanges, exchangeFailures, bytesOut, bytesIn, foreignFrames)
        sessionStartedAt = 0
        lock.unlock()
        event(.sess, "close", [
            "reason": reason, "ms": ms, "exch": counts.0, "failed": counts.1, "out": counts.2, "in": counts.3, "foreign": counts.4
        ])
    }

    /// An answer nothing was waiting for: zero unless another client talks to the same pump.
    public func countForeign() {
        if !enabled { return }
        lock.lock()
        foreignFrames += 1
        lock.unlock()
    }

    public func countExchange(ok: Bool) {
        if !enabled { return }
        lock.lock()
        exchanges += 1
        if !ok { exchangeFailures += 1 }
        lock.unlock()
    }

    public func countOut(_ bytes: Int) {
        if !enabled { return }
        lock.lock()
        bytesOut += bytes
        lock.unlock()
    }

    public func countIn(_ bytes: Int) {
        if !enabled { return }
        lock.lock()
        bytesIn += bytes
        lock.unlock()
    }

    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    static func clean(_ value: Any?) -> String {
        let text = switch value {
        case nil: "-"
        case let flag as Bool: flag ? "1" : "0"
        // Doses and rates to three decimals, always with a dot so the report needs no locale.
        case let number as Double: String(format: "%.3f", locale: Self.posixLocale, number)
        case let some?: "\(some)"
        }
        if text.isEmpty { return "-" }
        var cleaned = String.UnicodeScalarView()
        cleaned.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars {
            cleaned.append(scalar == "|" || scalar == "=" || scalar.properties.isWhitespace ? "_" : scalar)
        }
        return String(cleaned)
    }

    /// What a reader greps for. Deliberately unlike any word the ordinary log uses.
    public static let marker = "APXT"

    static let markerDeep = "DEEP"

    /// Bumped when the shape of a line changes, so an old report refuses a new log loudly.
    public static let version = 1
}

/// A byte as two upper case hex digits, for log and trace lines.
func hexByte(_ byte: UInt8?) -> String {
    let digits = String(byte ?? 0, radix: 16, uppercase: true)
    return "0x" + (digits.count < 2 ? "0" + digits : digits)
}
