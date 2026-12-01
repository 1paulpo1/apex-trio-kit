/// The temporary basal rows, held against the pump. A reconciliation is any read of Status V1: the
/// heartbeat, the read before and after our command. The status of the last reconciliation and the
/// moment it stands for are kept; nothing else.
///
/// The plain path: our command writes its row at the moment of the order, see `TbrCommand`, and the
/// status read after it is the last reconciliation, see `ordered`. The next status that shows the same
/// temporary basal tells that nothing happened, see `TbrGate`. Anything else the status shows was not
/// done by our commands: another's temporary basal, one started or stopped on the pump, the end of ours
/// by itself. That is found and written in `ForeignTbr`.
///
/// The moment of the last reconciliation never goes back: the heartbeat stands for the start of its
/// minute, but a status read after our command in that minute stands for its own read.
///
/// What a temporary basal delivered is not taken from here: the rows stand as ordered.
public final class TbrReconciliation {

    private let store: ApexStore
    private let foreign: ForeignTbr

    public init(_ log: ApexLog, _ store: ApexStore, _ carrier: HostCarrier, _ trace: ApexTrace) {
        self.store = store
        foreign = ForeignTbr(log, store, carrier, trace)
    }

    /// The status of the last reconciliation and the moment it stands for.
    public struct Reconciled: Equatable {
        public let status: ApexStatusV1
        public let atMs: Int
    }

    /// The last reconciliation, or nil before the first.
    public func last(_ serial: String) -> Reconciled? {
        Self.lastOf(store, serial)
    }

    /// Settle the status `card` read now against the last reconciliation, with `facts` read as the
    /// gate said, see `TbrGate`; nil when nothing was read. The read knows the pump up to `boundMs`:
    /// the start of the heartbeat's minute, or the moment of a read outside the heartbeat.
    public func settle(_ serial: String, _ card: ApexPumpState.StatusCard, facts: TbrFacts?, offsetMs: Int, boundMs: Int) {
        guard let last = last(serial) else {
            foreign.firstReconciliation(serial, card, offsetMs: offsetMs, boundMs: boundMs)
            keep(serial, card, atMs: boundMs)
            return
        }
        let decision = TbrGate.decide(last: last.status, now: card.status)
        if !decision.read {
            keep(serial, card, atMs: max(last.atMs, boundMs))
            return
        }
        let lastPointMs = foreign.settleChanged(
            serial, last: last, card, facts: facts, why: decision.reason, offsetMs: offsetMs, boundMs: boundMs
        )
        keep(serial, card, atMs: max(last.atMs, boundMs, lastPointMs))
    }

    /// Our command was done and the status `card` read after it shows so: it is the last reconciliation, at its own read.
    public func ordered(_ serial: String, _ card: ApexPumpState.StatusCard) {
        keep(serial, card, atMs: max(last(serial)?.atMs ?? Int.min, card.readAtMs))
    }

    private func keep(_ serial: String, _ card: ApexPumpState.StatusCard, atMs: Int) {
        store.saveSnapshot(serial, .status, Snapshot(frames: [card.raw], readAtMs: atMs))
    }

    /// The last reconciliation kept in `store`, or nil before the first.
    public static func lastOf(_ store: ApexStore, _ serial: String) -> Reconciled? {
        guard let kept = store.snapshot(serial, .status), let frame = kept.frames.first,
              let status = ApexStatusV1.decode(ApexResponseFrame(frame)) else { return nil }
        return Reconciled(status: status, atMs: kept.readAtMs)
    }
}

/// Temporary basals the driver did not order, found by the reconciliation.
///
/// The problem. The driver writes a row for each temporary basal it orders, and after each command
/// it keeps the status it read, see `TbrReconciliation`. A temporary basal can also be started, cancelled or
/// replaced on the pump's keys or by another client, or stopped by the pump itself. Nothing tells
/// the driver about it: the pump has no journal of temporary basals the driver reads. Left alone,
/// the app would count insulin the pump did not give, or miss insulin it gave.
///
/// When it applies. When the status read now differs from the status of the last reconciliation, or
/// neither shows a temporary basal (another's may have begun and ended between them), see `TbrGate`;
/// and at the very first reconciliation, when the status shows one running that no row stands for.
/// A status that shows the same temporary basal as last time never comes here. The end of our own
/// temporary basal that ran its length comes here too: only the last finished one (0x0B) tells it
/// apart from another's that took its place.
///
/// The way out. The status read now is held against the last one:
/// - None before and none now: the last finished one (0x0B), when it ended in a minute after the
///   last reconciliation, is another's that began and ended between them: its row.
/// - They differ: the one that ran ended. 0x0B says where when it is that one, by all its fields
///   (start minute, rate, mode, length); any field apart and ended after the last reconciliation, it
///   is a later one that passed between, and the one that ran ended where it began; an older record
///   says nothing. Only one runs at a time: each one ends where the next one begins. The one the
///   status shows running now gets its row from its start. With no end told, the one that ran ended
///   where the next began, or by itself when its length is over, or in the middle of the span.
///
/// Every point of a row has a source or is placed. The pump gives its points only by their minute,
/// or only by the status: the point goes in the middle of the span nothing is known of, from the last
/// reconciliation, or the start of its minute when later, to the end of its minute, or the read when
/// earlier. With only the status, the span ends at the bound of the read. Several points in one span
/// share it evenly. An end and the next start in one minute are one point: the next one took its place.
final class ForeignTbr {

