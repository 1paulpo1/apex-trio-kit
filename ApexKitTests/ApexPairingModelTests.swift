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

        model.password = "654321"                   // changing away from 000000 resets the acknowledgement
        XCTAssertFalse(model.acknowledgeNoPassword)
        XCTAssertTrue(model.canFind)                // a real password needs no acknowledgement

        model.password = "000000"                   // and coming back does not restore it
        XCTAssertFalse(model.acknowledgeNoPassword)
        XCTAssertFalse(model.canFind)
    }

    func testPairingAnnouncesMessageTransitionsOnce() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        let model = ApexPairingModel(manager, []) {}
        var announcements: [String] = []
        model.announce = { announcements.append($0) }

        model.message = "Looking for the pump."
        XCTAssertEqual(announcements, ["Looking for the pump."])

        model.message = "Looking for the pump."     // re-setting the same message posts nothing
        XCTAssertEqual(announcements, ["Looking for the pump."])

        model.message = ""                          // clearing the message posts nothing
        XCTAssertEqual(announcements, ["Looking for the pump."])

        model.message = "Found. Connecting."
        model.message = "Connected."
        XCTAssertEqual(announcements, ["Looking for the pump.", "Found. Connecting.", "Connected."])

        model.message = "Connected."                // repeat is silent again
        XCTAssertEqual(announcements, ["Looking for the pump.", "Found. Connecting.", "Connected."])

        model.message = ""                          // a transition back in posts again:
        model.message = "Connected."                // the rule is new != old, not ever-announced
        XCTAssertEqual(announcements, ["Looking for the pump.", "Found. Connecting.", "Connected.", "Connected."])
    }

    func testFindHintExplainsDisabledFind() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        let model = ApexPairingModel(manager, []) {}

        XCTAssertEqual(model.findHint, "Enter the serial number.")            // serial missing
        XCTAssertFalse(model.canFind)

        model.serial = "12345678"
        XCTAssertEqual(model.findHint, "Enter the Bluetooth password.")       // password missing
        XCTAssertFalse(model.canFind)

        model.password = "123"                                                // partial password is still missing
        XCTAssertEqual(model.findHint, "Enter the Bluetooth password.")
        XCTAssertFalse(model.canFind)

        model.password = "000000"
        XCTAssertEqual(model.findHint, "Confirm this pump has no Bluetooth password.")  // acknowledgement needed
        XCTAssertFalse(model.canFind)

        model.acknowledgeNoPassword = true
        XCTAssertNil(model.findHint)
        XCTAssertTrue(model.canFind)

        model.password = "654321"                                             // a real password needs no acknowledgement
        XCTAssertNil(model.findHint)
        XCTAssertTrue(model.canFind)

        model.serial = ""
        XCTAssertEqual(model.findHint, "Enter the serial number.")
        model.busy = true                                                     // while busy, the progress label speaks
        XCTAssertNil(model.findHint)
        XCTAssertFalse(model.canFind)
    }
}
