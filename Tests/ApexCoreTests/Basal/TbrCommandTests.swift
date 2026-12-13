import XCTest
@testable import ApexCore

final class TbrCommandTests: XCTestCase {

    private let serial = "12345678"
    private var time: TestTime!
    private var link: TestLink!
    private var driver: ApexDriver!
    private var history: FakeHistory!

    override func setUp() {
        super.setUp()
        time = TestTime()
        link = TestLink()
        let preferences = TestPreferences()
        preferences.serialNumber = serial
        history = FakeHistory()
        driver = ApexDriver(
            link: link, store: MemoryStore(), preferences: preferences,
            notifier: CollectingNotifier(), carrier: CollectingCarrier(), history: history,
            log: CollectingLog(), time: time, commandTimeoutMs: 40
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

    private func statusFrame(
        tbrActive: Bool = false, rate: Double = 0, minutes: Int = 0, elapsedMinutes: Int = 0
    ) -> [UInt8] {
        let offset = driver.pumpClock.offsetMs(serial)
        let clock = ApexClock.clockSecondsOf(time.nowMs(), offset)
        var raw = hexToBytes(Frames.statusV1)
        let base = ApexResponseFrame.dataBaseOffset

        func put(_ offset: Int, _ bytes: [UInt8]) {
            raw.replaceSubrange((base + offset)..<(base + offset + bytes.count), with: bytes)
        }

        put(ApexStatusV1.Offset.clock, ApexStatusV1.encodeClock(clock))
        raw[base + ApexStatusV1.Offset.tbrActive] = tbrActive ? 1 : 0
        let rawRate = tbrActive ? Int((rate / ApexProtocol.doseScale).rounded()) : 0
        put(ApexStatusV1.Offset.tbrRate, [UInt8(rawRate & 0xFF), UInt8((rawRate >> 8) & 0xFF)])
        put(ApexStatusV1.Offset.tbrDuration, [UInt8(minutes & 0xFF), UInt8((minutes >> 8) & 0xFF)])
        put(ApexStatusV1.Offset.tbrElapsed, [UInt8(elapsedMinutes & 0xFF), UInt8((elapsedMinutes >> 8) & 0xFF)])
        return crcMadeGood(raw)
    }

    private var acceptedAnswer: [UInt8] { hexToBytes(Frames.ack) }
    private var refusedAnswer: [UInt8] {
        pumpFrame(frameId: ApexProtocol.modeControl, object: ApexProtocol.ObjectType.rejected)
    }

    func testAnAcknowledgedTemporaryBasalWritesItsRow() {
        link.replyScript = [
            .bytes(statusFrame()),
            .bytes(acceptedAnswer),
            .bytes(statusFrame(tbrActive: true, rate: 1.0, minutes: 30))
        ]

        let outcome = driver.tbrCommand.set(serial, rate: 1.0, minutes: 30)

        XCTAssertNil(outcome.failure)
        XCTAssertEqual(outcome.rate, 1.0)
        XCTAssertEqual(outcome.durationMinutes, 30)
        XCTAssertEqual(history.started.count, 1)
    }

    func testAHalfStepRateIsAcceptedAndConfirmedAtTheStepItRoundsTo() {
        // 0.2125 U/h is exactly half a step off the pump's step (8.5 steps): the payload carries
        // 9 steps, 0.225 U/h, and the confirmation must be against that rounded rate.
        link.replyScript = [
            .bytes(statusFrame()),
            .bytes(acceptedAnswer),
            .bytes(statusFrame(tbrActive: true, rate: 0.225, minutes: 30))
        ]

        let outcome = driver.tbrCommand.set(serial, rate: 0.2125, minutes: 30)

        XCTAssertNil(outcome.failure)
        XCTAssertEqual(outcome.rate, 0.225, accuracy: 1e-9)
        XCTAssertEqual(outcome.durationMinutes, 30)
        XCTAssertEqual(history.started.count, 1)
        if let started = history.started.first {
            XCTAssertEqual(started.rate, 0.225, accuracy: 1e-9)
        }
    }

    func testARefusedTemporaryBasalWritesNoRow() {
        link.replyScript = [.bytes(statusFrame()), .bytes(refusedAnswer)]

        let outcome = driver.tbrCommand.set(serial, rate: 1.0, minutes: 30)

        XCTAssertEqual(outcome.failure, .refusedByPump)
        XCTAssertEqual(history.started.count, 0)
    }

    func testASilentTemporaryBasalThatWasAlreadyRunningIsNotOurs() {
        link.replyScript = [
            .bytes(statusFrame()),
            .silence,
            .bytes(statusFrame(tbrActive: true, rate: 1.0, minutes: 30, elapsedMinutes: 5))
        ]

        let outcome = driver.tbrCommand.set(serial, rate: 1.0, minutes: 30)

        XCTAssertEqual(outcome.failure, .tbrNotConfirmed)
        XCTAssertEqual(history.started.count, 0)
    }

    func testASilentTemporaryBasalThatStartedNowIsOurs() {
        link.replyScript = [
            .bytes(statusFrame()),
            .silence,
            .bytes(statusFrame(tbrActive: true, rate: 1.0, minutes: 30, elapsedMinutes: 0))
        ]

        let outcome = driver.tbrCommand.set(serial, rate: 1.0, minutes: 30)

        XCTAssertNil(outcome.failure)
        XCTAssertEqual(history.started.count, 1)
    }
}
