import XCTest
@testable import ApexCore

/// Refill journal records as the pumps sent them.
final class ApexRefillRecordTests: XCTestCase {

    override func tearDown() {
        ApexStamp.digits = false
        super.tearDown()
    }

    private func decode(_ hex: String) -> ApexRefillRecord? {
        ApexRefillRecord.decode(singleFrame(packedToBytes(hex)))
    }

    func testANewReservoirOnAPumpWithPlainStamps() throws {
        // The first record after an empty journal; the pump then held 30.125 U.
        let record = try XCTUnwrap(decode("aa1201a304001a0817111100192b0100d455"))
        XCTAssertEqual(record.kind, ApexRefillRecord.tubing)
        XCTAssertEqual(record.clockSeconds, utcKey(2026, 8, 23, 17, 17))
        XCTAssertEqual(record.units, 275.825, accuracy: 1e-9)
        XCTAssertFalse(record.dateBroken)
    }

    func testAFilledCannula() throws {
        let record = try XCTUnwrap(decode("aa1209a304061a09030c2500200000007a0b"))
        XCTAssertEqual(record.kind, ApexRefillRecord.cannula)
        XCTAssertEqual(record.index, 6)
        XCTAssertEqual(record.clockSeconds, utcKey(2026, 9, 3, 12, 37))
        XCTAssertEqual(record.units, 0.8, accuracy: 1e-9)
    }

    func testARecordWithItsStampInDigits() throws {
        ApexStamp.digits = true
        let record = try XCTUnwrap(decode("aa1219a30400250120133200d01e0100df21"))
        XCTAssertEqual(record.kind, ApexRefillRecord.tubing)
        XCTAssertEqual(record.clockSeconds, utcKey(2025, 1, 20, 13, 32))
        XCTAssertEqual(record.units, 197.2, accuracy: 1e-9)
    }

    func testAnEmptyJournalIsAShortFrameWithNoRecord() {
        let empty = singleFrame(packedToBytes("aa0a00a30400ffffa495"))
        XCTAssertEqual(empty.recordCount, 0)
        XCTAssertNil(ApexRefillRecord.decode(empty))
    }

    func testAStampWithNoMonthIsABrokenDate() throws {
        var raw = packedToBytes("aa1201a304001a0817111100192b0100d455")
        raw[7] = 0
        XCTAssertTrue(try XCTUnwrap(ApexRefillRecord.decode(ApexResponseFrame(crcMadeGood(raw)))).dateBroken)
    }
}

/// When the refill journal is read, and what of it goes to the app.
final class RefillJournalTests: XCTestCase {

    private let serial = "12345678"
    private let store = MemoryStore()
    private let log = CollectingLog()
    private let preferences = TestPreferences()
    private let carrier = CollectingCarrier()
    private let history = FakeHistory()
    private var answer: ApexJournalAnswer<ApexRefillRecord>?
    private var reads = 0

    private lazy var journal = RefillJournal(
        log,
        readRefills: { [unowned self] in
            self.reads += 1
            return self.answer
        },
        store, preferences, carrier, history, ApexTrace(log, preferences, TestTime())
    )

    private let minute = 60_000
    private let day = 86_400_000

    /// The start of a half hour of the clock.
    private let base = 1_760_000_000_000 / 1_800_000 * 1_800_000

    override func setUp() {
        super.setUp()
        preferences.refillEvent = true
    }

    /// One record frame: `atMs` as the stamp, plain bytes, with the offset 0.
    private func record(
        _ index: Int, of count: Int, atMs: Int, kind: Int, raw units: Int = 20, noMonth: Bool = false
    ) -> ApexRead<ApexRefillRecord> {
        let at = UtcClock.fields(atMs / 1000)
        let body: [UInt8] = [
            0xAA, 0x12, UInt8(count), ApexProtocol.modeHistory, ApexProtocol.HistoryOpcode.refillHistory, UInt8(index),
            UInt8(at.year - 2000), noMonth ? 0 : UInt8(at.month), UInt8(at.day), UInt8(at.hour), UInt8(at.minute), 0,
            UInt8(units & 0xFF), UInt8(units >> 8), UInt8(kind), 0
        ]
        let frame = ApexResponseFrame(withCrc(body))
        return ApexRead(frame, ApexRefillRecord.decode(frame)!)
    }

    private func answers(_ records: ApexRead<ApexRefillRecord>...) {
        answer = ApexJournalAnswer(records, recordCount: records.count)
    }

    private func heartbeat(_ atMs: Int) {
        journal.onHeartbeat(serial, nowMs: atMs, reservoirUnits: 250.0, offsetMs: 0)
    }

    private var watch: String? { store.state(serial, RefillJournal.watchKey) }

