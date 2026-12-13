import Foundation

/// The store in memory: the contract of `ApexStore`, nothing else. The tests of the account use it,
/// and a store on disk can keep its `Contents` as one file.
public final class MemoryStore: ApexStore {

    /// Everything the store keeps, as one value: a copy of it is the store at one moment.
    public struct Contents: Equatable, Codable {

        /// The schema this contents was written with; a build reads only what it knows.
        static let currentVersion = 1

        public var version = 1
        public var snapshots: [String: [String: Snapshot]] = [:]
        public var cells: [String: [BolusCell]] = [:]
        public var nextCellId = 1
        public var clocks: [String: ClockOffset] = [:]
        public var clockLogs: [String: [ClockLogEntry]] = [:]
        public var states: [String: [String: String]] = [:]

        public init() {}

        private enum CodingKeys: String, CodingKey {
            case version, snapshots, cells, nextCellId, clocks, clockLogs, states
        }

        /// Contents saved before `version` existed read as version 1, and a field saved with a
        /// field missing reads it with the default fresh contents has. Contents written by any
        /// other version — newer, or zero/negative — are refused: this build reads only what it knows.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
            guard version == Self.currentVersion else {
                throw DecodingError.dataCorruptedError(
                    forKey: .version, in: c,
                    debugDescription: "contents version \(version) is not \(Self.currentVersion)"
                )
            }
            snapshots = try c.decodeIfPresent([String: [String: Snapshot]].self, forKey: .snapshots) ?? [:]
            cells = try c.decodeIfPresent([String: [BolusCell]].self, forKey: .cells) ?? [:]
            nextCellId = try c.decodeIfPresent(Int.self, forKey: .nextCellId) ?? 1
            clocks = try c.decodeIfPresent([String: ClockOffset].self, forKey: .clocks) ?? [:]
            clockLogs = try c.decodeIfPresent([String: [ClockLogEntry]].self, forKey: .clockLogs) ?? [:]
            states = try c.decodeIfPresent([String: [String: String]].self, forKey: .states) ?? [:]
        }
    }

    private let lock = NSRecursiveLock()
    private var contents: Contents
    private var broken: CodeFaultError?

    /// Serial numbers let go for good until they are paired again: writes for one of them are
    /// dropped, so a tick already under way cannot bring a forgotten pump back. In memory only:
    /// a relaunch starts with no forgetting and whatever the file holds.
    private var forgotten: Set<String> = []

    /// Called with the new contents after a change is kept: at the end of a transaction that ran to its
    /// end, and after every change made outside one. A store on disk writes them here.
    public var onKept: ((Contents) -> Void)?

    /// How many transactions are under way, one inside the other.
    private var depth = 0

    /// A change was made: outside a transaction it is kept at once.
    private func changed() {
        if depth == 0 { onKept?(contents) }
    }

    public init(_ contents: Contents = Contents()) {
        self.contents = contents
        // A contents kept with a lagging counter would hand out an id a kept cell already has:
        // never issue an id at or below the highest one kept.
        let highest = self.contents.cells.values.flatMap { $0 }.map(\.id).max() ?? 0
        self.contents.nextCellId = max(self.contents.nextCellId, highest + 1)
        // Cells are kept in the order they were made: what was kept out of order is sorted once here,
        // so a read returns the stored order and `putCell` only has to keep it.
        self.contents.cells = self.contents.cells.mapValues { $0.sorted { $0.id < $1.id } }
    }

    /// What the store holds now.
    public var current: Contents {
        lock.lock()
        defer { lock.unlock() }
        return contents
    }

    /// A rule of the store that was broken outside a transaction, as two cells for one record; nil when none was.
    public var violation: CodeFaultError? {
        lock.lock()
        defer { lock.unlock() }
        return broken
    }

    /// A copy of everything is kept; a block that throws, or that broke a rule of the store, puts the copy back.
    public func transaction<T>(_ block: () throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        let kept = contents
        let forgottenBefore = forgotten
        let brokenBefore = broken
        broken = nil
        depth += 1
        defer { depth -= 1 }
        do {
            let result = try block()
            if let fault = broken {
                contents = kept
                forgotten = forgottenBefore
                broken = brokenBefore
                throw fault
            }
            broken = brokenBefore
            // The outermost transaction keeps the change; one inside another leaves it to that one.
            if depth == 1 { onKept?(contents) }
            return result
        } catch {
            contents = kept
            forgotten = forgottenBefore
            broken = brokenBefore
            throw error
        }
    }

    public func snapshot(_ serial: String, _ kind: SnapshotKind) -> Snapshot? {
        lock.lock()
        defer { lock.unlock() }
        return contents.snapshots[serial]?[kind.rawValue]
    }

    public func saveSnapshot(_ serial: String, _ kind: SnapshotKind, _ snapshot: Snapshot) {
        lock.lock()
        defer { lock.unlock() }
        guard !forgotten.contains(serial) else { return }
        contents.snapshots[serial, default: [:]][kind.rawValue] = snapshot
        changed()
    }

    public func cells(_ serial: String) -> [BolusCell] {
        lock.lock()
        defer { lock.unlock() }
        return contents.cells[serial] ?? []
    }

    @discardableResult
    public func putCell(_ serial: String, _ cell: BolusCell) -> BolusCell {
        putCell(serial, cell, persist: true)
    }

    @discardableResult
    public func putCellVolatile(_ serial: String, _ cell: BolusCell) -> BolusCell {
        putCell(serial, cell, persist: false)
    }

    /// The one put both verbs share: with `persist` false the change is not kept outside a
    /// transaction, while a transaction still keeps or rolls it back with the rest.
    @discardableResult
    private func putCell(_ serial: String, _ cell: BolusCell, persist: Bool) -> BolusCell {
        lock.lock()
        defer { lock.unlock() }
        var stored = cell
        // A forgotten pump takes no cells back: the cell comes back as passed, with the id it
        // would have been given, and nothing of it is kept.
        if forgotten.contains(serial) {
            if stored.id == 0 {
                stored.id = contents.nextCellId
                stored.action?.id = stored.id
            }
            return stored
        }
        if cell.id == 0 {
            let id = contents.nextCellId
            stored.id = id
            stored.action?.id = id
        }
        var list = contents.cells[serial] ?? []
        // One cell per record number: a second one is an error of the driver, and nothing of it is kept.
        if let seq = stored.seq, list.contains(where: { $0.seq == seq && $0.id != stored.id }) {
            broken = CodeFaultError("two cells for record \(seq)")
            return stored
        }
        // A sequenced cell is only ever updated by its own record's follow-ups, which carry the
        // seq: putting a different (or no) seq under its id would silently replace its record.
        if let existing = list.first(where: { $0.id == stored.id }),
           let existingSeq = existing.seq,
           stored.seq != existing.seq {
            broken = CodeFaultError("cell \(stored.id) would overwrite record \(existingSeq) with \(String(describing: stored.seq))")
            return stored
        }
        if cell.id == 0 { contents.nextCellId += 1 }
        list.removeAll { $0.id == stored.id }
        // In id order: an update goes back where its id stands, a new cell at its sorted place.
        let at = list.firstIndex { $0.id > stored.id } ?? list.endIndex
        list.insert(stored, at: at)
        contents.cells[serial] = list
        if persist { changed() }
        return stored
    }

    public func dropCells(_ serial: String, _ ids: [Int]) {
        lock.lock()
        defer { lock.unlock() }
        contents.cells[serial]?.removeAll { ids.contains($0.id) }
        changed()
    }

    public func clock(_ serial: String) -> ClockOffset? {
        lock.lock()
        defer { lock.unlock() }
        return contents.clocks[serial]
    }

    public func saveClock(_ serial: String, _ offset: ClockOffset, bolusCount: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard !forgotten.contains(serial) else { return }
        contents.clockLogs[serial, default: []].append(ClockLogEntry(
            writtenAtMs: offset.writtenAtMs, oldOffsetMs: contents.clocks[serial]?.offsetMs, newOffsetMs: offset.offsetMs,
            reason: offset.reason, bolusCount: bolusCount
        ))
        contents.clocks[serial] = offset
        changed()
    }

    public func clockLog(_ serial: String) -> [ClockLogEntry] {
        lock.lock()
        defer { lock.unlock() }
        return contents.clockLogs[serial] ?? []
    }

    public func pruneClockLog(_ serial: String, olderThanMs: Int) {
        lock.lock()
        defer { lock.unlock() }
        contents.clockLogs[serial]?.removeAll { $0.writtenAtMs < olderThanMs }
        changed()
    }

    public func dropClockLogAbove(_ serial: String, bolusCount: Int) -> Int {
        lock.lock()
        defer { lock.unlock() }
        guard let log = contents.clockLogs[serial] else { return 0 }
        let left = log.filter { $0.bolusCount <= bolusCount }
        contents.clockLogs[serial] = left
        changed()
        return log.count - left.count
    }

    public func state(_ serial: String, _ key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return contents.states[serial]?[key]
    }

    public func putState(_ serial: String, _ key: String, _ value: String?) {
        lock.lock()
        defer { lock.unlock() }
        guard !forgotten.contains(serial) else { return }
        contents.states[serial, default: [:]][key] = value
        changed()
    }

    public func forgetPump(_ serial: String) {
        lock.lock()
        defer { lock.unlock() }
        purge(serial)
        forgotten.insert(serial)
        changed()
    }

    public func activatePump(_ serial: String) {
        lock.lock()
        defer { lock.unlock() }
        forgotten.remove(serial)
        purge(serial)
        changed()
    }

    /// Drop everything kept for this pump from the contents. Must run under `lock`.
    private func purge(_ serial: String) {
        contents.snapshots[serial] = nil
        contents.cells[serial] = nil
        contents.clocks[serial] = nil
        contents.clockLogs[serial] = nil
        contents.states[serial] = nil
    }
}
