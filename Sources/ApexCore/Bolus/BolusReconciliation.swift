import Foundation

/// The one reconciliation of boluses, at the heartbeat with no bolus running. The answer is laid over the
/// cells, see `BolusCells`; one that does not lay over them is read whole, see `WholeJournal`. Each new
/// record is paired with our bolus, see `BolusAccount.pair`, and the rows must sum to the move of the bolus
/// field of the statistics. A record that looks sound goes as it is, ours or another's; a difference goes
/// only to faulty records, see `FaultyCell.suspicion`, and to our boluses whose end was not seen whole. What
/// none can take draws a line, see `MismatchLine`. The cells are filled with what went in and whether the row
/// is in the host app.
public final class BolusReconciliation {

    private let log: ApexLog
    private let store: ApexStore
    private let carrier: HostCarrier
    private let preferences: ApexPreferences
    private let reservoirNow: () -> Double?
    private let trace: ApexTrace
    private let table: WholeJournal

    /// How many identical whole-journal breaks in a row take the journal whole as new, see `noteWholeBreak`.
    static let wholeBreakLimit = 3
    static let breakHashKey = "bolusJournalBreakHash"
    static let breakCountKey = "bolusJournalBreakCount"

    private let wholeLock = NSLock()
    private var judgedWhole: (serial: String, whole: ApexJournalAnswer<ApexBolusRecord>)?

    /// - Parameters:
    ///   - readWhole: reads the whole bolus journal, see `WholeJournal`
    ///   - reservoirNow: the reservoir of the newest status read, U; nil before the first status
    public init(
        _ log: ApexLog, _ store: ApexStore, readWhole: @escaping (String) -> ApexJournalAnswer<ApexBolusRecord>?,
        _ carrier: HostCarrier, _ history: HostHistory, _ preferences: ApexPreferences,
        reservoirNow: @escaping () -> Double?, _ trace: ApexTrace
    ) {
        self.log = log
        self.store = store
        self.carrier = carrier
        self.preferences = preferences
        self.reservoirNow = reservoirNow
        self.trace = trace
        table = WholeJournal(log, store, readWhole: readWhole, carrier, history, trace)
    }

    /// What the reconciliation made: the rows and notices, and what each line of the span came to. `told`: the
    /// line drawn, see `MismatchLine`; it is told only once the reconciliation is kept, see `Reconciliation`.
    public struct Settled {

        public let writes: [HostWrite]
        public let lines: [Line]
        public let told: [HostWrite]

        public init(writes: [HostWrite], lines: [Line] = [], told: [HostWrite] = []) {
            self.writes = writes
            self.lines = lines
            self.told = told
        }

        /// One line of the span: the record `seq`, our bolus `actionId`, what went in and when, and its row, nil
        /// when none was written; when the reconciliation ran and the bolus field of the statistics for the day
        /// of the bolus then.
        public struct Line {

            public let seq: Int?
            public let actionId: Int?
            public let units: Double
            public let atMs: Int
            public let faulty: Bool
            public let row: HostWrite.Bolus?
            public let settledAtMs: Int?
            public let dayBolusUnits: Double?

            func filled(inHost: Bool) -> BolusCells.Filled {
                BolusCells.Filled(
                    seq: seq, actionId: actionId, units: units, atMs: atMs, faulty: faulty, inHost: inHost,
                    settledAtMs: settledAtMs, dayBolusUnits: dayBolusUnits
                )
            }
        }
    }

    /// Who takes a difference first: our bolus in a faulty record, then our bolus whose end we did not see whole,
    /// then a faulty record of somebody else; a sound record never.
    private enum Priority: Int {
        case oursFaulty = 0, oursUnsure, foreignFaulty, never
    }

    /// One row of the span and what it may take of a difference, see `FaultyCell.give`.
    private final class Row {

        var row: HostWrite.Bolus
        let priority: Priority
        let ceiling: Double
        let suspicion: FaultyCell.Suspicion
        let seq: Int?
        var faulty: Bool
        let actionId: Int?

