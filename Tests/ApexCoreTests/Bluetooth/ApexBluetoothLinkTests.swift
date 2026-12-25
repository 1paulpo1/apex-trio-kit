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
}
