import XCTest
@testable import ApexBluetooth
@testable import ApexCore

final class ApexBluetoothLinkTests: XCTestCase {

    func testTeardownIsIdempotentOnANewLink() {
        let log = CollectingLog()
        let preferences = TestPreferences()
        let time = TestTime()
        let link = ApexBluetoothLink(
            log, preferences, CollectingNotifier(), ApexTrace(log, preferences, time), time
        )

        link.teardown()
        link.teardown()

        XCTAssertFalse(link.isConnected)
    }

    func testAPasswordRequiresBothPasswordServiceCharacteristics() {
        XCTAssertTrue(ApexBluetoothLink.needsPasswordService(password: "123456", hasNotify: true, hasWrite: false))
        XCTAssertTrue(ApexBluetoothLink.needsPasswordService(password: "123456", hasNotify: false, hasWrite: true))
        XCTAssertTrue(ApexBluetoothLink.needsPasswordService(password: "123456", hasNotify: false, hasWrite: false))
        XCTAssertFalse(ApexBluetoothLink.needsPasswordService(password: "123456", hasNotify: true, hasWrite: true))
        XCTAssertFalse(ApexBluetoothLink.needsPasswordService(password: ApexBtPassword.none, hasNotify: false, hasWrite: false))
    }
}