    private let log: ApexLog
    private let store: ApexStore
    private let carrier: HostCarrier
    private let trace: ApexTrace

    init(_ log: ApexLog, _ store: ApexStore, _ carrier: HostCarrier, _ trace: ApexTrace) {
        self.log = log
        self.store = store
        self.carrier = carrier
        self.trace = trace
    }

    /// The first reconciliation of this pump: the temporary basal the status `card` shows running, when
    /// one runs, gets its row from its start. Nothing before it is known. `boundMs` is the bound of the read.
    func firstReconciliation(_ serial: String, _ card: ApexPumpState.StatusCard, offsetMs: Int, boundMs: Int) {
        let readAtMs = card.readAtMs
        guard let running = TbrFacts.runningOf(card.status) else { return }
        let points = Points(fromMs: Int.min, readAtMs: readAtMs, boundMs: boundMs)
        let start = points.start(minuteOf(serial, running.startClockSeconds, offsetMs, readAtMs))
        points.place()
        writeRunning(serial, running, startMs: start.atMs, offsetMs: offsetMs, readAtMs: readAtMs, why: "first reconciliation")
    }

    /// The status `card` read now differs from the status of the `last` reconciliation, or neither shows a
    /// temporary basal, see the rules above. `facts` were read as the gate said, `why` the gate's reason.
    /// The read knows the pump up to `boundMs`. Returns the moment of the last point placed, see `Points.lastPointMs`.
    func settleChanged(
        _ serial: String, last: TbrReconciliation.Reconciled, _ card: ApexPumpState.StatusCard, facts: TbrFacts?,
        why: String, offsetMs: Int, boundMs: Int
    ) -> Int {
        let readAtMs = card.readAtMs
        let running = TbrFacts.runningOf(card.status)
        let before = TbrFacts.runningOf(last.status)
        let end = facts?.end
        let lastMinuteMs = ApexClock.minuteStart(last.atMs)
        let points = Points(fromMs: last.atMs, readAtMs: readAtMs, boundMs: max(boundMs, last.atMs))
        // The last finished one is that one that ran when every field is the same; else it is a later one
        // when it ended after the last reconciliation's minute.
        var own: TbrFacts.End?
        if let end, let before, end.sameAs(before) { own = end }
        var between: TbrFacts.End?
        if let end, own == nil, minuteOf(serial, end.endClockSeconds, offsetMs, readAtMs) > lastMinuteMs { between = end }

        var stop: Points.Point?
        var stopIsNextStart = false
        var how = ""
        if let before {
            if let own, own.completed {
                how = "it ran its length"
            } else if let own {
                stop = points.end(minuteOf(serial, own.endClockSeconds, offsetMs, readAtMs))
                how = own.resultText
            } else if between != nil || running != nil {
                stopIsNextStart = true
                how = "another's took its place"
            } else if stampMs(serial, before.startClockSeconds, offsetMs, readAtMs) + before.durationMinutes * ApexClock.minuteMs - ApexClock.minuteMs <= readAtMs {
                how = "no temporary basal runs and its length is over, it ran out"
            } else {
                stop = points.end(nil)
                how = "no temporary basal runs, and nothing tells when it ended"
            }
        }
        var betweenStart: Points.Point?
        var betweenEnd: Points.Point?
        if let between {
            let start = points.start(minuteOf(serial, between.startClockSeconds, offsetMs, readAtMs))
            betweenStart = start
            // The one that ran ended where the next one began.
            if stopIsNextStart {
                stop = start
                stopIsNextStart = false
            }
            if !between.completed { betweenEnd = points.end(minuteOf(serial, between.endClockSeconds, offsetMs, readAtMs)) }
        }
        var runningStart: Points.Point?
        if let running {
            let start = points.start(minuteOf(serial, running.startClockSeconds, offsetMs, readAtMs))
            runningStart = start
            if stopIsNextStart {
                stop = start
                stopIsNextStart = false
            }
        }
        points.place()

        if let before {
            if let stop { carrier.carry(.stopTbr(HostWrite.StopTbr(endMs: stop.atMs)), serial: serial) }
            log.info("Apex: the temporary basal \(before.text) is over, \(how)\(stop.map { "; its row ends at \($0.atMs)" } ?? "")")
            trace.event(.state, "tbr_closed", ["at": stop?.atMs, "how": how])
        }
        if let between, let betweenStart {
            let endMs = betweenEnd?.atMs ?? (betweenStart.atMs + between.durationMinutes * ApexClock.minuteMs)
            let rate = between.rate ?? Double(between.percent ?? 0)
            let pumpId = stampMs(serial, between.startClockSeconds, offsetMs, readAtMs)
            if endMs > betweenStart.atMs {
                carrier.carry(.tbr(HostWrite.Tbr(
                    pumpId: pumpId, startMs: betweenStart.atMs, rate: rate, isAbsolute: between.rate != nil,
                    durationMs: endMs - betweenStart.atMs, type: HostWrite.normal
                )), serial: serial)
            }
            log.info("Apex: another's temporary basal began and ended between two reconciliations, \(between.amountAsked) for \(between.durationMinutes) min, \(between.resultText): its row from \(betweenStart.atMs) to \(endMs)")
            trace.event(.state, "tbr_foreign_over", ["from": betweenStart.atMs, "to": endMs, "amount": between.amountAsked])
        }
        if let running, let runningStart {
            writeRunning(serial, running, startMs: runningStart.atMs, offsetMs: offsetMs, readAtMs: readAtMs, why: why)
        }
        return points.lastPointMs
    }