        init(
            _ row: HostWrite.Bolus, _ priority: Priority, ceiling: Double, _ suspicion: FaultyCell.Suspicion,
            seq: Int?, faulty: Bool, actionId: Int? = nil
        ) {
            self.row = row
            self.priority = priority
            self.ceiling = ceiling
            self.suspicion = suspicion
            self.seq = seq
            self.faulty = faulty
            self.actionId = actionId
        }

        var units: Double { row.amountUnits }
    }

    /// Settle `answer`, read at `nowMs` under the clock offset `offsetMs`, against the statistics `days`
    /// read after it, and write the rows. Nil when nothing is kept: the next answer shows the same records.
    /// `allDays`: the first reconciliation since the app started, the closed days of `days` were checked and are taken.
    ///
    /// - Throws: `CodeFaultError` when the journal cannot be what the pump holds, see `WholeJournal.check`
    public func settle(
        _ serial: String, _ answer: ApexJournalAnswer<ApexBolusRecord>, days: ApexJournalAnswer<ApexDailyRecord>,
        offsetMs: Int, nowMs: Int, comparedAtMs: Int? = nil, allDays: Bool = false, forceWhole: Bool = false
    ) throws -> Settled? {
        if answer.entries.isEmpty && !answer.empty {
            log.warn("Apex: the bolus answer has no record it could read, taken as silence: nothing is settled")
            return nil
        }
        // The rows go to the app inside the transaction: cut short, the next answer writes them again over themselves.
        return try store.transaction {
            try settleRows(
                serial, answer, days: days, offsetMs: offsetMs, nowMs: nowMs, comparedAtMs: comparedAtMs ?? nowMs,
                allDays: allDays, forceWhole: forceWhole
            )
        }
    }

    /// The whole journal this attempt judged breaking, for `serial`: set immediately before the check that
    /// throws on it, cleared when the check returns. A forced settle reuses it: it is the journal that was
    /// counted, never a fresh read. A journal of another serial is no judged whole for this one.
    func judgedWholeJournal(for serial: String) -> ApexJournalAnswer<ApexBolusRecord>? {
        wholeLock.lock()
        defer { wholeLock.unlock() }
        guard let judged = judgedWhole, judged.serial == serial else { return nil }
        return judged.whole
    }

    private func cacheJudgedWhole(serial: String, _ whole: ApexJournalAnswer<ApexBolusRecord>) {
        wholeLock.lock()
        judgedWhole = (serial, whole)
        wholeLock.unlock()
    }

    private func clearJudgedWhole() {
        wholeLock.lock()
        judgedWhole = nil
        wholeLock.unlock()
    }

