import XCTest
@testable import ApexCore

final class TbrCommandTests: XCTestCase {

    private let serial = "12345678"
    private var time: TestTime!
    private var link: TestLink!
    private var driver: ApexDriver!

    override func setUp() {
        super.setUp()
        time = TestTime()
        link = TestLink()
        let preferences = TestPreferences()
        preferences.serialNumber = serial
        driver = ApexDriver(
            link: link, store: MemoryStore(), preferences: preferences,
            notifier: CollectingNotifier(), carrier: CollectingCarrier(), history: FakeHistory(),
            log: CollectingLog(), time: time
        )
        driver.pumpState.serialNumber = serial
    }

    func testATooLongTemporaryBasalIsRefusedBeforeThePumpIsRead() {
        let outcome = driver.tbrCommand.set(serial, rate: 1.0, minutes: ApexProtocol.maximumTbrMinutes + 1)
        XCTAssertEqual(outcome.failure, .tbrTooLong)
        XCTAssertTrue(link.writes.isEmpty)
    }

    func testATooHighTemporaryBasalRateIsRefusedBeforeThePumpIsRead() {
        let outcome = driver.tbrCommand.set(
            serial, rate: ApexProtocol.maximumTbrRate + ApexProtocol.doseScale, minutes: 30
        )
        XCTAssertEqual(outcome.failure, .tbrTooHigh)
        XCTAssertTrue(link.writes.isEmpty)
    }

    func testANonFiniteTemporaryBasalRateIsRefusedBeforeThePumpIsRead() {
        let outcome = driver.tbrCommand.set(serial, rate: .nan, minutes: 30)
        XCTAssertEqual(outcome.failure, .tbrTooHigh)
        XCTAssertTrue(link.writes.isEmpty)
    }
}
