import XCTest
@testable import ApexBluetooth
@testable import ApexCore
@testable import ApexKit

final class SmokeTests: XCTestCase {

    func testTheTestBundleLoadsAllThreeFrameworks() {
        XCTAssertEqual(ApexPumpManager.pluginIdentifier, "ApexTruCare")
        XCTAssertEqual(ApexResponseFrame.marker, 0xAA)
        _ = ApexBluetoothLink.self
    }
}
