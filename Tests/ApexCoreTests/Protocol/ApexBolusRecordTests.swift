import XCTest
@testable import ApexCore

/// Decodes bolus records, including one for a bolus that was cancelled while running.
final class ApexBolusRecordTests: XCTestCase {

    /// 10.0 U requested, cancelled after 0.300 U.
    private let cancelledBolus = "AA 16 02 A3 21 00 1A 08 14 0D 20 3B 90 01 0C 00 00 00 00 00 A9 55"

    /// 3.400 U extended bolus, cancelled after 0.050 U.
    private let cancelledExtendedBolus = "AA 16 09 A3 21 00 1A 08 14 10 0B 3B 00 00 00 00 88 00 02 00 F7 30"

    /// Dual bolus of 2.000 U now and 1.000 U extended, cancelled after 0.450 U.
    private let cancelledDualBolus = "AA 16 0A A3 21 00 1A 08 14 10 0C 3B 50 00 12 00 28 00 00 00 93 80"

    /// Record 9 of an answer whose count byte says 11, the shape that stalled a history read.
    private let tenthOfEleven = "AA 16 0B A3 21 09 1A 08 14 10 0C 3B 50 00 12 00 28 00 00 00 0B 7A"

    /// 1.15 U delivered in full.
    private let completedBolus = "AA 16 02 A3 21 01 1A 08 0F 0D 27 3B 2E 00 2E 00 00 00 00 00 61 11"

    /// Offset of the object type byte inside a response frame.
    private let objectTypeOffset = 4

    private let minute = 1_760_000_000 / 60 * 60

    private func decode(_ hex: String) throws -> ApexBolusRecord {
        try XCTUnwrap(ApexBolusRecord.decode(singleFrame(hexToBytes(hex))))
    }

    private func record(_ requestedRaw: Int, _ deliveredRaw: Int) throws -> ApexBolusRecord {
        try XCTUnwrap(ApexBolusRecord.decode(BolusRecordFrames.frame(minuteKey: minute, requestedRaw: requestedRaw, deliveredRaw: deliveredRaw)))
    }

    /// The same frame with its object byte changed and the CRC recomputed.
    ///
    /// The full history answers with object `0x01` and the periodic search with `0x21`, and the
    /// record layout is identical byte for byte, so a `0x01` frame is derived from a `0x21` one:
    /// what it proves is that the decoder accepts the object.
    private func asFullHistoryObject(_ hex: String) -> [UInt8] {
        var frame = hexToBytes(hex)
        frame[objectTypeOffset] = ApexProtocol.HistoryOpcode.bolusHistory
        return crcMadeGood(frame)
    }

    func testAnAnswerWithARecordOfZerosAmongSoundOnesFlickersASoundAnswerDoesNot() throws {
        func read(_ requestedRaw: Int) throws -> ApexRead<ApexBolusRecord> {
            let frame = BolusRecordFrames.frame(minuteKey: minute, requestedRaw: requestedRaw, deliveredRaw: requestedRaw)
            return ApexRead(frame, try XCTUnwrap(ApexBolusRecord.decode(frame)))
        }
        let soundEntries = try (0..<10).map { _ in try read(16) }
        let sound = ApexJournalAnswer(soundEntries, recordCount: 128)
        XCTAssertFalse(sound.entries.contains { $0.record.flickers })
        let spoiltEntries = try (0..<10).map { try read($0 == 6 ? 0 : 16) }
        let spoilt = ApexJournalAnswer(spoiltEntries, recordCount: 128)
        XCTAssertTrue(spoilt.entries[6].record.flickers)
    }

    func testARecordWithoutADateFlickersWhateverItsAmounts() throws {
        // The blank cell the pump answered at the newest place right after a bolus, byte for byte.
        let blank = ApexResponseFrame(hexToBytes("aa 16 80 a3 21 00 00 00 00 00 00 3b 00 00 00 00 00 00 00 00 36 01"))
        let blankRecord = try XCTUnwrap(ApexBolusRecord.decode(blank))
        XCTAssertTrue(blankRecord.dateBroken)
        XCTAssertTrue(blankRecord.flickers)
        // A sound record of the same minute carries its date.
        XCTAssertFalse(try record(16, 16).dateBroken)
        // Asked for something and delivered nothing: a cell cut by zeros after the asked amount, as the
        // pump showed once; it flickers, the next read shows the record.
        XCTAssertTrue(try record(16, 0).flickers)
        // No month and day: it flickers whatever its amounts.
        var dated = BolusRecordFrames.frame(minuteKey: minute, requestedRaw: 16, deliveredRaw: 16).raw
        dated[6] = 0; dated[7] = 0; dated[8] = 0
        XCTAssertTrue(try XCTUnwrap(ApexBolusRecord.decode(ApexResponseFrame(dated))).flickers)
        // A cancel with no bolus running leaves 'asked 0, delivered 0.05' with its date: a real record, it does not flicker.
        XCTAssertFalse(try record(0, 2).flickers)
    }

    func testARecordOfTheFullHistoryScreenDecodesExactlyLikeThePeriodicSearch() throws {
        let fromSearch = try decode(cancelledBolus)
        let fromFullHistory = try XCTUnwrap(ApexBolusRecord.decode(singleFrame(asFullHistoryObject(cancelledBolus))))
        XCTAssertEqual(fromFullHistory, fromSearch)
    }

    func testACancelledBolusReportsWhatWasAskedForAndWhatWasDelivered() throws {
        let record = try decode(cancelledBolus)
        // The pump was asked for 10.0 U and stopped after 0.300 U.
        XCTAssertEqual(record.requestedUnits, 10.0, accuracy: 1e-9)
        XCTAssertEqual(record.deliveredUnits, 0.300, accuracy: 1e-9)
    }

