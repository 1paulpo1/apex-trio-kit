import XCTest
@testable import ApexCore

final class MemoryStoreContentsTests: XCTestCase {

    func testContentsRoundTripCarriesItsVersion() throws {
        var contents = MemoryStore.Contents()
        contents.nextCellId = 7
        contents.states["12345678"] = ["k": "v"]

        let data = try JSONEncoder().encode(contents)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["version"] as? Int, MemoryStore.Contents.currentVersion)
        let decoded = try JSONDecoder().decode(MemoryStore.Contents.self, from: data)
        XCTAssertEqual(decoded.version, MemoryStore.Contents.currentVersion)
        XCTAssertEqual(decoded, contents)
    }

    func testContentsSavedBeforeVersionReadAsVersionOneWithDefaultsForMissingFields() throws {
        let json = #"{"nextCellId":3,"states":{"12345678":{"k":"v"}}}"#
        let decoded = try JSONDecoder().decode(MemoryStore.Contents.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.version, 1)
        XCTAssertEqual(decoded.nextCellId, 3)
        XCTAssertEqual(decoded.states["12345678"]?["k"], "v")
        XCTAssertTrue(decoded.cells.isEmpty)
        XCTAssertTrue(decoded.snapshots.isEmpty)
        XCTAssertTrue(decoded.clocks.isEmpty)
        XCTAssertTrue(decoded.clockLogs.isEmpty)
    }

    func testContentsFromAnotherVersionAreRefused() throws {
        for version in [0, 2] {
            let json = #"{"version":\#(version),"nextCellId":1}"#
            XCTAssertThrowsError(try JSONDecoder().decode(MemoryStore.Contents.self, from: Data(json.utf8)), "version \(version)")
        }
    }
}
