import XCTest
@testable import ApexCore

/// Decodes the last temporary basal command, object `0x0A`.
///
/// The one field the driver could not get anywhere else is the start time, so that is what most of
/// these pin down. The rest guard the rate field, which is two different quantities depending on the
/// mode byte before it.
final class ApexTbrStatusTests: XCTestCase {

    /// The answer of a pump that had no temporary basal command since it was reset.
    private let noCommandSinceReset = hexToBytes("aa 1c 00 a3 0a 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 fd fa")

    private let runningTbr = hexToBytes(Frames.runningTbr)

    /// 0.625 U/h for 105 minutes started on the pump's keypad at 17:30:30 while another
    /// temporary basal was already running.
    ///
    /// The first start clock is all zero and the second holds the start.
    private let keypadTbrOverRunning = hexToBytes("""
        AA 1C 00 A3 0A 00 00 00 00 00 00 00 00 1A 09 02
        11 1E 1E 01 07 00 19 00 00 00 8B 9F
        """)

    /// A temporary basal of 111 % for 75 minutes started at 11:36:00, with one raw unit delivered.
    ///
    /// The mode byte at payload 13 is `00`, and the field an absolute command uses for the rate
    /// holds 111 here: the percentage itself, not a rate on the 0.025 scale.
    private let percentageTbr = withCrc(hexToBytes("""
        AA 1C 00 A3 0A 00 1A 09 03 0B 24 00 00 1A 09 03
        0B 24 00 00 05 00 6F 00 01 00
        """))

    /// The shape of an answer with nothing running: the object, but no record behind it.
    private let noTbr = withCrc([ApexResponseFrame.marker, 0x0A, 0x00, 0xA3, 0x0A, 0x00, 0x00, 0x00])

    /// Offset of the object type byte inside a response frame.
    private let objectTypeOffset = 4

    private func decode(_ bytes: [UInt8]) -> ApexTbrStatus? {
        ApexTbrStatus.decode(singleFrame(bytes))
    }

    func testTheRateMatchesWhatThePumpDisplayed() throws {
        let status = try XCTUnwrap(decode(runningTbr))
        XCTAssertEqual(try XCTUnwrap(status.rate), 4.000, accuracy: 1e-9)
        // An absolute command has no percentage to report, and saying so is the whole point of
        // splitting the field: a caller cannot pick the wrong one up by accident.
        XCTAssertNil(status.percent)
    }

    // The pump's other temporary basal mode, which its keypad offers and this driver never sends

    func testAPercentageTemporaryBasalIsNotPassedOffAsARate() throws {
        let status = try XCTUnwrap(decode(percentageTbr))
        // Raw 111 in the same two bytes an absolute command puts its rate in. Read on the 0.025
        // scale that is 2.775 U/h, nearly three times what the pump is really doing.
        XCTAssertEqual(status.percent, 111)
        XCTAssertNil(status.rate)
    }

    func testEverythingElseInAPercentageRecordDecodesAsUsual() throws {
        let status = try XCTUnwrap(decode(percentageTbr))
        XCTAssertEqual(status.durationMinutes, 75)
        XCTAssertEqual(status.deliveredUnits, 0.025, accuracy: 1e-9)
        XCTAssertEqual(utcFields(status.startClockSeconds), [2026, 9, 3, 11, 36, 0])
    }

    func testLogsSayWhichOfTheTwoQuantitiesThePumpWasGiven() throws {
        // The unit is the difference between the two records, so a log line that dropped it would
        // be the same mistake in prose.
        XCTAssertEqual(try XCTUnwrap(decode(percentageTbr)).amountAsked, "111 %")
        XCTAssertEqual(try XCTUnwrap(decode(runningTbr)).amountAsked, "4.0 U/h")
    }

    func testTheDurationIsReadInStepsOfFifteenMinutes() throws {
        // Raw 4 in the frame, so an hour: the duration counts quarter hours.
        XCTAssertEqual(try XCTUnwrap(decode(runningTbr)).durationMinutes, 60)
    }

    func testNothingHasBeenDeliveredYetJustAfterTheStart() throws {
        XCTAssertEqual(try XCTUnwrap(decode(runningTbr)).deliveredUnits, 0.0, accuracy: 1e-9)
    }

    func testTheStartClockIsDecodedWhichIsTheWholePointOfThisObject() throws {
        XCTAssertEqual(utcFields(try XCTUnwrap(decode(runningTbr)).startClockSeconds), [2026, 8, 20, 15, 31, 0])
    }

    func testAnEmptyFirstStartClockFallsBackToTheCopyThatIsFilled() throws {
        let status = try XCTUnwrap(decode(keypadTbrOverRunning))
        XCTAssertEqual(utcFields(status.startClockSeconds), [2026, 9, 2, 17, 30, 30])
        // The rest of the frame decodes as usual: this is a whole record, not a damaged one.
        XCTAssertEqual(try XCTUnwrap(status.rate), 0.625, accuracy: 1e-9)
        XCTAssertEqual(status.durationMinutes, 105)
    }

    func testTheStartIsAKeyInWholeSeconds() throws {
        XCTAssertEqual(try XCTUnwrap(decode(runningTbr)).startClockSeconds % 60, 0)
    }

    func testARecordCountOfZeroDoesNotMeanNothingIsRunning() {
        // The frame carries count 0 and a full record, which is why the decoder goes by
        // size. Reading the count as "nothing running" would lose every pump-started temporary
        // basal there is.
        let frame = singleFrame(runningTbr)
        XCTAssertEqual(frame.recordCount, 0)
        XCTAssertNotNil(ApexTbrStatus.decode(frame))
    }

    func testAShortAnswerIsNothingRunningRatherThanARecordOfZeroes() {
        XCTAssertNil(decode(noTbr))
    }

    func testTheWholeFrameOfZerosIsNoCommandSinceAResetAnAnswerAndNotASilence() {
        let frame = singleFrame(noCommandSinceReset)
        XCTAssertNil(ApexTbrStatus.decode(frame))
        XCTAssertTrue(ApexTbrStatus.isNone(frame))
        XCTAssertFalse(ApexTbrStatus.isNone(singleFrame(runningTbr)))
    }

    func testAnotherObjectIsNotDecodedAsATemporaryBasal() {
        var other = runningTbr
        other[objectTypeOffset] = ApexProtocol.ReadOpcode.statusV2
        XCTAssertNil(decode(crcMadeGood(other)))
    }
}