    /// The identity of a whole journal for the break count: FNV-1a 64 over `recordCount`, the entry count,
    /// each frame's byte count and every frame byte, so the same bytes partitioned differently differ.
    /// The daily statistics are not in it: they move at every heartbeat while the journal stands.
    static func wholeBreakHash(_ whole: ApexJournalAnswer<ApexBolusRecord>) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        func feed(_ byte: UInt8) {
            hash ^= UInt64(byte)
            hash &*= 0x0000_0100_0000_01b3
        }
        var count = UInt64(bitPattern: Int64(whole.recordCount))
        for _ in 0..<(64 / 8) {
            feed(UInt8(count & 0xFF))
            count >>= 8
        }
        var entryCount = UInt64(whole.entries.count)
        for _ in 0..<(64 / 8) {
            feed(UInt8(entryCount & 0xFF))
            entryCount >>= 8
        }
        for entry in whole.entries {
            var length = UInt32(entry.frame.raw.count)
            for _ in 0..<(32 / 8) {
                feed(UInt8(length & 0xFF))
                length >>= 8
            }
            for byte in entry.frame.raw { feed(byte) }
        }
        return String(hash, radix: 16)
    }

    /// Note one break of the reconciliation on the judged whole journal, outside the failed transaction:
    /// a count kept inside it would be rolled back with it. The same journal again adds one, a changed one
    /// starts over. Nil (`0`) when no whole journal was judged, or the store would not keep the count:
    /// such a break is never forced.
    func noteWholeBreak(serial: String) -> Int {
        guard let whole = judgedWholeJournal(for: serial) else { return 0 }
        let hash = Self.wholeBreakHash(whole)
        do {
            return try store.transaction {
                let stored = store.state(serial, Self.breakCountKey).flatMap(Int.init) ?? 0
                let count = store.state(serial, Self.breakHashKey) == hash ? stored + 1 : 1
                store.putState(serial, Self.breakHashKey, hash)
                store.putState(serial, Self.breakCountKey, String(count))
                return count
            }
        } catch {
            log.warn("Apex: the whole-journal break count could not be kept: \(error)")
            return 0
        }
    }

    /// Forget the break count: a reconciliation succeeded, or the journal is taken whole as new.
    func clearWholeBreaks(serial: String) {
        do {
            try store.transaction {
                store.putState(serial, Self.breakHashKey, nil)
                store.putState(serial, Self.breakCountKey, nil)
            }
        } catch {
            log.warn("Apex: the whole-journal break count could not be cleared: \(error)")
        }
    }

    private func settleRows(
        _ serial: String, _ answer: ApexJournalAnswer<ApexBolusRecord>, days: ApexJournalAnswer<ApexDailyRecord>,
        offsetMs: Int, nowMs: Int, comparedAtMs: Int, allDays: Bool, forceWhole: Bool
    ) throws -> Settled? {
        // A fresh attempt judges anew: no whole judged before it stands. The forced retry of the same
        // run does not clear: its judged whole is the cache it reuses.
        if !forceWhole { clearJudgedWhole() }
        let journal = BolusCells(store, serial)
        let account = BolusAccount(store, serial)
        let reservoir = reservoirUnits(serial)
        let anyMove = BolusGate(store, serial).bolusMovedSinceKept(days)
        let moved = anyMove.flatMap { usable($0, reservoir) ? $0 : nil }
        // Our bolus is held against the statistics: with none read, nothing is laid and the next heartbeat tries.
        if anyMove == nil && journal.readAtMs() != nil && !account.openActions().isEmpty {
            log.warn("Apex: a bolus of ours waits and no statistics came to hold it against: nothing is settled, the next heartbeat tries")
            return nil
        }
        func laid(_ read: ApexJournalAnswer<ApexBolusRecord>) -> BolusCells.Added? {
            journal.take(BolusCells.boluses(read), offsetMs: offsetMs, nowMs: nowMs)
        }
        var count = answer.recordCount
        let added: BolusCells.Added
        if let short = laid(answer) {
            added = short
        } else {
            // Forced on a judged whole: reuse the cache, read nothing again. Forced with none cached runs
            // the check as usual, on the whole just read.
            let whole: ApexJournalAnswer<ApexBolusRecord>
            var reusingJudged = false
            if forceWhole, let judged = judgedWholeJournal(for: serial) {
                whole = judged
                reusingJudged = true
            } else if let read = table.read(serial) {
                whole = read
            } else {
                return nil
            }
            count = whole.recordCount
            // More records came than one answer carries: the whole journal lays over the cells, and is reconciled as usual.
            if let long = laid(whole) {
                added = long
            } else {
                if table.emptyTooSoon(journal, whole, nowMs: nowMs) { return nil }
                if reusingJudged {
                    clearJudgedWhole()
                } else {
                    // Judged: cached immediately before the check, cleared when it returns, so only a
                    // whole this attempt saw breaking can be counted, see `noteWholeBreak`.
                    cacheJudgedWhole(serial: serial, whole)
                    try table.check(journal, whole, offsetMs: offsetMs)
                    clearJudgedWhole()
                }
                journal.countSeen(count)
                return table.settle(
                    serial, journal, whole, days: days, offsetMs: offsetMs, nowMs: nowMs, notBeforeMs: notBeforeMs(),
                    reservoir: reservoir, comparedAtMs: comparedAtMs, allDays: allDays, bound: { inBounds($0, reservoir) }
                )
            }
        }
        journal.countSeen(count)
        let keys = journal.keys()
        // Each record decoded once, with its suspicion: a record that does not decode stays, faulty, for
        // our bolus to take; the foreign rows below skip it. Sorting and the sums read this, not the frames.
        let decoded: [(record: JournalEntry, bolus: ApexBolusRecord?, suspicion: FaultyCell.Suspicion)] = added.records.map { record in
            let bolus = ApexBolusRecord.decode(record.frame)
            let suspicion = bolus.map {
                FaultyCell.suspicion($0, atMs: record.atMs, belowMs: added.previousTopAtMs, reservoir: reservoir, nowMs: nowMs)
            } ?? .faulty
            return (record, bolus, suspicion)
        }
        // Pairing takes the paired boluses out of the list: what stays has no record of its own.
        var open = account.openActions()
        let pairs = account.pair(added.records, open: &open)
        var rows: [Row] = []
        for (entry, action) in zip(decoded, pairs) {
            guard let action, let bolus = entry.bolus else { continue }
            // A bolus whose end we did not see whole, cancelled or with its frames lost, is not sure: its record may take the difference.
            let sure = action.completed && !action.cancelPressed
            rows.append(Row(
                account.row(bolus, action, key: keys[entry.record.seq], notBeforeMs: notBeforeMs()), sure ? .never : .oursUnsure,
                ceiling: action.amount, .sound, seq: entry.record.seq, faulty: false, actionId: action.id
            ))
        }
        let left = decoded.indices.filter { pairs[$0] == nil }.map { decoded[$0] }.sorted {
            $0.suspicion != $1.suspicion ? $0.suspicion > $1.suspicion : $0.record.seq < $1.record.seq
        }
        // Sound records that sum to the move are what the pump did: our bolus with no pair takes none of them.
        // When they do not sum, one of them is a faulty cell: our bolus may take it, the most faulty first.
        let soundUnits = rows.reduce(0.0) { $0 + $1.units } + left.filter { $0.suspicion == .sound }
            .reduce(0.0) { $0 + ($1.bolus?.totalDeliveredUnits ?? 0.0) }
        let soundSum = moved.map { abs(ApexProtocol.signedOnStep($0 - soundUnits)) < ApexProtocol.halfStep } ?? false
        let faulty = soundSum ? left.filter { $0.suspicion != .sound } : left
        for (index, action) in open.enumerated() {
            let entry = index < faulty.count ? faulty[index] : nil
            rows.append(ourRow(action, entry?.record, entry?.suspicion ?? .sound, keys, account))
        }
        let taken = Set(faulty.prefix(open.count).map { $0.record.seq })
        for entry in left where !taken.contains(entry.record.seq) {
            guard let bolus = entry.bolus else { continue }
            var row = account.foreignRow(entry.record, bolus, key: keys[entry.record.seq], notBeforeMs: notBeforeMs())
            if entry.suspicion != .sound {
                row.amountUnits = 0.0
                rows.append(Row(row, .foreignFaulty, ceiling: FaultyCell.noCeiling, entry.suspicion, seq: entry.record.seq, faulty: true))
            } else {
                rows.append(Row(row, .never, ceiling: FaultyCell.noCeiling, entry.suspicion, seq: entry.record.seq, faulty: false))
            }
        }
        var unplaced = 0.0
        if let moved {
            let gap = ApexProtocol.signedOnStep(moved - rows.reduce(0.0) { $0 + $1.units })
            if abs(gap) >= ApexProtocol.halfStep { unplaced = spread(rows, gap: gap, moved: moved) }
        }
        middleOfWindow(rows, added, endMs: comparedAtMs)
        let sharedOn = moved != nil && rows.contains { $0.faulty && $0.units >= ApexProtocol.halfStep }
        let ordered = rows.enumerated().sorted {
            let first = $0.element.seq ?? Int.max
            let second = $1.element.seq ?? Int.max
            return first != second ? first < second : $0.offset < $1.offset
        }.map { $0.element }
        let foreignFaulty = rows.filter { $0.priority == .foreignFaulty }
        let shared = foreignFaulty.first { $0.units >= ApexProtocol.halfStep }.flatMap {
            FaultyCell.sharedNotice(faultyCount: foreignFaulty.count, units: $0.units, atMs: $0.row.timestampMs)
        }
        let newestFirst = days.entries.map { $0.record }
        var writes: [HostWrite] = []
        var lines: [Settled.Line] = []
        for row in ordered {
            let out = write(row, sharedOn: sharedOn)
            writes += out
            let day = StatisticsDays.bolusOfDay(newestFirst, dayClockSeconds: StatisticsDays.dayOf(atMs: row.row.timestampMs, offsetMs: offsetMs))
            lines.append(Settled.Line(
                seq: row.seq, actionId: row.actionId, units: row.row.amountUnits, atMs: row.row.timestampMs, faulty: row.faulty,
                row: out.compactMap { $0.bolusRow }.first, settledAtMs: comparedAtMs, dayBolusUnits: day
            ))
        }
        if let shared { writes.append(.notice(shared)) }
        let line = abs(unplaced) < ApexProtocol.halfStep
            ? []
            : MismatchLine(store, serial).draw(fromMs: added.previousReadAtMs ?? comparedAtMs, atMs: comparedAtMs, units: unplaced, newestFirst: newestFirst)
        for write in writes { carrier.carry(inBounds(write, reservoir), serial: serial) }
        // A row the bound turned into a notice did not go to the app.
        journal.settled(lines.map { line in
            line.filled(inHost: line.row.map { !FaultyCell.aboveReservoir($0.amountUnits, reservoir) } ?? false)
        })
        journal.prune()
        return Settled(writes: writes, lines: lines, told: line)
    }

    /// Our bolus whose record did not pair. Its record may be a faulty cell, `record`; or there is none. A
    /// sound record is never ours here. The row starts from what we saw, see `FaultyCell.startUnits`, and the
    /// move of the statistics sets it, see `spread`: sound records that sum to the move leave it nothing.
    private func ourRow(
        _ action: Action, _ record: JournalEntry?, _ suspicion: FaultyCell.Suspicion, _ keys: [Int: Int], _ account: BolusAccount
    ) -> Row {
        let row = HostWrite.Bolus(
            pumpId: record.flatMap { keys[$0.seq] }, timestampMs: max(action.acceptedAtMs, notBeforeMs()),
            amountUnits: FaultyCell.startUnits(action, account), type: action.type, tempId: action.tempId, slowSpeed: action.slowSpeed
        )
        return Row(row, .oursFaulty, ceiling: action.amount, suspicion, seq: record?.seq, faulty: suspicion != .sound, actionId: action.id)
    }

    /// `gap` U, the move less the rows, given to the rows by priority, the most suspect first, see `FaultyCell.give`.
    /// Returns what none could take, U: the rows must sum to the move, else a line is drawn, see `MismatchLine`.
    private func spread(_ rows: [Row], gap: Double, moved: Double) -> Double {
        log.error("Apex: the bolus rows give \(moved - gap) U, the statistics moved \(moved) U: the difference goes to the rows")
        trace.event(.state, "bolus_records_off_move", ["rows": moved - gap, "moved": moved])
        let takers = rows.enumerated().filter { $0.element.priority != .never }.sorted { first, second in
            let a = first.element
            let b = second.element
            if a.priority != b.priority { return a.priority.rawValue < b.priority.rawValue }
            if a.suspicion != b.suspicion { return a.suspicion > b.suspicion }
            let aSeq = a.seq ?? Int.max
            let bSeq = b.seq ?? Int.max
            return aSeq != bSeq ? aSeq < bSeq : first.offset < second.offset
        }.map { $0.element }
        let was = takers.map { $0.units }
        var now = was
        let left = FaultyCell.give(&now, ceilings: takers.map { $0.ceiling }, rest: gap)
        for (index, taker) in takers.enumerated() {
            taker.row.amountUnits = now[index]
            // A record the move changed was faulty, and is told.
            if abs(now[index] - was[index]) < ApexProtocol.halfStep { continue }
            taker.faulty = true
            trace.event(.state, "bolus_by_move", ["id": taker.row.pumpId ?? taker.row.tempId, "was": was[index], "now": taker.units, "moved": moved])
        }
        if left == 0.0 { return 0.0 }
        log.error("Apex: the bolus rows do not sum to the move of the statistics, \(moved) U: \(left) U is left with no faulty record to take it, a line is drawn")
        trace.event(.state, "bolus_move_left", ["units": left, "moved": moved])
        return left
    }

    /// A faulty record of somebody else stands in the middle of the window its place in the journal gives, see `FaultyCell.middle`.
    private func middleOfWindow(_ rows: [Row], _ added: BolusCells.Added, endMs: Int) {
        var known: [(seq: Int, atMs: Int)] = []
        for row in rows where !row.faulty {
            if let seq = row.seq { known.append((seq, row.row.timestampMs)) }
        }
        // The rows are not in number order: by number, the latest moment below each place and the
        // earliest above it are read off once, instead of scanning the known rows per faulty row.
        known.sort { $0.seq < $1.seq }
        var belowMax: [Int] = []
        belowMax.reserveCapacity(known.count)
        var latest: Int?
        for place in known {
            let current = latest.map { max($0, place.atMs) } ?? place.atMs
            latest = current
            belowMax.append(current)
        }
        var aboveMin: [Int] = Array(repeating: 0, count: known.count)
        var earliest: Int?
        for index in known.indices.reversed() {
            let current = earliest.map { min($0, known[index].atMs) } ?? known[index].atMs
            earliest = current
            aboveMin[index] = current
        }
        let lastReadMs = added.previousReadAtMs ?? endMs
        // In number order the two places only move forward: each settles by the prefix and suffix
        // already read off, with the last read and the end of the window as its outer bounds.
        let faultyRows = rows
            .filter { $0.priority == .foreignFaulty && $0.seq != nil }
            .sorted { ($0.seq ?? Int.max) < ($1.seq ?? Int.max) }
        var below = 0
        var above = 0
        for row in faultyRows {
            guard let seq = row.seq else { continue }
            while below < known.count && known[below].seq < seq { below += 1 }
            while above < known.count && known[above].seq <= seq { above += 1 }
            let fromMs = max(below > 0 ? belowMax[below - 1] : lastReadMs, lastReadMs)
            let toMs = min(above < known.count ? aboveMin[above] : endMs, endMs)
            row.row.timestampMs = max(notBeforeMs(), FaultyCell.middle(fromMs: fromMs, toMs: toMs))
        }
    }

    /// The row and its notice, see `FaultyCell.notice`: a row of somebody else with nothing is not written.
    private func write(_ row: Row, sharedOn: Bool) -> [HostWrite] {
        var out: [HostWrite] = []
        if row.units >= ApexProtocol.halfStep || row.row.tempId != nil { out.append(.bolus(row.row)) }
        if let notice = FaultyCell.notice(
            faulty: row.faulty, ours: row.actionId != nil, hasRecord: row.seq != nil, units: row.units,
            atMs: row.row.timestampMs, sharedOn: sharedOn
        ) {
            out.append(.notice(notice))
        }
        return out
    }

    /// A bolus row above the reservoir is not written: a notice takes its place.
    private func inBounds(_ write: HostWrite, _ reservoir: Double?) -> HostWrite {
        guard let row = write.bolusRow, FaultyCell.aboveReservoir(row.amountUnits, reservoir) else { return write }
        log.error("Apex: bolus row \(row.pumpId ?? row.tempId ?? 0) of \(row.amountUnits) U is more than the reservoir held, \(reservoir ?? 0.0) U: not written")
        trace.event(.state, "bolus_row_out_of_bounds", ["id": row.pumpId ?? row.tempId, "units": row.amountUnits, "reservoir": reservoir])
        return .notice(HostWrite.Notice(.implausibleRow, units: row.amountUnits, atMs: row.timestampMs))
    }

    /// A move above the reservoir is not used: the rows stand as the records say.
    private func usable(_ moved: Double, _ reservoir: Double?) -> Bool {
        if !FaultyCell.aboveReservoir(moved, reservoir) { return true }
        trace.event(.state, "bolus_days_out_of_bounds", ["moved": moved, "reservoir": reservoir])
        return false
    }

    /// The reservoir bound, U: the larger of the last reconciliation and the newest status read; nil before the first status.
    private func reservoirUnits(_ serial: String) -> Double? {
        let kept = TbrReconciliation.lastOf(store, serial)?.status.reservoirUnits
        return [kept, reservoirNow()].compactMap { $0 }.max()
    }

    /// The moment the host app registered this pump: the app refuses a row dated before it.
    private func notBeforeMs() -> Int {
        preferences.pumpRegisteredAtMs
    }
}
