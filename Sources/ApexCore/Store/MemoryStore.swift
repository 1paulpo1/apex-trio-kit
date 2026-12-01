import Foundation

/// The store in memory: the contract of `ApexStore`, nothing else. The tests of the account use it,
/// and a store on disk can keep its `Contents` as one file.
public final class MemoryStore: ApexStore {

    /// Everything the store keeps, as one value: a copy of it is the store at one moment.
    public struct Contents: Equatable, Codable {

        public var snapshots: [String: [String: Snapshot]] = [:]
        public var cells: [String: [BolusCell]] = [:]
        public var nextCellId = 1
        public var clocks: [String: ClockOffset] = [:]
        public var clockLogs: [String: [ClockLogEntry]] = [:]
        public var states: [String: [String: String]] = [:]

        public init() {}
    }

    private let lock = NSRecursiveLock()
    private var contents: Contents
    private var broken: CodeFaultError?

    /// Called after everything a transaction stored is kept, with the new contents: a store on disk writes them here.
    public var onKept: ((Contents) -> Void)?

    public init(_ contents: Contents = Contents()) {
        self.contents = contents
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
        let brokenBefore = broken
        broken = nil
        do {
            let result = try block()
            if let fault = broken {
                contents = kept
                broken = brokenBefore
                throw fault
            }
            broken = brokenBefore
            onKept?(contents)
            return result
        } catch {
            contents = kept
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
        contents.snapshots[serial, default: [:]][kind.rawValue] = snapshot
    }

    public func cells(_ serial: String) -> [BolusCell] {
        lock.lock()
        defer { lock.unlock() }
        return (contents.cells[serial] ?? []).sorted { $0.id < $1.id }
    }

    @discardableResult
    public func putCell(_ serial: String, _ cell: BolusCell) -> BolusCell {
        lock.lock()
        defer { lock.unlock() }
        var stored = cell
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
        if cell.id == 0 { contents.nextCellId += 1 }
        list.removeAll { $0.id == stored.id }
        list.append(stored)
        contents.cells[serial] = list
        return stored
    }

    public func dropCells(_ serial: String, _ ids: [Int]) {
        lock.lock()
        defer { lock.unlock() }
        contents.cells[serial]?.removeAll { ids.contains($0.id) }
    }

    public func clock(_ serial: String) -> ClockOffset? {
        lock.lock()
        defer { lock.unlock() }
        return contents.clocks[serial]
    }

    public func saveClock(_ serial: String, _ offset: ClockOffset, bolusCount: Int) {
        lock.lock()
        defer { lock.unlock() }
        contents.clockLogs[serial, default: []].append(ClockLogEntry(
            writtenAtMs: offset.writtenAtMs, oldOffsetMs: contents.clocks[serial]?.offsetMs, newOffsetMs: offset.offsetMs,
            reason: offset.reason, bolusCount: bolusCount
        ))
        contents.clocks[serial] = offset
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
    }

    public func dropClockLogAbove(_ serial: String, bolusCount: Int) -> Int {
        lock.lock()
        defer { lock.unlock() }
        guard let log = contents.clockLogs[serial] else { return 0 }
        let left = log.filter { $0.bolusCount <= bolusCount }
        contents.clockLogs[serial] = left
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
        contents.states[serial, default: [:]][key] = value
    }

    public func forgetPump(_ serial: String) {
        lock.lock()
        defer { lock.unlock() }
        contents.snapshots[serial] = nil
        contents.cells[serial] = nil
        contents.clocks[serial] = nil
        contents.clockLogs[serial] = nil
        contents.states[serial] = nil
    }
}
