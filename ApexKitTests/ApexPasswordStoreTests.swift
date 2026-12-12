import XCTest
@testable import ApexKit

private final class ApexFailingPasswordStore: ApexPasswordStore {
    func password(forSerial: String, alternate: Bool) -> String? { nil }
    func setPassword(_ password: String, forSerial: String, alternate: Bool) -> Bool { false }
    func deletePasswords(forSerial: String) {}
}

final class ApexPasswordStoreTests: XCTestCase {

    func testTheMemoryStoreKeepsPrimaryAndAlternateApart() {
        let store = ApexMemoryPasswordStore()
        XCTAssertNil(store.password(forSerial: "12345678", alternate: false))
        XCTAssertTrue(store.setPassword("111111", forSerial: "12345678", alternate: false))
        XCTAssertTrue(store.setPassword("222222", forSerial: "12345678", alternate: true))
        XCTAssertEqual(store.password(forSerial: "12345678", alternate: false), "111111")
        XCTAssertEqual(store.password(forSerial: "12345678", alternate: true), "222222")
        store.deletePasswords(forSerial: "12345678")
        XCTAssertNil(store.password(forSerial: "12345678", alternate: false))
        XCTAssertNil(store.password(forSerial: "12345678", alternate: true))
    }

    func testASuccessfulWriteLeavesNoPasswordInTheStateJSON() {
        let store = ApexMemoryPasswordStore()
        var state = ApexManagerState()
        state.serialNumber = "12345678"
        let settings = ApexManagerSettings(state, passwords: store)

        settings.btPassword = "654321"
        settings.btPasswordAlternate = "111111"

        XCTAssertEqual(settings.btPassword, "654321")
        XCTAssertEqual(settings.btPasswordAlternate, "111111")
        let json = settings.state.rawState["state"] as? String ?? ""
        XCTAssertFalse(json.contains("btPassword"), json)
        XCTAssertFalse(json.contains("654321"), json)
        XCTAssertFalse(json.contains("111111"), json)
    }

    func testALegacyPasswordMigratesAndIsErased() throws {
        let store = ApexMemoryPasswordStore()
        let legacy = try XCTUnwrap(managerState(rawJSON: #"{"serialNumber":"12345678","btPassword":"654321","btPasswordAlternate":"111111"}"#))

        let settings = ApexManagerSettings(legacy, passwords: store)

        XCTAssertEqual(store.password(forSerial: "12345678", alternate: false), "654321")
        XCTAssertEqual(store.password(forSerial: "12345678", alternate: true), "111111")
        XCTAssertEqual(settings.btPassword, "654321")
        let json = settings.state.rawState["state"] as? String ?? ""
        XCTAssertFalse(json.contains("654321"), json)
    }

    func testAFailedMigrationKeepsThePasswordUntilItSucceeds() throws {
        let failing = ApexFailingPasswordStore()
        let legacy = try XCTUnwrap(managerState(rawJSON: #"{"serialNumber":"12345678","btPassword":"654321"}"#))

        let pending = ApexManagerSettings(legacy, passwords: failing)
        // Usable in memory, and still encoded (only while pending) so a forced save cannot lose it.
        XCTAssertEqual(pending.btPassword, "654321")
        let pendingJSON = pending.state.rawState["state"] as? String ?? ""
        XCTAssertTrue(pendingJSON.contains("654321"), pendingJSON)

        let store = ApexMemoryPasswordStore()
        let migrated = ApexManagerSettings(pending.state, passwords: store)
        XCTAssertEqual(store.password(forSerial: "12345678", alternate: false), "654321")
        let migratedJSON = migrated.state.rawState["state"] as? String ?? ""
        XCTAssertFalse(migratedJSON.contains("654321"), migratedJSON)
    }
}
