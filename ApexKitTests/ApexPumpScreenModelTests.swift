import ApexCore
import Combine
import XCTest
@testable import ApexKit

final class ApexPumpScreenModelTests: XCTestCase {

    func testReadingUnchangedStatePublishesNothing() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        let model = ApexPumpScreenModel(manager)
        // Two `open()` calls below, so close twice to balance them and stop the timer.
        defer {
            model.close()
            model.close()
        }

        var publications = 0
        let cancellable = model.objectWillChange.sink { publications += 1 }
        defer { cancellable.cancel() }

        // Init already read once; a second read of the same pump state must not republish.
        model.open()
        XCTAssertEqual(publications, 0)

        // A genuine change still publishes, so the zero above is not vacuous.
        let status = ApexStatusV1(
            activeProfileIndex: 0, clockSeconds: 0, reservoirUnits: 161.9, deliveredTodayUnits: 0,
            lastStop: nil, tbrElapsedMinutes: 0, scheduledBasalRate: 0.65, suspended: false,
            locked: false, tbrActive: false, tbrRate: 0, tbrMode: 0, activeAlarmCodes: [],
            tbrDurationMinutes: 0, batteryBars: 2
        )
        manager.driver.pumpState.applyStatus(status, raw: [], readAtMs: 1_000)
        model.open()
        XCTAssertGreaterThan(publications, 0)
    }

    func testDeepLoggingStartsOffAndTogglePersistsToManagerState() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        let model = ApexPumpScreenModel(manager)
        defer {
            model.close()
            model.close()
        }

        XCTAssertFalse(model.deepLogging)
        model.setDeepLogging(true)
        XCTAssertTrue(manager.settings.state.deepLogging)
        XCTAssertTrue(model.deepLogging)
    }
}
