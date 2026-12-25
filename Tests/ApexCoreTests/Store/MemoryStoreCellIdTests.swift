import XCTest
@testable import ApexCore

final class MemoryStoreCellIdTests: XCTestCase {

    func testInitReconcilesNextCellIdAboveExistingCells() {
        var contents = MemoryStore.Contents()
        contents.nextCellId = 2
        contents.cells["12345678"] = [BolusCell(id: 7, seq: 11)]
        let store = MemoryStore(contents)

        let stored = store.putCell("12345678", BolusCell(seq: 12))

        XCTAssertEqual(stored.id, 8)
        XCTAssertEqual(store.cells("12345678").map(\.id), [7, 8])
    }

    func testPutCellRefusesToOverwriteASequencedCellWithAnotherSeq() {
        let store = MemoryStore()
        _ = store.putCell("12345678", BolusCell(id: 4, seq: 11, units: 1.0))

        _ = store.putCell("12345678", BolusCell(id: 4, seq: 12, units: 2.0))

        XCTAssertNotNil(store.violation)
        XCTAssertEqual(store.cells("12345678").first?.seq, 11)
        XCTAssertEqual(store.cells("12345678").first?.units, 1.0)
    }

    func testPutCellRefusesToOverwriteASequencedCellWithNoSeq() {
        let store = MemoryStore()
        _ = store.putCell("12345678", BolusCell(id: 4, seq: 11, units: 1.0))

        _ = store.putCell("12345678", BolusCell(id: 4, seq: nil, units: 2.0))

        XCTAssertNotNil(store.violation)
        XCTAssertEqual(store.cells("12345678").first?.seq, 11)
        XCTAssertEqual(store.cells("12345678").first?.units, 1.0)
    }

    func testCellsComeBackInIdOrderAfterOutOfOrderPuts() {
        let store = MemoryStore()
        _ = store.putCell("12345678", BolusCell(id: 9, seq: 12))
        _ = store.putCell("12345678", BolusCell(id: 3, seq: 11))
        XCTAssertEqual(store.cells("12345678").map(\.id), [3, 9])
    }

    func testInitSortsCellsKeptOutOfOrderById() {
        var contents = MemoryStore.Contents()
        contents.cells["12345678"] = [BolusCell(id: 9, seq: 12), BolusCell(id: 3, seq: 11)]
        let store = MemoryStore(contents)

        XCTAssertEqual(store.cells("12345678").map(\.id), [3, 9])
    }

    func testUpdatingACellInPlaceKeepsIdOrder() {
        let store = MemoryStore()
        _ = store.putCell("12345678", BolusCell(id: 9, seq: 12))
        _ = store.putCell("12345678", BolusCell(id: 3, seq: 11, units: 1.0))

        _ = store.putCell("12345678", BolusCell(id: 3, seq: 11, units: 1.5))

        XCTAssertEqual(store.cells("12345678").map(\.id), [3, 9])
        XCTAssertEqual(store.cells("12345678").first?.units, 1.5)
    }

    func testPutCellSameIdSameSeqStillUpdates() {
        let store = MemoryStore()
        _ = store.putCell("12345678", BolusCell(id: 4, seq: 11, units: 1.0))

        _ = store.putCell("12345678", BolusCell(id: 4, seq: 11, units: 1.5))

        XCTAssertNil(store.violation)
        XCTAssertEqual(store.cells("12345678").first?.units, 1.5)
    }

    func testVolatilePutsDoNotPersistOutsideATransaction() {
        let store = MemoryStore()
        var keptCount = 0
        store.onKept = { _ in keptCount += 1 }

        _ = store.putCellVolatile("12345678", BolusCell(seq: 11, units: 0.5))
        _ = store.putCellVolatile("12345678", BolusCell(id: 1, seq: 11, units: 0.75))
        XCTAssertEqual(keptCount, 0)
        XCTAssertEqual(store.cells("12345678").first?.units, 0.75)

        _ = store.putCell("12345678", BolusCell(id: 1, seq: 11, units: 1.0))
        XCTAssertEqual(keptCount, 1)
    }

    func testVolatilePutInsideATransactionRollsBackAndCommitsOnce() throws {
        let store = MemoryStore()
        var keptCount = 0
        store.onKept = { _ in keptCount += 1 }

        struct Boom: Error {}
        XCTAssertThrowsError(try store.transaction {
            _ = store.putCellVolatile("12345678", BolusCell(seq: 11, units: 0.5))
            throw Boom()
        })
        XCTAssertTrue(store.cells("12345678").isEmpty)
        XCTAssertEqual(keptCount, 0)

        try store.transaction { _ = store.putCellVolatile("12345678", BolusCell(seq: 11, units: 0.5)) }
        XCTAssertEqual(keptCount, 1)
        XCTAssertEqual(store.cells("12345678").first?.units, 0.5)
    }
}