    /// A temporary basal the status shows running and no row of ours stands for: its row from `startMs`, for its length.
    private func writeRunning(_ serial: String, _ running: TbrFacts.Running, startMs: Int, offsetMs: Int, readAtMs: Int, why: String) {
        let pumpId = stampMs(serial, running.startClockSeconds, offsetMs, readAtMs)
        carrier.carry(.tbr(HostWrite.Tbr(
            pumpId: pumpId, startMs: startMs, rate: running.rate, isAbsolute: true,
            durationMs: running.durationMinutes * ApexClock.minuteMs, type: HostWrite.normal
        )), serial: serial)
        log.info("Apex: a temporary basal runs that no row stands for, \(running.text), \(why): its row from \(startMs)")
        trace.event(.state, "tbr_foreign_running", ["at": startMs, "rate": running.rate, "minutes": running.durationMinutes])
    }

    private func stampMs(_ serial: String, _ clockSeconds: Int, _ offsetMs: Int, _ readAtMs: Int) -> Int {
        ApexClock.momentOfStamp(store, serial, clockSeconds: clockSeconds, currentOffsetMs: offsetMs, nowMs: readAtMs)
    }

    /// The start of the minute of the pump's stamp.
    private func minuteOf(_ serial: String, _ clockSeconds: Int, _ offsetMs: Int, _ readAtMs: Int) -> Int {
        ApexClock.minuteStart(stampMs(serial, clockSeconds, offsetMs, readAtMs))
    }

    /// The points of one reconciliation that have no source of their own, in their order. A point with
    /// a minute lies in that minute, after the last reconciliation and before the read. A point with no
    /// minute, told only by the status, lies before the bound of the read. Points in one span share it evenly.
    final class Points {

        final class Point {
            let minuteMs: Int?
            var atMs = 0

            init(_ minuteMs: Int?) {
                self.minuteMs = minuteMs
            }
        }

        private let fromMs: Int
        private let readAtMs: Int
        private let boundMs: Int
        private var all: [Point] = []
        private var pendingEnd: Point?

        init(fromMs: Int, readAtMs: Int, boundMs: Int) {
            self.fromMs = fromMs
            self.readAtMs = readAtMs
            self.boundMs = boundMs
        }

        /// An end in `minuteMs`, or told only by the status when nil.
        func end(_ minuteMs: Int?) -> Point {
            let point = Point(minuteMs)
            all.append(point)
            pendingEnd = point
            return point
        }

        /// A start in `minuteMs`. With an end just before it in the same minute, it is one point.
        func start(_ minuteMs: Int) -> Point {
            let point: Point
            if let ended = pendingEnd, ended.minuteMs == minuteMs {
                point = ended
            } else {
                point = Point(minuteMs)
                all.append(point)
            }
            pendingEnd = nil
            return point
        }

        func place() {
            var previous = fromMs
            var i = 0
            while i < all.count {
                let minuteMs = all[i].minuteMs
                var j = i
                while j + 1 < all.count && all[j + 1].minuteMs == minuteMs { j += 1 }
                let from = max(previous, minuteMs ?? fromMs)
                let to = max(from, minuteMs.map { min($0 + ApexClock.minuteMs, readAtMs) } ?? boundMs)
                let count = j - i + 1
                for k in 0..<count { all[i + k].atMs = from + (to - from) * (k + 1) / (count + 1) }
                previous = all[j].atMs
                i = j + 1
            }
        }

        /// The moment of the last point, after `place`; the least number when there are no points.
        var lastPointMs: Int { all.last?.atMs ?? Int.min }
    }
}
