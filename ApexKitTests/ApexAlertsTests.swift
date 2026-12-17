import ApexCore
import LoopKit
import XCTest
@testable import ApexKit

final class ApexAlertsTests: XCTestCase {

    func testBackgroundContentCarriesNoDose() throws {
        let alerts = ApexAlerts()
        var issued: LoopKit.Alert?
        alerts.issue = { issued = $0 }

        alerts.notice(.init(.oursNoRecord, units: 2.35, atMs: 0))

        let alert = try XCTUnwrap(issued)
        XCTAssertFalse(alert.backgroundContent.body.contains("2.350"))
        XCTAssertFalse(alert.backgroundContent.body.contains("U"))
        XCTAssertEqual(alert.foregroundContent?.body.contains("2.350 U"), true)
    }

    func testEveryAlertKindHasNeutralBackground() throws {
        let alerts = ApexAlerts()
        var issued: [LoopKit.Alert] = []
        alerts.issue = { issued.append($0) }

        alerts.pumpAlarm(code: 99)
        alerts.post(.limitsBelowHost, detail: "The pump limit is 2.350 U/h.", urgent: false)
        alerts.accountOpened()

        XCTAssertEqual(issued.count, 3)
        for alert in issued {
            XCTAssertEqual(alert.backgroundContent.body, "Tap to open Apex.")
            XCTAssertEqual(alert.backgroundContent.title, alert.foregroundContent?.title)
        }
        XCTAssertTrue(issued[0].foregroundContent?.body.contains("alarm code 99") ?? false)
        XCTAssertTrue(issued[1].foregroundContent?.body.contains("2.350 U/h") ?? false)
        XCTAssertTrue(issued[2].foregroundContent?.body.contains("could not settle") ?? false)
    }

    func testPumpAlarmScreenDescriptor() {
        XCTAssertEqual(ApexPumpAlarm(code: 3).screenTitle, "Button error")
        XCTAssertEqual(ApexPumpAlarm(code: 5).screenTitle, "Pump battery depleted")
        XCTAssertEqual(ApexPumpAlarm(code: 13).screenTitle, "Reservoir empty")
        XCTAssertEqual(ApexPumpAlarm(code: 14).screenTitle, "Daily limit reached")
        XCTAssertEqual(ApexPumpAlarm(code: 8).screenTitle, "Alarm code 8")
        XCTAssertEqual(ApexPumpAlarm(code: 1).screenTitle, "Alarm code 1")
        XCTAssertEqual(ApexPumpAlarm(code: 2).screenTitle, "Alarm code 2")

        XCTAssertEqual(ApexPumpAlarm(code: 5).severity, .critical)
        XCTAssertEqual(ApexPumpAlarm(code: 13).severity, .critical)
        XCTAssertEqual(ApexPumpAlarm(code: 3).severity, .attention)
        XCTAssertEqual(ApexPumpAlarm(code: 14).severity, .attention)
        XCTAssertEqual(ApexPumpAlarm(code: 8).severity, .attention)
        XCTAssertEqual(ApexPumpAlarm(code: 1).severity, .attention)
        XCTAssertEqual(ApexPumpAlarm(code: 2).severity, .attention)

        // Alert strings are untouched by the screen descriptor.
        XCTAssertEqual(ApexPumpAlarm(code: 13).title, "Apex: reservoir empty")
        XCTAssertEqual(ApexPumpAlarm(code: 13).body, "Change the reservoir now.")
    }
}
