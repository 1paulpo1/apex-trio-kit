import XCTest
@testable import ApexCore

/// Decodes the last finished temporary basal, object `0x0B`.
///
/// The frames are fed through the real parser, so their check bytes are verified too.
///
/// Two fields carry the whole value of this object, and each has its own tests below: the end clock,
/// which is what keeps a temporary basal from being recorded as having run until the poll that
/// noticed it was over, and the result byte, which is the only signal on the wire that somebody
/// stopped one by hand.
final class ApexFinishedTbrTests: XCTestCase {

    /// 2.000 U/h for 30 min from 2026-08-23 17:38, ran to its end, 0.975 U given.
    private let completed =
        "AA 22 00 A3 0B 00 01 1A 08 17 11 26 00 1A 08 17 11 26 00 01 02 00 50 00 1A 08 17 12 09 00 27 00 15 34"

    /// Cancelled on the pump's keypad, 2026-08-23 23:25 to 23:34:14, 0.275 U given.
    ///
    /// Its first start clock is all zero and the second holds the start.
    private let cancelledOnPump =
        "AA 22 00 A3 0B 00 02 00 00 00 00 00 00 1A 08 17 17 19 00 01 03 00 50 00 1A 08 17 17 22 0E 0B 00 3E BA"

    /// 4.000 U/h stopped by a command a minute after it started, 0.025 U given.
    private let cancelledByCommand =
        "AA 22 00 A3 0B 00 03 1A 08 14 0F 1F 00 1A 08 14 0F 1F 00 01 04 00 A0 00 1A 08 14 0F 20 00 01 00 13 09"

    /// Stopped by a command having delivered nothing at all.
    private let nothingGiven =
        "AA 22 00 A3 0B 00 03 1A 08 16 16 0C 00 1A 08 16 16 0C 00 01 04 00 00 00 1A 08 16 16 24 00 00 00 C0 40"

    private func decode(_ hex: String) -> ApexFinishedTbr? {
        ApexFinishedTbr.decode(singleFrame(hexToBytes(hex)))
    }

    func testATemporaryBasalThatRanItsCourseDecodesWhole() throws {
        let record = try XCTUnwrap(decode(completed))
        XCTAssertTrue(record.completed)
        XCTAssertEqual(record.resultText, "ran to its end")
        XCTAssertEqual(try XCTUnwrap(record.rate), 2.000, accuracy: 1e-9)
        XCTAssertNil(record.percent)
        XCTAssertEqual(record.durationMinutes, 30)
        XCTAssertEqual(record.deliveredUnits, 0.975, accuracy: 1e-9)
    }

    func testTheEndIsTheMomentItEndedNotTheMomentWeLooked() throws {
        let record = try XCTUnwrap(decode(completed))
        // Started 17:38, ran 30 minutes, ended 18:09. This is the field that makes the difference
        // between a temporary basal recorded as it ran and one recorded up to a poll interval long.
        XCTAssertEqual(utcFields(record.startClockSeconds), [2026, 8, 23, 17, 38, 0])
        XCTAssertEqual(utcFields(record.endClockSeconds), [2026, 8, 23, 18, 9, 0])
    }

    func testAnEndClockCarriesSecondsAndTheyAreKept() throws {
        // The worked examples of this object all happen to fall on whole minutes. This one does
        // not, and truncating it would put the end fourteen seconds early every time.
        let record = try XCTUnwrap(decode(cancelledOnPump))
        XCTAssertEqual(utcFields(record.endClockSeconds), [2026, 8, 23, 23, 34, 14])
    }

    func testATemporaryBasalStoppedByHandSaysSo() throws {
        let record = try XCTUnwrap(decode(cancelledOnPump))
        XCTAssertEqual(record.resultText, "cancelled on the pump")
        XCTAssertFalse(record.completed)
        // Started for 45 minutes at 2.000 U/h and stopped after nine, so 0.275 U went in rather
        // than the 1.500 U the duration would suggest. The pump's figure needs no reconstruction.
        XCTAssertEqual(record.durationMinutes, 45)
        XCTAssertEqual(record.deliveredUnits, 0.275, accuracy: 1e-9)
    }

    func testTheSecondStartClockIsUsedWhenThePumpLeavesTheFirstEmpty() throws {
        // The same trap object 0x0A has: the pump sometimes fills only the second copy. Read from
        // the first, this record starts in 1999.
        let record = try XCTUnwrap(decode(cancelledOnPump))
        XCTAssertEqual(utcFields(record.startClockSeconds), [2026, 8, 23, 23, 25, 0])
    }

    func testATemporaryBasalACommandStoppedIsToldFromOneStoppedByHand() throws {
        // Which matters because only one of the two means a person walked up to the pump.
        XCTAssertEqual(try XCTUnwrap(decode(cancelledByCommand)).resultText, "cancelled by a command")
    }

    func testATemporaryBasalThatDeliveredNothingIsStillARecord() throws {
        let record = try XCTUnwrap(decode(nothingGiven))
        XCTAssertEqual(try XCTUnwrap(record.rate), 0.0, accuracy: 1e-9)
        XCTAssertEqual(record.deliveredUnits, 0.0, accuracy: 1e-9)
        XCTAssertEqual(record.resultText, "cancelled by a command")
    }

    func testRefusesAFrameOfAnotherObject() {
        // Object 0x0A, the running command. It carries a start and a rate too, in other places.
        XCTAssertNil(decode(Frames.runningTbr))
    }

    func testTheWholeFrameOfZerosIsNothingFinishedSinceAReset() {
        var zeros = [UInt8](repeating: 0, count: ApexFinishedTbr.frameSize)
        zeros[0] = ApexResponseFrame.marker
        zeros[1] = UInt8(ApexFinishedTbr.frameSize)
        zeros[3] = ApexProtocol.modeHistory
        zeros[4] = ApexProtocol.ReadOpcode.tbrFinished
        XCTAssertNil(ApexFinishedTbr.decode(singleFrame(crcMadeGood(zeros))))
    }
}
