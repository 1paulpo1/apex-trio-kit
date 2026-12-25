import XCTest
@testable import ApexCore

/// A link that records anything written; the refusal tests must never write.
private final class TbrLink: ApexLink {
    let isConnected = false
    let linkUpAtMs = 0
    weak var listener: ApexLinkListener?
    private(set) var writes: [[UInt8]] = []

    func write(_ bytes: [UInt8]) -> Bool {
        writes.append(bytes)
        return false
    }

    func connect(_ reason: String) {}
    func drop(_ reason: String) {}
    func checkPassword() -> Bool { false }
    func noteHeartbeat() {}
}

final class TbrCommandBoundsTests: XCTestCase {

    private let serial = "12345678"
    private var time: TestTime!
    private var link: TbrLink!
    private var driver: ApexDriver!

    override func setUp() {
        super.setUp()
        time = TestTime()
        link = TbrLink()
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
        XCTAssertEqual(outcome.failure, .tbrNotConfirmed)
        XCTAssertTrue(link.writes.isEmpty)
    }

    func testATooHighTemporaryBasalRateIsRefusedBeforeThePumpIsRead() {
        let outcome = driver.tbrCommand.set(
            serial, rate: ApexProtocol.maximumTbrRate + ApexProtocol.doseScale, minutes: 30
        )
        XCTAssertEqual(outcome.failure, .tbrNotConfirmed)
        XCTAssertTrue(link.writes.isEmpty)
    }

    func testANonFiniteTemporaryBasalRateIsRefusedBeforeThePumpIsRead() {
        let outcome = driver.tbrCommand.set(serial, rate: .nan, minutes: 30)
        XCTAssertEqual(outcome.failure, .tbrNotConfirmed)
        XCTAssertTrue(link.writes.isEmpty)
    }
}
