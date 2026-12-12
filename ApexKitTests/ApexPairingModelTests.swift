import ApexCore
import XCTest
@testable import ApexKit

final class ApexPairingModelTests: XCTestCase {

    func testPairingRequiresAnExplicitNoPasswordAcknowledgement() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        let model = ApexPairingModel(manager, []) {}

        model.serial = "12345678"
        XCTAssertFalse(model.canFind)               // empty password: no silent default

        model.password = "000000"
        XCTAssertFalse(model.canFind)               // not acknowledged yet

        model.acknowledgeNoPassword = true
        XCTAssertTrue(model.canFind)

        model.password = "654321"
        model.acknowledgeNoPassword = false
        XCTAssertTrue(model.canFind)                // a real password needs no acknowledgement
    }
}
