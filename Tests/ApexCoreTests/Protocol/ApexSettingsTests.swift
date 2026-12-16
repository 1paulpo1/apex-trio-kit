import XCTest
@testable import ApexCore

/// Reads the settings block out of a Status V1 frame and checks every field.
///
/// The frame is that of a suspended pump, the same bytes `ApexStatusV1Tests` decodes the pump state from.
final class ApexSettingsTests: XCTestCase {

    private let alarmDuration = ApexSettings.alarmDurationNormal

    private func decoded(alarmDuration: Int? = nil) throws -> ApexSettings {
        try XCTUnwrap(ApexSettings.decode(singleFrame(hexToBytes(Frames.suspendedStatusV1)), alarmDuration: alarmDuration ?? self.alarmDuration))
    }

    func testTheLimitsAreReadOnTheDoseScale() throws {
        // The maximum basal is 2.5 U/h, raw 100, and the maximum bolus 6.0 U, raw 240.
        XCTAssertEqual(try decoded().maxBasalRaw, 100)
        XCTAssertEqual(try decoded().maxBolusRaw, 240)
    }

    func testTheLowInsulinThresholdsAreReadInUnitsAndHalfHours() throws {
        // 35 U, raw 0x23; five hours, raw 0x0A half hours.
        XCTAssertEqual(try decoded().lowInsulinUnits, 35)
        XCTAssertEqual(try decoded().lowInsulinHalfHours, 10)
    }

    func testTheLowInsulinUnitsRangeIsThePumpMenuRange() {
        XCTAssertEqual(ApexSettings.lowInsulinUnitsRange, 5...50)
    }

    func testScreenTimeoutOptionsAreThePumpMenuValues() {
        XCTAssertEqual(
            ApexSettings.screenTimeoutOptions.map { "\($0.seconds)=\($0.raw)" },
            ["15=150", "30=300", "60=600", "180=1800"]
        )
    }

    func testChangingLowInsulinUnitsLeavesTheTimeAlone() throws {
        let current = try decoded()
        let wanted = try XCTUnwrap(current.changing { $0.lowInsulinUnits = 12 })
        XCTAssertEqual(wanted.lowInsulinUnits, 12)
        XCTAssertEqual(wanted.lowInsulinHalfHours, current.lowInsulinHalfHours)
    }

    func testTheDailyDoseLimitMatchesTheClient() throws {
        XCTAssertTrue(try decoded().dailyLimitEnabled)
        XCTAssertEqual(try decoded().dailyLimitUnits, 250)
    }

    func testTheScreenTimeoutIsReadAsTenthsOfASecond() throws {
        // 60 s, raw 600.
        XCTAssertEqual(try decoded().screenTimeoutRaw, 600)
    }

    func testTheSwitchesAreReadOneStatusByteEach() throws {
        let settings = try decoded()
        XCTAssertTrue(settings.lowBolusSpeed)
        XCTAssertTrue(settings.keypadLock)
        XCTAssertTrue(settings.autoOff)
        XCTAssertEqual(settings.autoOffHours, 1)
        XCTAssertEqual(settings.brightnessLevel, 4)
        XCTAssertFalse(settings.basalPatterns)
        XCTAssertTrue(settings.english)
        XCTAssertEqual(settings.alarmSignalType, ApexSettings.alarmTypeVibration)
    }

    func testTheBolusTypeBitsAreShiftedBackDown() throws {
        // Status carries the payload byte doubled: payload 02, reminder on and extended off,
        // reads back as 04.
        let settings = try decoded()
        XCTAssertFalse(settings.extendedBolusAllowed)
        XCTAssertTrue(settings.bgReminder)
    }

    func testTheAlarmDurationIsWhatTheCallerRememberedThePumpDoesNotReportIt() throws {
        XCTAssertEqual(try decoded().alarmDuration, alarmDuration)
        XCTAssertEqual(try decoded(alarmDuration: ApexSettings.alarmDurationShort).alarmDuration, ApexSettings.alarmDurationShort)
    }

    func testWhatWasReadEncodesBackToThePayloadThatWouldHaveWrittenIt() throws {
        let payload = try decoded().toPayload()
        XCTAssertEqual(payload.count, ApexSettings.Payload.payloadLength)
        XCTAssertEqual(payload, [
            // low bolus speed, keypad lock, auto off, daily dose limit and English
            0x67,
            0x01,       // vibration
            0x04,       // brightness 80 %
            0x01,       // auto off after one hour
            0x23,       // low insulin at 35 U
            0x0A,       // low insulin five hours ahead
            0x02,       // blood glucose reminder on, extended bolus off
            0x01,       // normal alarm duration, the remembered value
            0x58, 0x02, // screen timeout 60.0 s
            0xFA, 0x00, // daily dose limit 250 U
            0x64, 0x00, // maximum basal 2.5 U/h
            0xF0, 0x00  // maximum bolus 6.0 U
        ])
    }

    func testAReadBackThatDiffersOnlyInTheAlarmDurationStillCountsAsAMatch() throws {
        var wanted = try decoded()
        wanted.alarmDuration = ApexSettings.alarmDurationLong
        XCTAssertTrue(wanted.mirroredFieldsMatch(try decoded()))
        wanted.maxBolusRaw = 320
        XCTAssertFalse(wanted.mirroredFieldsMatch(try decoded()))
    }

    func testChangingOneSafeFieldLeavesEveryOtherFieldAlone() throws {
        let current = try decoded()
        let changes: [(String, (inout ApexSettings) -> Void)] = [
            ("signal", { $0.alarmSignalType = ApexSettings.alarmTypeBoth }),
            ("duration", { $0.alarmDuration = ApexSettings.alarmDurationShort }),
            ("brightness", { $0.brightnessLevel = 5 }),
            ("auto off", { $0.autoOff = false }),
            ("auto off hours", { $0.autoOffHours = 8 }),
            ("low reservoir units", { $0.lowInsulinUnits = 12 }),
            ("screen off", { $0.screenTimeoutRaw = 150 }),
            ("language", { $0.english = false }),
            ("keypad lock", { $0.keypadLock = false })
        ]
        for (name, change) in changes {
            let wanted = try XCTUnwrap(current.changing(change), name)
            var expected = current
            change(&expected)
            XCTAssertEqual(wanted, expected, name)
        }
    }

    func testChangingNothingIsNoChange() throws {
        XCTAssertNil(try decoded().changing { _ in })
    }

    func testChangingOnlyTheAlarmDurationIsStillAChange() throws {
        let current = try decoded()
        let wanted = try XCTUnwrap(current.changing { $0.alarmDuration = ApexSettings.alarmDurationShort })
        XCTAssertNotEqual(wanted, current)
        XCTAssertEqual(wanted.alarmDuration, ApexSettings.alarmDurationShort)
        // The pump does not report duration, so this helper says they match; `changing` must not use it.
        XCTAssertTrue(wanted.mirroredFieldsMatch(current))
    }
}
