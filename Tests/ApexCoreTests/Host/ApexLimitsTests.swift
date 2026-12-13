import XCTest
@testable import ApexCore

final class ApexLimitsTests: XCTestCase {

    private let serial = "12345678"
    private var log: CollectingLog!
    private var preferences: TestPreferences!
    private var pumpState: ApexPumpState!
    private var notifier: CollectingNotifier!
    private var written: [ApexSettings] = []
    private var cancelled: [String] = []
    private var cancelFailure: ApexMessage?
    private var limits: ApexLimits!

    override func setUp() {
        super.setUp()
        log = CollectingLog()
        preferences = TestPreferences()
        preferences.maxBolusUnits = 6.0
        preferences.maxBasalRate = 2.5
        preferences.limitsKnown = false
        pumpState = ApexPumpState()
        notifier = CollectingNotifier()
        written = []
        cancelled = []
        cancelFailure = nil
        limits = ApexLimits(
            log, preferences, pumpState, notifier, ApexTrace(log, preferences, TestTime()),
            writeSettings: { [unowned self] wanted in
                self.written.append(wanted)
                return nil
            },
            cancelTbr: { [unowned self] serial in
                self.cancelled.append(serial)
                return TbrCommand.Outcome(failure: self.cancelFailure)
            }
        )
    }

    private func settings(maxBolusRaw: Int = 0, maxBasalRaw: Int = 0) throws -> ApexSettings {
        var settings = try XCTUnwrap(ApexSettings.decode(
            parsedFrame(hexToBytes(Frames.statusV1)), alarmDuration: ApexSettings.alarmDurationNormal
        ))
        settings.maxBolusRaw = maxBolusRaw
        settings.maxBasalRaw = maxBasalRaw
        return settings
    }

    private func statusCard(tbrActive: Bool = false, tbrRate: Double = 0) -> ApexPumpState.StatusCard {
        ApexPumpState.StatusCard(
            status: ApexStatusV1(
                activeProfileIndex: 0, clockSeconds: 0, reservoirUnits: 100, deliveredTodayUnits: 0,
                lastStop: nil, tbrElapsedMinutes: tbrActive ? 5 : 0, scheduledBasalRate: 1,
                suspended: false, locked: false, tbrActive: tbrActive, tbrRate: tbrRate, tbrMode: 1,
                activeAlarmCodes: [], tbrDurationMinutes: tbrActive ? 30 : 0, batteryBars: 4
            ),
            raw: [], readAtMs: 0, settings: nil
        )
    }

    func testUnknownLimitsWriteNothing() throws {
        let base = statusCard()
        let ready = ApexPumpState.StatusCard(
            status: base.status, raw: [], readAtMs: 0, settings: try settings(maxBolusRaw: 240, maxBasalRaw: 100)
        )

        limits.onHeartbeat(serial, ready)

        XCTAssertTrue(written.isEmpty)
        XCTAssertTrue(cancelled.isEmpty)
        XCTAssertTrue(notifier.posted.isEmpty)
        XCTAssertFalse(limits.matches(try settings(maxBolusRaw: 240, maxBasalRaw: 100)))
    }

    func testOutOfRangeLimitsWriteNothing() throws {
        preferences.limitsKnown = true
        preferences.maxBolusUnits = ApexProtocol.maximumBolusUnits + 1
        let base = statusCard()
        let ready = ApexPumpState.StatusCard(
            status: base.status, raw: [], readAtMs: 0, settings: try settings(maxBolusRaw: 240, maxBasalRaw: 100)
        )

        limits.onHeartbeat(serial, ready)

        XCTAssertTrue(written.isEmpty)
        XCTAssertTrue(cancelled.isEmpty)
        XCTAssertTrue(notifier.posted.isEmpty)
        XCTAssertFalse(limits.matches(try settings(maxBolusRaw: 240, maxBasalRaw: 100)))
    }

    func testASubHalfStepLimitWritesNothing() throws {
        preferences.limitsKnown = true
        preferences.maxBolusUnits = ApexProtocol.doseScale / 4
        let base = statusCard()
        let ready = ApexPumpState.StatusCard(
            status: base.status, raw: [], readAtMs: 0, settings: try settings(maxBolusRaw: 240, maxBasalRaw: 100)
        )

        limits.onHeartbeat(serial, ready)

        XCTAssertTrue(written.isEmpty)
        XCTAssertTrue(cancelled.isEmpty)
        XCTAssertTrue(notifier.posted.isEmpty)
        XCTAssertFalse(limits.matches(try settings(maxBolusRaw: 240, maxBasalRaw: 100)))
    }

    func testKnownLimitsAreWrittenWithTheAppValues() throws {
        preferences.limitsKnown = true
        let base = statusCard()
        let ready = ApexPumpState.StatusCard(status: base.status, raw: [], readAtMs: 0, settings: try settings())

        limits.onHeartbeat(serial, ready)

        XCTAssertEqual(written.count, 1)
        XCTAssertEqual(written[0].maxBolusRaw, 240)
        XCTAssertEqual(written[0].maxBasalRaw, 100)
        XCTAssertEqual(notifier.posted, [.pumpSettings])
    }

    func testATbrAboveTheNewBasalIsCancelledFirst() throws {
        preferences.limitsKnown = true
        let base = statusCard(tbrActive: true, tbrRate: 3.0)
        let ready = ApexPumpState.StatusCard(status: base.status, raw: [], readAtMs: 0, settings: try settings())

        limits.onHeartbeat(serial, ready)

        XCTAssertEqual(cancelled, [serial])
        XCTAssertEqual(written.count, 1)
        XCTAssertEqual(written[0].maxBasalRaw, 100)
    }

    func testAFailedTbrCancelBlocksTheWrite() throws {
        preferences.limitsKnown = true
        cancelFailure = .refusedByPump
        let base = statusCard(tbrActive: true, tbrRate: 3.0)
        let ready = ApexPumpState.StatusCard(status: base.status, raw: [], readAtMs: 0, settings: try settings())

        limits.onHeartbeat(serial, ready)

        XCTAssertEqual(cancelled, [serial])
        XCTAssertTrue(written.isEmpty)
        XCTAssertEqual(notifier.posted, [.pumpSettings])
    }
}