    func testTheRecordCarriesTheTimeTheBolusStarted() throws {
        XCTAssertEqual(utcFields(try decode(cancelledBolus).clockSeconds), [2026, 8, 20, 13, 32, 59])
    }

    func testACompletedBolusDeliveredExactlyWhatWasAskedFor() throws {
        let record = try decode(completedBolus)
        XCTAssertEqual(record.requestedUnits, 1.15, accuracy: 1e-9)
        XCTAssertEqual(record.deliveredUnits, 1.15, accuracy: 1e-9)
    }

    func testACancelledExtendedBolusReportsTheExtendedPartOnly() throws {
        let record = try decode(cancelledExtendedBolus)
        // 3.400 U asked for as an extended bolus, cancelled after the pump's smallest step.
        XCTAssertEqual(record.requestedUnits, 0.0, accuracy: 1e-9)
        XCTAssertEqual(record.deliveredUnits, 0.0, accuracy: 1e-9)
        XCTAssertEqual(record.extendedRequestedUnits, 3.400, accuracy: 1e-9)
        XCTAssertEqual(record.extendedDeliveredUnits, 0.050, accuracy: 1e-9)
        XCTAssertEqual(record.totalDeliveredUnits, 0.050, accuracy: 1e-9)
        XCTAssertTrue(record.carriesExtendedPart)
    }

    func testACancelledDualBolusKeepsItsTwoPartsApart() throws {
        let record = try decode(cancelledDualBolus)
        // 2.000 U immediately and 1.000 U extended, cancelled after 0.450 U of the immediate part.
        XCTAssertEqual(record.requestedUnits, 2.000, accuracy: 1e-9)
        XCTAssertEqual(record.deliveredUnits, 0.450, accuracy: 1e-9)
        XCTAssertEqual(record.extendedRequestedUnits, 1.000, accuracy: 1e-9)
        XCTAssertEqual(record.extendedDeliveredUnits, 0.0, accuracy: 1e-9)
        XCTAssertEqual(record.totalDeliveredUnits, 0.450, accuracy: 1e-9)
        XCTAssertTrue(record.carriesExtendedPart)
    }

    func testAStandardBolusCarriesNoExtendedPart() throws {
        let record = try decode(completedBolus)
        XCTAssertEqual(record.extendedRequestedUnits, 0.0, accuracy: 1e-9)
        XCTAssertEqual(record.extendedDeliveredUnits, 0.0, accuracy: 1e-9)
        XCTAssertFalse(record.carriesExtendedPart)
    }

    func testTheRecordCountNeverClosesAnAnswerThePumpCutShort() {
        // Eleven records stored, ten sent: the last frame of the burst still looks unfinished, so
        // a read that only trusted the count would wait for a frame that never comes.
        let frame = singleFrame(hexToBytes(tenthOfEleven))
        XCTAssertEqual(frame.recordCount, 11)
        XCTAssertEqual(frame.recordIndex, 9)
        XCTAssertFalse(frame.isLastRecord)
    }

    func testRecordsCarryTheirPositionInTheHistory() throws {
        XCTAssertEqual(try decode(cancelledBolus).index, 0)
        XCTAssertEqual(try decode(completedBolus).index, 1)
    }

    func testADoseIsRoundedUpToTheStepOfItsSize() {
        // Below 1 U every raw unit is a step.
        XCTAssertEqual(ApexBolusRecord.roundedUpToStep(39), 39)
        // From 1 U to 15 U the step is two raw units: asked 2.625 U (105), given 2.65 U (106).
        XCTAssertEqual(ApexBolusRecord.roundedUpToStep(105), 106)
        XCTAssertEqual(ApexBolusRecord.roundedUpToStep(600), 600)
        // Above 15 U the step is four raw units.
        XCTAssertEqual(ApexBolusRecord.roundedUpToStep(601), 604)
    }

    /// The pump's latest-bolus answer at the 2026-12-14 03:25 reconciliation break, as logged:
    /// the newest record is the 03:23 SMB, the next eight are 12.12 afternoon, the last is a spliced cell stamped 14:57:59.
    func testTheAnswerOf20261214Decode() throws {
        let newest = try XCTUnwrap(ApexBolusRecord.decode(ApexResponseFrame(hexToBytes(
            "AA 16 80 A3 21 00 1A 0C 0E 03 17 3B 07 00 07 00 00 00 00 00 2A 9A"))))
        XCTAssertEqual(newest.clockSeconds, UtcClock.seconds(year: 2026, month: 12, day: 14, hour: 3, minute: 23, second: 59))
        XCTAssertEqual(newest.requestedUnits, 0.175, accuracy: 1e-9)
        XCTAssertEqual(newest.deliveredUnits, 0.175, accuracy: 1e-9)

        let december12 = try XCTUnwrap(ApexBolusRecord.decode(ApexResponseFrame(hexToBytes(
            "AA 16 80 A3 21 01 1A 0C 0C 11 03 3B 05 00 05 00 00 00 00 00 8D 5E"))))
        XCTAssertEqual(december12.clockSeconds, UtcClock.seconds(year: 2026, month: 12, day: 12, hour: 17, minute: 3, second: 59))

        let spliced = try XCTUnwrap(ApexBolusRecord.decode(ApexResponseFrame(hexToBytes(
            "AA 16 80 A3 21 09 1A 0C 0C 0E 39 3B 7F 00 80 00 00 00 00 00 59 9D"))))
        XCTAssertEqual(spliced.requestedUnits, 3.175, accuracy: 1e-9)
        XCTAssertEqual(spliced.deliveredUnits, 3.2, accuracy: 1e-9)
        XCTAssertFalse(spliced.dateBroken)
    }
}