    func testWithTheSettingOffTheJournalIsNotRead() {
        preferences.refillEvent = false
        heartbeat(base)
        XCTAssertEqual(reads, 0)
    }

    func testTheNewestRecordOfEachKindGoesToTheAppAtItsOwnTime() {
        answers(
            record(0, of: 3, atMs: base - 10 * minute, kind: ApexRefillRecord.cannula),
            record(1, of: 3, atMs: base - 12 * minute, kind: ApexRefillRecord.tubing, raw: 114),
            record(2, of: 3, atMs: base - 3 * day, kind: ApexRefillRecord.tubing)
        )
        heartbeat(base)
        XCTAssertEqual(carrier.written, [
            .refill(HostWrite.Refill(atMs: base - 10 * minute, cannula: true, units: 20 * ApexProtocol.doseScale)),
            .refill(HostWrite.Refill(atMs: base - 12 * minute, cannula: false, units: 114 * ApexProtocol.doseScale))
        ])
    }

    func testItIsReadOnceInEachHalfHourOfTheClock() {
        answers(record(0, of: 1, atMs: base - 60 * minute, kind: ApexRefillRecord.tubing))
        heartbeat(base)
        heartbeat(base + 25 * minute)
        XCTAssertEqual(reads, 1)
        heartbeat(base + 30 * minute)
        XCTAssertEqual(reads, 2)
    }

    func testAReadThatBroughtNothingIsMadeAgainAtTheNextHeartbeat() {
        heartbeat(base)
        XCTAssertEqual(reads, 3)
        answers(record(0, of: 1, atMs: base - 60 * minute, kind: ApexRefillRecord.tubing))
        heartbeat(base + 5 * minute)
        XCTAssertEqual(reads, 4)
        heartbeat(base + 10 * minute)
        XCTAssertEqual(reads, 4)
    }

    func testTheFirstHeartbeatSinceTheAppStartedReadsInAHalfHourAlreadyRead() {
        store.putState(serial, RefillJournal.readAtKey, String(base / (30 * minute)))
        answers(record(0, of: 1, atMs: base - 60 * minute, kind: ApexRefillRecord.tubing))
        heartbeat(base + 10 * minute)
        XCTAssertEqual(reads, 1)
        heartbeat(base + 15 * minute)
        XCTAssertEqual(reads, 1)
    }

    func testAnEmptyJournalGivesNothing() {
        answer = ApexJournalAnswer([], recordCount: 0)
        heartbeat(base)
        XCTAssertEqual(reads, 1)
        XCTAssertTrue(carrier.written.isEmpty)
    }

    func testANewestRecordWithNoDateAtEveryReadIsSkipped() {
        answers(
            record(0, of: 2, atMs: base - minute, kind: ApexRefillRecord.tubing, noMonth: true),
            record(1, of: 2, atMs: base - day, kind: ApexRefillRecord.tubing)
        )
        heartbeat(base)
        XCTAssertEqual(reads, 3)
        XCTAssertEqual(carrier.written, [
            .refill(HostWrite.Refill(atMs: base - day, cannula: false, units: 20 * ApexProtocol.doseScale))
        ])
    }

    func testAfterAGrowthItIsReadAtEveryHeartbeatUntilTheAppHoldsTheChange() {
        answers(record(0, of: 1, atMs: base - 60 * minute, kind: ApexRefillRecord.tubing))
        heartbeat(base)
        RefillJournal.markGrowth(store, serial, sinceMs: base + 3 * minute, grewAtMs: base + 5 * minute)
        heartbeat(base + 5 * minute)
        XCTAssertEqual(reads, 2)
        XCTAssertNotNil(watch)

        // The record came, but the app did not take it: the watch goes on.
        answers(
            record(0, of: 2, atMs: base + 6 * minute, kind: ApexRefillRecord.tubing),
            record(1, of: 2, atMs: base - 60 * minute, kind: ApexRefillRecord.tubing)
        )
        history.refillHeld = false
        heartbeat(base + 10 * minute)
        XCTAssertEqual(reads, 3)
        XCTAssertNotNil(watch)

        history.refillHeld = true
        heartbeat(base + 15 * minute)
        XCTAssertEqual(reads, 4)
        XCTAssertNil(watch)
        heartbeat(base + 20 * minute)
        XCTAssertEqual(reads, 4)
    }

    func testAWatchWithNoNewRecordEndsAfterHalfAnHour() {
        answers(record(0, of: 1, atMs: base - 60 * minute, kind: ApexRefillRecord.tubing))
        RefillJournal.markGrowth(store, serial, sinceMs: base - minute, grewAtMs: base)
        heartbeat(base)
        XCTAssertNotNil(watch)
        heartbeat(base + 31 * minute)
        XCTAssertNil(watch)
    }
}
