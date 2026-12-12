import ApexCore
import Foundation
import os

/// The driver's store on disk: the store in memory, written to one file after every kept change.
enum ApexStoreFile {

    static let fileName = "store.json"
    static let quarantineName = "store-corrupt.json"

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
    /// A corrupt file is moved to `store-corrupt.json` first.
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
                log.error(
                    "Apex: the driver's store on disk cannot be read (\(error.localizedDescription)), "
                        + "moved to \(quarantineName)"
                )
                _ = quarantine(file, log: log)
                contents = MemoryStore.Contents()
            }
        }
        let store = MemoryStore(contents)
        guard let file else { return store }
        let queue = writeQueue ?? DispatchQueue(label: "apex.kit.store")
        store.onKept = { kept in
            queue.async {
                let data: Data
                do {
                    data = try JSONEncoder().encode(kept)
                } catch {
                    log.error("Apex: the driver's store was not encoded, \(error.localizedDescription)")
                    return
                }
                do {
                    try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                    if let folder { ApexStoreFile.excludeFromBackup(folder, log: log) }
                } catch {
                    log.error("Apex: the driver's store was not written to disk, \(error.localizedDescription)")
                }
            }
        }
        return store
    }

    /// Move a file aside, replacing an older quarantine copy. Returns the new URL, or nil when the
    /// move failed (the caller still starts empty).
    static func quarantine(_ file: URL, log: ApexLog) -> URL? {
        let target = file.deletingLastPathComponent().appendingPathComponent(quarantineName)
        do {
            if FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.removeItem(at: target)
            }
            try FileManager.default.moveItem(at: file, to: target)
            excludeFromBackup(target, log: log)
            return target
        } catch {
            log.error("Apex: the driver's store was not moved to \(quarantineName), \(error.localizedDescription)")
            return nil
        }
    }
}
