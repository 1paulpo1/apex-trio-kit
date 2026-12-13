import XCTest
@testable import ApexCore

private struct Stopped: Error {}

final class MemoryStoreForgetTests: XCTestCase {

    func testWritesAfterForgetDoNotResurrectThePump() {
        let store = MemoryStore()
        store.putState("12345678", "k", "v")
        XCTAssertEqual(store.state("12345678", "k"), "v")

        store.forgetPump("12345678")

        store.putState("12345678", "k", "back")
        store.saveClock("12345678", ClockOffset(offsetMs: 2, writtenAtMs: 1, reason: "test"), bolusCount: 0)
        _ = store.putCell("12345678", BolusCell(seq: 7))
        XCTAssertNil(store.state("12345678", "k"))
        XCTAssertNil(store.clock("12345678"))
        XCTAssertTrue(store.cells("12345678").isEmpty)
        XCTAssertNil(store.current.cells["12345678"])
        XCTAssertNil(store.current.states["12345678"])
    }

    func testActivationPurgesAndLetsTheSerialLiveAgain() {
        let store = MemoryStore()
        store.putState("12345678", "k", "v")
        store.forgetPump("12345678")

        store.activatePump("12345678")
        store.putState("12345678", "k", "new")

        XCTAssertEqual(store.state("12345678", "k"), "new")
        XCTAssertTrue(store.cells("12345678").isEmpty)
    }

    func testASnapshotSavedAfterForgetIsDropped() {
        let store = MemoryStore()
        store.putState("12345678", "k", "v")
        store.forgetPump("12345678")

        store.saveSnapshot("12345678", .status, Snapshot(frames: [[1]], readAtMs: 1))

        XCTAssertNil(store.snapshot("12345678", .status))
    }

    func testActivationOfANeverForgottenSerialPurgesItsContents() {
        let store = MemoryStore()
        store.putState("12345678", "k", "v")
        store.putCell("12345678", BolusCell(seq: 3))

        store.activatePump("12345678")

        XCTAssertNil(store.state("12345678", "k"))
        XCTAssertTrue(store.cells("12345678").isEmpty)
    }

    func testAPeekedCellIdForAForgottenPumpIsReusedByTheNextWrite() {
        let store = MemoryStore()
        store.forgetPump("12345678")
        let peeked = store.current.nextCellId

        let returned = store.putCell("12345678", BolusCell(seq: 7))

        XCTAssertEqual(returned.id, peeked)
        XCTAssertTrue(store.cells("12345678").isEmpty)

        let next = store.putCell("87654321", BolusCell(seq: 1))

        XCTAssertEqual(next.id, peeked)
        XCTAssertTrue(store.cells("12345678").isEmpty)
        XCTAssertEqual(store.cells("87654321").map(\.id), [peeked])
    }

    func testVolatilePutAfterForgetReturnsThePeekedIdStoresNothingAndFiresNoOnKept() {
        let store = MemoryStore()
        store.forgetPump("12345678")
        var keptCount = 0
        store.onKept = { _ in keptCount += 1 }
        let peeked = store.current.nextCellId

        let returned = store.putCellVolatile("12345678", BolusCell(seq: 7))

        XCTAssertEqual(returned.id, peeked)
        XCTAssertTrue(store.cells("12345678").isEmpty)
        XCTAssertEqual(keptCount, 0)

        let next = store.putCell("87654321", BolusCell(seq: 1))
        XCTAssertEqual(next.id, peeked)
    }

    func testAThrowingTransactionRestoresContentsAndTheForgottenSet() {
        let store = MemoryStore()
        // A serial forgotten before the transaction stays forgotten when a transaction that
        // activated it on the same thread then throws: contents restored, tombstone restored.
        store.putState("12345678", "k", "v")
        store.forgetPump("12345678")

        XCTAssertThrowsError(try store.transaction {
            store.activatePump("12345678")
            store.putState("12345678", "k2", "inside")
            throw Stopped()
        })

        XCTAssertNil(store.state("12345678", "k2"))
        _ = store.putCell("12345678", BolusCell(seq: 7))
        XCTAssertTrue(store.cells("12345678").isEmpty)

        // The other direction: a forget inside a throwing transaction is rolled back with the
        // contents, so the serial's restored contents stay writable.
        store.putState("87654321", "k", "live")

        XCTAssertThrowsError(try store.transaction {
            store.forgetPump("87654321")
            throw Stopped()
        })

        XCTAssertEqual(store.state("87654321", "k"), "live")
        _ = store.putCell("87654321", BolusCell(seq: 1))
        XCTAssertEqual(store.cells("87654321").count, 1)
    }

    func testForgetDoesNotTouchOtherSerials() {
        let store = MemoryStore()
        store.putState("11111111", "k", "a")
        store.putState("12345678", "k", "b")

        store.forgetPump("12345678")

        XCTAssertEqual(store.state("11111111", "k"), "a")
        store.putState("11111111", "k2", "a2")
        XCTAssertEqual(store.state("11111111", "k2"), "a2")
    }
}
