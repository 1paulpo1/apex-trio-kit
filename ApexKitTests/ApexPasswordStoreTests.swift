import XCTest
@testable import ApexKit

private final class ApexFailingPasswordStore: ApexPasswordStore {
    func password(forSerial: String, alternate: Bool) -> String? { nil }
    func setPassword(_ password: String, forSerial: String, alternate: Bool) -> Bool { false }
    func deletePasswords(forSerial: String) {}
}

/// Reads come from the backing memory store, writes always fail: a stale entry stays stored
/// while the new value is held only as the in-state fallback.
private final class ApexStalePasswordStore: ApexPasswordStore {
    let backing = ApexMemoryPasswordStore()
    func password(forSerial serial: String, alternate: Bool) -> String? { backing.password(forSerial: serial, alternate: alternate) }
    func setPassword(_ password: String, forSerial: String, alternate: Bool) -> Bool { false }
    func deletePasswords(forSerial serial: String) { backing.deletePasswords(forSerial: serial) }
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

    func testTheMemoryStoreRefusesAnEmptySerial() {
        let store = ApexMemoryPasswordStore()
        XCTAssertFalse(store.setPassword("111111", forSerial: "", alternate: false))
        XCTAssertNil(store.password(forSerial: "", alternate: false))
        store.deletePasswords(forSerial: "")
        XCTAssertNil(store.password(forSerial: "", alternate: false))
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

    func testANewerFallbackShadowsAStaleStoredPassword() {
        let stale = ApexStalePasswordStore()
        XCTAssertTrue(stale.backing.setPassword("111111", forSerial: "12345678", alternate: false))
        XCTAssertTrue(stale.backing.setPassword("222222", forSerial: "12345678", alternate: true))
        var state = ApexManagerState()
        state.serialNumber = "12345678"
        let settings = ApexManagerSettings(state, passwords: stale)

        // With an empty state field the stored value is the password, as before.
        XCTAssertEqual(settings.btPassword, "111111")
        XCTAssertEqual(settings.btPasswordAlternate, "222222")

        // The writes fail, so the new passwords live only in the state — and must win
        // over the stale stored entries they replace.
        settings.btPassword = "654321"
        settings.btPasswordAlternate = "333333"

        XCTAssertEqual(stale.backing.password(forSerial: "12345678", alternate: false), "111111")
        XCTAssertEqual(settings.btPassword, "654321")
        XCTAssertEqual(settings.btPasswordAlternate, "333333")
    }

    func testClearingTheAlternatePasswordLeavesNoResurrection() {
        let store = ApexMemoryPasswordStore()
        var state = ApexManagerState()
        state.serialNumber = "12345678"
        let settings = ApexManagerSettings(state, passwords: store)

        settings.btPassword = "654321"
        settings.btPasswordAlternate = "111111"
        XCTAssertEqual(store.password(forSerial: "12345678", alternate: true), "111111")

        settings.btPasswordAlternate = ""

        XCTAssertEqual(settings.btPasswordAlternate, "")
        XCTAssertNil(store.password(forSerial: "12345678", alternate: true))
        XCTAssertEqual(settings.btPassword, "654321")
    }

    func testReadyWithAPasswordHeldOnlyInTheStore() {
        let store = ApexMemoryPasswordStore()
        XCTAssertTrue(store.setPassword("123456", forSerial: "12345678", alternate: false))
        var state = ApexManagerState()
        state.serialNumber = "12345678"
        let manager = ApexPumpManager(state: state, passwords: store)
        // Onboarded after init, so the driver is not started against a real link in the test.
        manager.settings.update { $0.onboarded = true }

        XCTAssertEqual(manager.settings.state.btPassword, "")
        XCTAssertEqual(manager.settings.btPassword, "123456")
        XCTAssertTrue(manager.ready)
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
