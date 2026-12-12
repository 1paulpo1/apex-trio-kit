import ApexCore
import XCTest
@testable import ApexKit

final class ApexStoreFileTests: XCTestCase {

    func testAMissingFileStartsAnEmptyStore() throws {
        let folder = try makeTemporaryFolder()
        let store = ApexStoreFile.open(TestLog(), folder: folder)
        XCTAssertEqual(store.current, MemoryStore.Contents())
    }

    func testAValidFileLoadsItsContents() throws {
        let folder = try makeTemporaryFolder()
        var contents = MemoryStore.Contents()
        contents.nextCellId = 7
        var cell = BolusCell(id: 3, seq: 11, units: 1.25, atMs: 100, inHost: true)
        cell.settledAtMs = 200
        contents.cells["12345678"] = [cell]
        contents.snapshots["12345678"] = [
            "STATUS": Snapshot(frames: [[0xAA, 0x08]], readAtMs: 99)
        ]
        let data = try JSONEncoder().encode(contents)
        try data.write(to: folder.appendingPathComponent("store.json"))

        let store = ApexStoreFile.open(TestLog(), folder: folder)
        XCTAssertEqual(store.current, contents)
        XCTAssertEqual(store.cells("12345678"), [cell])
    }

    func testACorruptFileIsMovedAsideAndDoesNotBlockStartup() throws {
        let folder = try makeTemporaryFolder()
        let file = folder.appendingPathComponent("store.json")
        try Data("this is not JSON".utf8).write(to: file)
        let log = TestLog()

        let store = ApexStoreFile.open(log, folder: folder)

        XCTAssertEqual(store.current, MemoryStore.Contents())
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("store-corrupt.json").path))
        XCTAssertTrue(log.lines.contains { $0.contains("store on disk cannot be read") })
    }

    func testAWriteIsFlushedToTheInjectedQueue() throws {
        let folder = try makeTemporaryFolder()
        let queue = DispatchQueue(label: "ApexKitTests.store")
        let store = ApexStoreFile.open(TestLog(), folder: folder, writeQueue: queue)
        store.saveSnapshot("12345678", .status, Snapshot(frames: [[0xAA]], readAtMs: 1))
        queue.sync {}

        let data = try Data(contentsOf: folder.appendingPathComponent("store.json"))
        let contents = try JSONDecoder().decode(MemoryStore.Contents.self, from: data)
        XCTAssertEqual(contents.snapshots["12345678"]?["STATUS"]?.readAtMs, 1)
        XCTAssertEqual(contents.snapshots["12345678"]?["STATUS"]?.frames, [[0xAA]])
    }
}
