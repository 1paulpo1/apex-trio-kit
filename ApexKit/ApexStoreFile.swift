import ApexCore
import Foundation
import os

/// The driver's store on disk: the store in memory, written to one file after every kept change.
enum ApexStoreFile {

    static let fileName = "store.json"

    private static let logger = os.Logger(subsystem: "apex.kit", category: "store")
    private static let failureLock = NSLock()
    private static var failureLogged = false

    /// Exclude a folder or file from backup, best-effort: a failure is logged once, by the given
    /// log when there is one and by the system log otherwise.
    private static func excludeFromBackup(_ url: URL, log: ApexLog? = nil) {
        var url = url
        do {
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
        } catch {
            failureLock.lock()
            let alreadyLogged = failureLogged
            failureLogged = true
            failureLock.unlock()
            guard !alreadyLogged else { return }
            let message = "Apex: the driver's store was not excluded from backup, \(error.localizedDescription)"
            if let log {
                log.error(message)
            } else {
                logger.error("\(message, privacy: .public)")
            }
        }
    }

    /// The Application Support/ApexKit folder, created on demand.
    static func defaultFolder() -> URL? {
        guard let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let kit = folder.appendingPathComponent("ApexKit", isDirectory: true)
        try? FileManager.default.createDirectory(at: kit, withIntermediateDirectories: true)
        excludeFromBackup(kit)
        return kit
    }

    /// The store with what the file holds; an empty one when there is no file yet or it cannot be read.
    /// A corrupt file is moved aside to a timestamped `store-corrupt-<milliseconds>.json` first.
    static func open(
        _ log: ApexLog,
        folder: URL? = nil,
        writeQueue: DispatchQueue? = nil
    ) -> MemoryStore {
        let folder = folder ?? defaultFolder()
        let file = folder?.appendingPathComponent(fileName)
        var contents = MemoryStore.Contents()
        if let file, FileManager.default.fileExists(atPath: file.path) {
            do {
                let data = try Data(contentsOf: file)
                contents = try JSONDecoder().decode(MemoryStore.Contents.self, from: data)
            } catch {
                if let target = quarantine(file, log: log) {
                    log.error(
                        "Apex: the driver's store on disk cannot be read (\(error.localizedDescription)), "
                            + "moved aside to \(target.path)"
                    )
                } else {
                    log.error(
                        "Apex: the driver's store on disk cannot be read (\(error.localizedDescription)), "
                            + "and could not be moved aside"
                    )
                }
                contents = MemoryStore.Contents()
            }
        }
        let store = MemoryStore(contents)
        guard let file else { return store }
        let queue = writeQueue ?? DispatchQueue(label: "apex.kit.store")
        store.onKept = { kept in
            queue.async {
                let data: Data
                var encodeFailure: Error?
                do {
                    data = try JSONEncoder().encode(kept)
                } catch let firstError {
                    do {
                        data = try JSONEncoder().encode(ApexStoreFile.sanitized(kept))
                        encodeFailure = firstError
                    } catch let secondError {
                        log.error(
                            "Apex: the driver's store was not encoded, \(firstError.localizedDescription); "
                                + "sanitized copy also failed, \(secondError.localizedDescription)"
                        )
                        return
                    }
                }
                do {
                    try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                    if let encodeFailure {
                        log.error(
                            "Apex: the driver's store was not encoded, \(encodeFailure.localizedDescription); "
                                + "sanitized copy written"
                        )
                    }
                    if let folder { ApexStoreFile.excludeFromBackup(folder, log: log) }
                } catch {
                    log.error("Apex: the driver's store was not written to disk, \(error.localizedDescription)")
                }
            }
        }
        return store
    }

    /// A copy of the contents with every non-finite double replaced, for the retry when the store
    /// itself will not encode: a cell's `units` and `dayBolusUnits` become nil, its action's
    /// `amount` becomes 0 and its `seenUnits` becomes nil. Snapshots, clock offsets and logs, and
    /// state notes hold no doubles, so cells are the only walk needed. Encode path only: the
    /// in-memory contents are never touched.
    static func sanitized(_ contents: MemoryStore.Contents) -> MemoryStore.Contents {
        var copy = contents
        copy.cells = contents.cells.mapValues { cells in
            cells.map { cell in
                var cell = cell
                if let units = cell.units, !units.isFinite { cell.units = nil }
                if let dayBolusUnits = cell.dayBolusUnits, !dayBolusUnits.isFinite {
                    cell.dayBolusUnits = nil
                }
                if var action = cell.action {
                    if !action.amount.isFinite { action.amount = 0 }
                    if let seenUnits = action.seenUnits, !seenUnits.isFinite { action.seenUnits = nil }
                    cell.action = action
                }
                return cell
            }
        }
        return copy
    }

    /// Move a file aside under a timestamped name, so each quarantine keeps its own copy. Returns
    /// the new URL, or nil when the move failed (the caller still starts empty).
    static func quarantine(_ file: URL, log: ApexLog) -> URL? {
        var milliseconds = Int64(Date().timeIntervalSince1970 * 1000)
        var name = "store-corrupt-\(milliseconds).json"
        var target = file.deletingLastPathComponent().appendingPathComponent(name)
        // Two corruptions inside one millisecond would share a name and the second move would
        // fail against the first copy; step forward until the name is free.
        while FileManager.default.fileExists(atPath: target.path) {
            milliseconds += 1
            name = "store-corrupt-\(milliseconds).json"
            target = file.deletingLastPathComponent().appendingPathComponent(name)
        }
        do {
            try FileManager.default.moveItem(at: file, to: target)
            excludeFromBackup(target, log: log)
            return target
        } catch {
            log.error("Apex: the driver's store was not moved to \(name), \(error.localizedDescription)")
            return nil
        }
    }
}
