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
        let quarantined = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasPrefix("store-corrupt-") && $0.hasSuffix(".json") }
        XCTAssertEqual(quarantined.count, 1)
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

    func testALegacyFileWithoutVersionDecodesWithDefaults() throws {
        let folder = try makeTemporaryFolder()
        let legacy = #"{"snapshots":{},"cells":{"12345678":[{"id":3,"seq":11,"units":1.25,"atMs":100,"faulty":false,"inHost":true}]}}"#
        try Data(legacy.utf8).write(to: folder.appendingPathComponent("store.json"))

        let store = ApexStoreFile.open(TestLog(), folder: folder)

        XCTAssertEqual(store.current.version, 1)
        XCTAssertEqual(store.cells("12345678").first?.seq, 11)
        // No counter was saved (reads as 1), but the kept cell has id 3: loading reconciles
        // the next id above it, so id 3 is never handed out again.
        XCTAssertEqual(store.current.nextCellId, 4)
    }

    func testAFutureVersionFileIsQuarantinedNotEmptied() throws {
        let folder = try makeTemporaryFolder()
        let file = folder.appendingPathComponent("store.json")
        try Data(#"{"version":2,"cells":{"12345678":[]}}"#.utf8).write(to: file)

        let store = ApexStoreFile.open(TestLog(), folder: folder)

        XCTAssertEqual(store.current, MemoryStore.Contents())
        XCTAssertTrue(
            (try FileManager.default.contentsOfDirectory(atPath: folder.path))
                .contains { $0.hasPrefix("store-corrupt-") && $0.hasSuffix(".json") }
        )
    }

    func testAVersionZeroFileIsQuarantinedNotEmptied() throws {
        let folder = try makeTemporaryFolder()
        let file = folder.appendingPathComponent("store.json")
        try Data(#"{"version":0,"cells":{"12345678":[]}}"#.utf8).write(to: file)

        let store = ApexStoreFile.open(TestLog(), folder: folder)

        XCTAssertEqual(store.current, MemoryStore.Contents())
        XCTAssertTrue(
            (try FileManager.default.contentsOfDirectory(atPath: folder.path))
                .contains { $0.hasPrefix("store-corrupt-") && $0.hasSuffix(".json") }
        )
    }

    func testSuccessiveCorruptFilesKeepSeparateQuarantines() throws {
        let folder = try makeTemporaryFolder()
        for _ in 0..<2 {
            try Data("not json".utf8).write(to: folder.appendingPathComponent("store.json"))
            _ = ApexStoreFile.open(TestLog(), folder: folder)
        }

        let quarantined = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasPrefix("store-corrupt-") }
        XCTAssertEqual(quarantined.count, 2)
    }

    func testAWrittenFileCarriesTheVersion() throws {
        let folder = try makeTemporaryFolder()
        let queue = DispatchQueue(label: "ApexKitTests.store.version")
        let store = ApexStoreFile.open(TestLog(), folder: folder, writeQueue: queue)
        store.putState("12345678", "k", "v")
        queue.sync {}

        let data = try Data(contentsOf: folder.appendingPathComponent("store.json"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["version"] as? Int, 1)
    }

    func testANaNCellStillPersistsSanitized() throws {
        let folder = try makeTemporaryFolder()
        let queue = DispatchQueue(label: "ApexKitTests.store.nan")
        let store = ApexStoreFile.open(TestLog(), folder: folder, writeQueue: queue)
        var action = Action(acceptedAtMs: 10, amount: .nan, type: "NORMAL", journalTopSeq: 0, seenUnits: .infinity)
        action.id = 5
        store.putCell("12345678", BolusCell(id: 5, seq: 11, action: action, units: .nan, dayBolusUnits: .infinity))
        queue.sync {}

        // The write landed (sanitized), and the in-memory values are untouched.
        let data = try Data(contentsOf: folder.appendingPathComponent("store.json"))
        let persisted = try JSONDecoder().decode(MemoryStore.Contents.self, from: data)
        let cell = try XCTUnwrap(persisted.cells["12345678"]?.first)
        XCTAssertNil(cell.units)
        XCTAssertNil(cell.dayBolusUnits)
        XCTAssertEqual(cell.action?.amount, 0)
        XCTAssertNil(cell.action?.seenUnits)
        XCTAssertEqual(store.cells("12345678").first?.units?.isNaN, true)
    }

    func testRawStateFallsBackToTheLastGoodBlob() {
        let settings = ApexManagerSettings(ApexManagerState())
        settings.update { $0.serialNumber = "12345678" }
        let good = settings.rawState
        XCTAssertNotEqual(good["state"] as? String, #"{"schemaVersion":1}"#)

        // Every double in the manager state is already sanitized, so no value can make the real
        // encoder throw; force the failure through the internal seam instead.
        settings.stateEncoder = { _ in
            throw EncodingError.invalidValue(
                "state", EncodingError.Context(codingPath: [], debugDescription: "forced encode failure")
            )
        }
        XCTAssertEqual(settings.rawState["state"] as? String, good["state"] as? String)
    }

    func testRawStateBeforeTheFirstSuccessFallsBackToTheStub() {
        let settings = ApexManagerSettings(ApexManagerState())
        settings.stateEncoder = { _ in
            throw EncodingError.invalidValue(
                "state", EncodingError.Context(codingPath: [], debugDescription: "forced encode failure")
            )
        }
        XCTAssertEqual(settings.rawState["state"] as? String, #"{"schemaVersion":1}"#)
    }
}
