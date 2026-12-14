import ApexCore
import Combine
import Foundation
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

    private func screenModelHarness() -> (manager: ApexPumpManager, model: ApexPumpScreenModel, baseSettings: ApexSettings) {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        let baseSettings = ApexSettings(
            lowBolusSpeed: false,
            keypadLock: true,
            autoOff: true,
            basalPatterns: false,
            dailyLimitEnabled: true,
            english: true,
            alarmSignalType: ApexSettings.alarmTypeVibration,
            brightnessLevel: 0,
            autoOffHours: 4,
            lowInsulinUnits: 35,
            lowInsulinHalfHours: 10,
            extendedBolusAllowed: false,
            bgReminder: true,
            alarmDuration: ApexSettings.alarmDurationNormal,
            screenTimeoutRaw: 150,
            dailyLimitUnits: 250,
            maxBasalRaw: 100,
            maxBolusRaw: 240
        )
        let status = ApexStatusV1(
            activeProfileIndex: 0, clockSeconds: 0, reservoirUnits: 161.9, deliveredTodayUnits: 0,
            lastStop: nil, tbrElapsedMinutes: 0, scheduledBasalRate: 0.65, suspended: false,
            locked: false, tbrActive: false, tbrRate: 0, tbrMode: 0, activeAlarmCodes: [],
            tbrDurationMinutes: 0, batteryBars: 2
        )
        manager.driver.pumpState.applyStatus(status, raw: [], readAtMs: 1_000, settings: baseSettings)
        let model = ApexPumpScreenModel(manager)
        return (manager: manager, model: model, baseSettings: baseSettings)
    }

    /// The model's settings completion hops to the main queue; enqueueing behind it and waiting
    /// flushes that hop (main-queue work runs in order).
    private func flushMainQueue() {
        let flushed = expectation(description: "main queue flushed")
        DispatchQueue.main.async { flushed.fulfill() }
        wait(for: [flushed], timeout: 5)
    }

    @MainActor
    func testAChangeDuringABusyWriteIsAppliedAfterTheFirstCompletes() {
        let harness = screenModelHarness()
        var completions: [(ApexFailure?) -> Void] = []
        var applied: [ApexSettings] = []
        harness.model.settingsWriter = { change, completion in
            var copy = harness.baseSettings
            change(&copy)
            applied.append(copy)
            completions.append(completion)
        }
        XCTAssertEqual(harness.model.settings, harness.baseSettings)
        XCTAssertTrue(harness.model.canChangeSettings)

        harness.model.changeSettings { $0.lowInsulinUnits = 10 }
        harness.model.changeSettings { $0.brightnessLevel = 2 } // during busy: queued, not dropped
        harness.model.changeSettings { $0.lowInsulinUnits = 20 } // same field again: latest wins

        XCTAssertEqual(completions.count, 1) // still one write in flight
        XCTAssertEqual(harness.model.settings?.lowInsulinUnits, 20) // optimistic overlay shows pending
        XCTAssertEqual(harness.model.settings?.brightnessLevel, 2)
        XCTAssertTrue(harness.model.settingsBusy)

        // A read while busy must not clobber the overlay with the pump's (stale) settings.
        harness.model.open()
        harness.model.close()
        XCTAssertEqual(harness.model.settings?.lowInsulinUnits, 20)
        XCTAssertEqual(harness.model.settings?.brightnessLevel, 2)

        completions[0](nil) // first write succeeds (dispatched to main in changeSettings completion path)
        flushMainQueue()
        XCTAssertEqual(completions.count, 2) // queued change applied next
        XCTAssertEqual(applied.last?.lowInsulinUnits, 20)
        XCTAssertEqual(applied.last?.brightnessLevel, 2)
        XCTAssertTrue(harness.model.settingsBusy)

        completions[1](nil)
        flushMainQueue()
        XCTAssertFalse(harness.model.settingsBusy)
        XCTAssertNil(harness.model.settingsError)
    }

    @MainActor
    func testAChangeDuringABusyWriteThatFailsIsDroppedWithTheErrorShown() {
        let harness = screenModelHarness()
        var completions: [(ApexFailure?) -> Void] = []
        var applied: [ApexSettings] = []
        harness.model.settingsWriter = { change, completion in
            var copy = harness.baseSettings
            change(&copy)
            applied.append(copy)
            completions.append(completion)
        }

        harness.model.changeSettings { $0.lowInsulinUnits = 10 }
        harness.model.changeSettings { $0.brightnessLevel = 2 } // queued behind the first write
        XCTAssertEqual(completions.count, 1)
        XCTAssertEqual(applied.count, 1)

        let failure = ApexFailure("Sentinel settings failure")
        completions[0](failure)
        flushMainQueue()

        XCTAssertEqual(harness.model.settingsError, failure.text)
        XCTAssertFalse(harness.model.settingsBusy)
        XCTAssertEqual(completions.count, 1) // no second writer call: the queued change is dropped, visibly
        XCTAssertEqual(applied.count, 1)
        XCTAssertEqual(harness.model.settings, harness.baseSettings) // display reverts to the pump's settings
    }

    @MainActor
    func testAQueuedSettingsWriteThatFailsShowsTheErrorAndRevertsToThePumpSettingsIncludingTheFirstWrite() {
        let harness = screenModelHarness()
        var completions: [(ApexFailure?) -> Void] = []
        var applied: [ApexSettings] = []
        harness.model.settingsWriter = { change, completion in
            var copy = harness.baseSettings
            change(&copy)
            applied.append(copy)
            completions.append(completion)
        }

        harness.model.changeSettings { $0.lowInsulinUnits = 10 }
        harness.model.changeSettings { $0.brightnessLevel = 2 } // queued behind the first write
        XCTAssertEqual(completions.count, 1)

        completions[0](nil) // first write succeeds, the queued write starts next
        flushMainQueue()
        XCTAssertEqual(completions.count, 2)
        XCTAssertEqual(applied.last?.brightnessLevel, 2)
        XCTAssertEqual(harness.model.settings?.brightnessLevel, 2) // optimistic overlay for the queued write

        // The pump now reports the first write landed (the read-back the driver confirmed
        // with); a read while the queued write is busy still shows the overlay.
        let status = ApexStatusV1(
            activeProfileIndex: 0, clockSeconds: 0, reservoirUnits: 161.9, deliveredTodayUnits: 0,
            lastStop: nil, tbrElapsedMinutes: 0, scheduledBasalRate: 0.65, suspended: false,
            locked: false, tbrActive: false, tbrRate: 0, tbrMode: 0, activeAlarmCodes: [],
            tbrDurationMinutes: 0, batteryBars: 2
        )
        harness.manager.driver.pumpState.applyStatus(status, raw: [], readAtMs: 2_000, settings: applied[0])
        harness.model.open()
        harness.model.close()
        XCTAssertEqual(harness.model.settings?.brightnessLevel, 2)

        let failure = ApexFailure("Sentinel queued-write failure")
        completions[1](failure) // the queued write is refused at apply time (e.g. a new blocker)
        flushMainQueue()

        XCTAssertEqual(harness.model.settingsError, failure.text)
        XCTAssertFalse(harness.model.settingsBusy)
        XCTAssertEqual(completions.count, 2) // no third writer call
        XCTAssertEqual(harness.model.settings, applied[0]) // reverts to the pump's settings, first write included
        XCTAssertEqual(harness.model.settings?.lowInsulinUnits, 10)
        XCTAssertEqual(harness.model.settings?.brightnessLevel, 0)
    }

    func testControlsStayEnabledWhileSettingsAreBusy() {
        let harness = screenModelHarness()
        XCTAssertTrue(harness.model.canChangeSettings)

        harness.model.settingsBusy = true
        XCTAssertTrue(harness.model.canChangeSettings) // busy writing is not a blocker any more

        harness.model.settingsBusy = false
        harness.model.isSuspended = true
        XCTAssertFalse(harness.model.canChangeSettings) // existing blockers unchanged
    }
}
