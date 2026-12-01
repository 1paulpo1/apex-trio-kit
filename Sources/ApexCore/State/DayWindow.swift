import Foundation

/// Where the comparison of the day on the screen starts, and what the pump had counted there.
///
/// The problem. The app counts its rows from the phone's midnight, the pump counts its day from its own
/// midnight or from the moment it opened a new day. The two days are the same only while the pump's
/// clock stands in the phone's zone from midnight on. After the app started in the middle of a day, or
/// after the zone moved, the two sums cover different spans, and the gap shows insulin nobody lost.
///
/// The rule. Both sides are counted from one start: the app's rows from its moment, the pump's count
/// less what the pump had counted there.
/// - The first heartbeat after the app started is the start.
/// - The zone moved, and the pump went on in the same day: the last heartbeat before the clock write
///   is the start, with its count.
/// - The zone moved, and the pump opened a new day for the new date: the clock write is the start,
///   from nothing.
/// - A new day with no move of the zone is the pump's midnight: the phone's midnight is the start,
///   from nothing.
/// - A count below the one at the start is a day the pump began over after a power loss: the
///   heartbeat that shows it is the start.
/// Every start is a whole minute: the heartbeat of minute M brings the pump up to M-1:59.999, and the
/// rows of what the pump did after it start at M:00, so a start at the millisecond the heartbeat came
/// would leave them out.
public final class DayWindow {

    /// The pump's counts of its day at one moment, U, with the day and the offset of its clock.
    public struct Count: Equatable {

        /// The start of the minute the count was taken in, see the rule above.
        public let atMs: Int
        /// The day of the daily statistics, as its clock key.
        public let dayKey: Int
        public let offsetMs: Int
        public let counterUnits: Double
        public let bolusUnits: Double
        public let basalUnits: Double

        public init(atMs: Int, dayKey: Int, offsetMs: Int, counterUnits: Double, bolusUnits: Double, basalUnits: Double) {
            self.atMs = ApexClock.minuteStart(atMs)
            self.dayKey = dayKey
            self.offsetMs = offsetMs
            self.counterUnits = counterUnits
            self.bolusUnits = bolusUnits
            self.basalUnits = basalUnits
        }

        public func fromNothing(atMs: Int) -> Count {
            Count(atMs: atMs, dayKey: dayKey, offsetMs: offsetMs, counterUnits: 0.0, bolusUnits: 0.0, basalUnits: 0.0)
        }

        /// Below `other` in some field: the same day cannot go back.
        public func below(_ other: Count) -> Bool {
            counterUnits < other.counterUnits - ApexProtocol.rounding ||
                bolusUnits < other.bolusUnits - ApexProtocol.rounding ||
                basalUnits < other.basalUnits - ApexProtocol.rounding
        }
    }

    private let lock = NSLock()
    private var start: Count?
    private var last: Count?

    public init() {}

    /// The start for the heartbeat that counted `now`. `clockWrittenAtMs` is the last clock write,
    /// `midnightMs` the phone's midnight before `now`.
    public func move(_ now: Count, clockWrittenAtMs: Int?, midnightMs: Int) -> Count {
        lock.lock()
        defer { lock.unlock() }
        let next: Count
        if let from = start, let before = last {
            if now.offsetMs != before.offsetMs {
                next = now.dayKey == before.dayKey ? before : now.fromNothing(atMs: clockWrittenAtMs ?? before.atMs)
            } else if now.dayKey != from.dayKey {
                next = now.fromNothing(atMs: max(midnightMs, from.atMs))
            } else if now.below(from) {
                next = now
            } else {
                next = from
            }
        } else {
            next = now
        }
        start = next
        last = now
        return next
    }

    /// Forget the start: another pump, or this one paired afresh.
    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        start = nil
        last = nil
    }
}

/// What the screen shows of the last picture: a few numbers, taken when the picture was read.
public struct PictureSummary: Equatable {

    public let heartbeatAtMs: Int
    /// Today's day of the daily statistics, by kind; nil when the answer had no day.
    public let dayBolusUnits: Double?
    public let dayBasalUnits: Double?
    public let dayTbrUnits: Double?
    /// The newest bolus record: when, as a moment, and how much was delivered; nil when the journal is empty.
    public let topBolusAtMs: Int?
    public let topBolusUnits: Double?
    /// The reconciliation of this picture succeeded, see `Reconciliation`. False while a bolus runs, or
    /// when the journal waits for the next read: the pump counts what the app has no row for yet.
    public let reconciled: Bool
    /// Where the comparison of the day starts, see `DayWindow`; nil when not `reconciled` or with no day in the answer.
    public let dayFrom: DayWindow.Count?

    public init(
        heartbeatAtMs: Int,
        dayBolusUnits: Double?,
        dayBasalUnits: Double?,
        dayTbrUnits: Double?,
        topBolusAtMs: Int?,
        topBolusUnits: Double?,
        reconciled: Bool,
        dayFrom: DayWindow.Count? = nil
    ) {
        self.heartbeatAtMs = heartbeatAtMs
        self.dayBolusUnits = dayBolusUnits
        self.dayBasalUnits = dayBasalUnits
        self.dayTbrUnits = dayTbrUnits
        self.topBolusAtMs = topBolusAtMs
        self.topBolusUnits = topBolusUnits
        self.reconciled = reconciled
        self.dayFrom = dayFrom
    }
}
