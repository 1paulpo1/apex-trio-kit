/// The newest tubing and cannula records of the pump's refill journal, as the insulin and the cannula changes of
/// the app. Read at every heartbeat until it comes: after the app started or another pump was connected, in each
/// half hour of the clock (from :00 and :30), and after the reservoir grew until the app holds the insulin change,
/// see `markGrowth`. An answer with no record it can read is only logged; a silent pump is counted by the exchange.
public final class RefillJournal {

    private let log: ApexLog
    private let readRefills: () -> ApexJournalAnswer<ApexRefillRecord>?
    private let store: ApexStore
    private let preferences: ApexPreferences
    private let carrier: HostCarrier
    private let history: HostHistory
    private let trace: ApexTrace

    /// The pump whose journal came since the app started: the first heartbeat of a link reads until it comes.
    @Atomic private var readSinceStart = ""

    public init(
        _ log: ApexLog, readRefills: @escaping () -> ApexJournalAnswer<ApexRefillRecord>?, _ store: ApexStore,
        _ preferences: ApexPreferences, _ carrier: HostCarrier, _ history: HostHistory, _ trace: ApexTrace
    ) {
        self.log = log
        self.readRefills = readRefills
        self.store = store
        self.preferences = preferences
        self.carrier = carrier
        self.history = history
        self.trace = trace
    }

    /// After a reconciliation that succeeded, of the heartbeat at `nowMs`: its status shows `reservoirUnits`.
    public func onHeartbeat(_ serial: String, nowMs: Int, reservoirUnits: Double, offsetMs: Int) {
        if !preferences.refillEvent {
            store.putState(serial, Self.watchKey, nil)
            return
        }
        let watch = runningWatch(serial, nowMs: nowMs)
        let halfHour = floorDiv(nowMs + offsetMs, ApexConst.refillReadEveryMs)
        if watch == nil && readSinceStart == serial && store.state(serial, Self.readAtKey) == String(halfHour) { return }

        guard let read = ReadAgain.journal(
            log, what: "refill journal", read: readRefills,
            notWorking: { [log] why in log.warn("Apex: \(why); the refill journal waits for the next read") },
            brokenIn: Self.newestBroken
        ) else { return }
        store.putState(serial, Self.readAtKey, String(halfHour))
        readSinceStart = serial
        let sound = read.answer.entries.map { $0.record }.filter { !$0.dateBroken }
        for record in sound where record.kind != ApexRefillRecord.tubing && record.kind != ApexRefillRecord.cannula {
            log.warn("Apex: refill record \(record.index) of kind \(record.kind), not known, skipped")
        }
        if let cannula = sound.first(where: { $0.kind == ApexRefillRecord.cannula }) {
            hand(serial, cannula, offsetMs: offsetMs, nowMs: nowMs)
        }
        guard let tubing = sound.first(where: { $0.kind == ApexRefillRecord.tubing }) else { return }
        let write = hand(serial, tubing, offsetMs: offsetMs, nowMs: nowMs)
        guard let watch, write.atMs > watch.sinceMs, history.holdsRefill(write) else { return }
        // The cannula fills since the tubing one come out of the new reservoir too.
        let cannulaUnits = sound
            .filter { $0.kind == ApexRefillRecord.cannula && $0.clockSeconds >= tubing.clockSeconds }
            .reduce(0.0) { $0 + $1.units }
        closeWatch(serial, leftUnits: reservoirUnits, tubing, cannulaUnits: cannulaUnits, tubingAtMs: write.atMs)
    }

    /// The watch after a growth, or nil; one older than `ApexConst.refillWatchMs` ends here.
    private func runningWatch(_ serial: String, nowMs: Int) -> Watch? {
        guard let watch = Watch(store.state(serial, Self.watchKey)) else { return nil }
        if nowMs - watch.grewAtMs <= ApexConst.refillWatchMs { return watch }
        log.warn("Apex: the reservoir grew at \(watch.grewAtMs), no new tubing record came in the refill journal since")
        trace.event(.state, "refill_watch", ["state": "no_record", "grewAt": watch.grewAtMs])
        store.putState(serial, Self.watchKey, nil)
        return nil
    }

    /// The tubing record of the growth is in the app: the level against full less primed goes to the log.
    private func closeWatch(
        _ serial: String, leftUnits: Double, _ tubing: ApexRefillRecord, cannulaUnits: Double, tubingAtMs: Int
    ) {
        let expected = ApexRefillRecord.fullReservoirUnits - tubing.units - cannulaUnits
        log.info("Apex: the reservoir grew, its tubing record at \(tubingAtMs): the pump holds \(leftUnits) U, full less tubing \(tubing.units) U and cannula \(cannulaUnits) U is \(expected) U")
        trace.event(.state, "refill_watch", [
            "state": "record", "at": tubingAtMs, "left": leftUnits, "primed": tubing.units, "cannula": cannulaUnits
        ])
        store.putState(serial, Self.watchKey, nil)
    }

    /// `record` to the app, at its moment on the phone's clock.
    @discardableResult
    private func hand(_ serial: String, _ record: ApexRefillRecord, offsetMs: Int, nowMs: Int) -> HostWrite.Refill {
        let atMs = ApexClock.momentOfStamp(
            store, serial, clockSeconds: record.clockSeconds, currentOffsetMs: offsetMs, nowMs: nowMs
        )
        let write = HostWrite.Refill(atMs: atMs, cannula: record.kind == ApexRefillRecord.cannula, units: record.units)
        carrier.carry(.refill(write), serial: serial)
        return write
    }

    /// The newest records with no date: a cell read while the pump writes it. One deeper is old, it is skipped.
    private static func newestBroken(_ answer: ApexJournalAnswer<ApexRefillRecord>) -> [ApexRead<ApexRefillRecord>] {
        Array(answer.entries.prefix { $0.record.dateBroken })
    }

    /// The reservoir grew at `grewAtMs`; the status before it was read at `sinceMs`.
    private struct Watch {

        let sinceMs: Int
        let grewAtMs: Int

        init(sinceMs: Int, grewAtMs: Int) {
            self.sinceMs = sinceMs
            self.grewAtMs = grewAtMs
        }

        init?(_ text: String?) {
            let parts = (text ?? "").split(separator: ";").map { Int($0) }
            guard parts.count == 2, let since = parts[0], let grew = parts[1] else { return nil }
            self.init(sinceMs: since, grewAtMs: grew)
        }

        var text: String { "\(sinceMs);\(grewAtMs)" }
    }

    static let watchKey = "refill_watch"
    static let readAtKey = "refill_read_at"

    /// The reservoir grew at `grewAtMs` since the status read at `sinceMs`. A watch still running stays.
    public static func markGrowth(_ store: ApexStore, _ serial: String, sinceMs: Int, grewAtMs: Int) {
        if let running = Watch(store.state(serial, watchKey)), grewAtMs - running.grewAtMs <= ApexConst.refillWatchMs { return }
        store.putState(serial, watchKey, Watch(sinceMs: sinceMs, grewAtMs: grewAtMs).text)
    }
}
