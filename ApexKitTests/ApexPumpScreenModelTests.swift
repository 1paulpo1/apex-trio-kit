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

    func testDeepLoggingStartsOffAndTogglePersistsToManagerState() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        let model = ApexPumpScreenModel(manager)
        defer { model.close() }

        XCTAssertFalse(model.deepLogging)
        model.setDeepLogging(true)
        XCTAssertTrue(manager.settings.state.deepLogging)
        XCTAssertTrue(model.deepLogging)
    }

    func testReadingResyncsSettingsFieldsChangedBehindTheModel() {
        var state = ApexManagerState()
        state.heartbeatPeriod = 3
        state.tracePublicInLog = true
        state.deepLogging = true
        let manager = ApexPumpManager(state: state, passwords: ApexMemoryPasswordStore())
        let model = ApexPumpScreenModel(manager)
        defer { model.close() }
        // Init seeding already reflects the pre-set state for the two Bools.
        XCTAssertTrue(model.tracePublicInLog)
        XCTAssertTrue(model.deepLogging)
        // Change all three behind the model, then read() must re-sync them.
        manager.settings.update {
            $0.heartbeatPeriod = 6
            $0.tracePublicInLog = false
            $0.deepLogging = false
        }
        model.open()
        XCTAssertEqual(model.heartbeatPeriod, 6)
        XCTAssertFalse(model.tracePublicInLog)
        XCTAssertFalse(model.deepLogging)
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
    func testBolusSpeedAndScreenTimeoutChangesReachTheWriterWithOnlyTheirFieldChanged() {
        let harness = screenModelHarness()
        var completions: [(ApexFailure?) -> Void] = []
        var applied: [ApexSettings] = []
        harness.model.settingsWriter = { change, completion in
            var copy = harness.baseSettings
            change(&copy)
            applied.append(copy)
            completions.append(completion)
        }

        harness.model.changeSettings { $0.lowBolusSpeed = true }
        XCTAssertEqual(completions.count, 1)
        var expected = harness.baseSettings
        expected.lowBolusSpeed = true
        XCTAssertEqual(applied.last, expected)

        completions[0](nil)
        flushMainQueue()

        harness.model.changeSettings { $0.screenTimeoutRaw = 1800 }
        XCTAssertEqual(completions.count, 2)
        expected = harness.baseSettings
        expected.screenTimeoutRaw = 1800
        XCTAssertEqual(applied.last, expected)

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

    func testConnectionSummaryPrecedence() {
        // The ladder: neither connected nor connecting -> not connected; connecting next; stale
        // (initialized only) beats the updated age; fresh shows the age.
        var summary = ApexPumpScreenModel.connectionSummary(
            linkConnected: false, linkConnecting: false, initialized: true, stale: true, ageSeconds: 600
        )
        XCTAssertEqual(summary.category, .notConnected)
        XCTAssertEqual(summary.statusText, "Not connected")
        XCTAssertNil(summary.detailText)
        XCTAssertEqual(summary.text, "Not connected")

        summary = ApexPumpScreenModel.connectionSummary(
            linkConnected: false, linkConnecting: false, initialized: false, stale: false, ageSeconds: nil
        )
        XCTAssertEqual(summary.category, .notConnected)
        XCTAssertEqual(summary.text, "Not connected")

        summary = ApexPumpScreenModel.connectionSummary(
            linkConnected: false, linkConnecting: true, initialized: true, stale: true, ageSeconds: 600
        )
        XCTAssertEqual(summary.category, .connecting)
        XCTAssertEqual(summary.statusText, "Connecting")
        XCTAssertNil(summary.detailText)
        XCTAssertEqual(summary.text, "Connecting")

        summary = ApexPumpScreenModel.connectionSummary(
            linkConnected: false, linkConnecting: true, initialized: false, stale: false, ageSeconds: nil
        )
        XCTAssertEqual(summary.category, .connecting)
        XCTAssertEqual(summary.text, "Connecting")

        summary = ApexPumpScreenModel.connectionSummary(
            linkConnected: true, linkConnecting: false, initialized: true, stale: true, ageSeconds: 600
        )
        XCTAssertEqual(summary.category, .stale)
        XCTAssertEqual(summary.statusText, "Connected")
        XCTAssertEqual(summary.detailText, "No recent data")
        XCTAssertEqual(summary.text, "Connected, no data")

        // Staleness only counts once the pump has answered at all.
        summary = ApexPumpScreenModel.connectionSummary(
            linkConnected: true, linkConnecting: false, initialized: false, stale: true, ageSeconds: nil
        )
        XCTAssertEqual(summary.category, .connected)
        XCTAssertEqual(summary.text, "Connected")

        summary = ApexPumpScreenModel.connectionSummary(
            linkConnected: true, linkConnecting: false, initialized: true, stale: false, ageSeconds: 0
        )
        XCTAssertEqual(summary.category, .updated)
        XCTAssertEqual(summary.statusText, "Connected")
        XCTAssertTrue(summary.detailText?.hasPrefix("Updated") == true)
        XCTAssertTrue(summary.text.hasPrefix("Connected"))
        XCTAssertTrue(summary.text.contains("updated"))

        summary = ApexPumpScreenModel.connectionSummary(
            linkConnected: true, linkConnecting: false, initialized: true, stale: false, ageSeconds: 300
        )
        XCTAssertEqual(summary.category, .updated)
        XCTAssertEqual(summary.statusText, "Connected")
        XCTAssertTrue(summary.detailText?.hasPrefix("Updated") == true)
        XCTAssertTrue(summary.text.hasPrefix("Connected"))
        XCTAssertTrue(summary.text.contains("updated"))
        XCTAssertTrue(summary.text.contains("5"))

        // Connected but nothing answered yet: the plain link text, as before freshness existed.
        summary = ApexPumpScreenModel.connectionSummary(
            linkConnected: true, linkConnecting: false, initialized: false, stale: false, ageSeconds: nil
        )
        XCTAssertEqual(summary.category, .connected)
        XCTAssertEqual(summary.statusText, "Connected")
        XCTAssertNil(summary.detailText)
        XCTAssertEqual(summary.text, "Connected")
    }

    func testDisabledReasonsListEveryBlocker() {
        let harness = screenModelHarness()
        XCTAssertEqual(harness.model.settingsDisabledReasons, [])
        XCTAssertTrue(harness.model.canChangeSettings)

        harness.model.isSuspended = true
        harness.model.hasAlarm = true
        harness.model.pumpLocked = true
        XCTAssertEqual(harness.model.settingsDisabledReasons, [
            "Resume delivery to change settings.",
            "Clear the pump's alarm to change settings.",
            "The pump is locked. Unlock it on the pump to change settings."
        ])
        XCTAssertFalse(harness.model.canChangeSettings)

        harness.model.isSuspended = false
        harness.model.hasAlarm = false
        harness.model.pumpLocked = false
        XCTAssertEqual(harness.model.settingsDisabledReasons, [])
        XCTAssertTrue(harness.model.canChangeSettings)

        // The transient busy flags still gate, but are not listed as persistent reasons.
        harness.model.busy = true
        XCTAssertEqual(harness.model.settingsDisabledReasons, [])
        XCTAssertFalse(harness.model.canChangeSettings)
        harness.model.busy = false
        harness.model.actionBusy = true
        XCTAssertFalse(harness.model.canChangeSettings)
        harness.model.actionBusy = false

        // Every persistent blocker at once, in the established order.
        harness.model.initialized = false
        harness.model.unsupported = true
        harness.model.isSuspended = true
        harness.model.hasAlarm = true
        harness.model.pumpLocked = true
        harness.model.settings = nil
        XCTAssertEqual(harness.model.settingsDisabledReasons, [
            "Waiting for the pump.",
            "This pump's protocol is not supported.",
            "Resume delivery to change settings.",
            "Clear the pump's alarm to change settings.",
            "The pump is locked. Unlock it on the pump to change settings.",
            "Waiting for the pump's settings."
        ])
        XCTAssertFalse(harness.model.canChangeSettings)
    }

    func testConnectionValueTextPrecedenceAndStaleToggle() {
        // The link cannot be brought up in a test (no peripheral stands behind
        // `ApexBluetoothLink`), so the fresh/stale texts are pinned through the pure helper in
        // `testConnectionSummaryPrecedence`. Here the single stale definition and the model's
        // not-connected precedence over it are pinned at model level.
        let harness = screenModelHarness()
        XCTAssertEqual(harness.model.connectionCategory, .notConnected)
        XCTAssertEqual(harness.model.connectionValueText, "Not connected")
        XCTAssertNil(harness.model.connectionDetailText)
        XCTAssertFalse(harness.manager.pumpDataIsStale)

        let nowMs = Int(Date().timeIntervalSince1970 * 1_000)
        harness.manager.driver.heartbeatOverdue.start(nowMs: nowMs - 20 * 60_000)
        XCTAssertTrue(harness.manager.pumpDataIsStale)

        harness.model.open()
        harness.model.close()
        XCTAssertEqual(harness.model.connectionCategory, .notConnected)
        XCTAssertEqual(harness.model.connectionValueText, "Not connected")
        XCTAssertNil(harness.model.connectionDetailText)
    }

    func testPreviewLinkStateOverrideShowsConnectedWithoutBluetooth() {
        let harness = screenModelHarness()
        defer { harness.model.close() }
        XCTAssertEqual(harness.model.connectionCategory, .notConnected)

        let nowMs = Int(Date().timeIntervalSince1970 * 1_000)
        let status = ApexStatusV1(
            activeProfileIndex: 0, clockSeconds: 0, reservoirUnits: 161.9, deliveredTodayUnits: 0,
            lastStop: nil, tbrElapsedMinutes: 0, scheduledBasalRate: 0.65, suspended: false,
            locked: false, tbrActive: false, tbrRate: 0, tbrMode: 0, activeAlarmCodes: [],
            tbrDurationMinutes: 0, batteryBars: 2
        )
        harness.manager.driver.pumpState.applyStatus(status, raw: [], readAtMs: nowMs, settings: harness.baseSettings)
        let model = ApexPumpScreenModel(
            harness.manager,
            linkStateOverride: (connected: true, connecting: false)
        )
        defer { model.close() }

        XCTAssertEqual(model.connectionCategory, .updated)
        XCTAssertEqual(model.connectionValueText, "Connected")
        XCTAssertEqual(model.pumpLines.first { $0.name == "Link" }?.value, "ready")
    }

    func testAlarmCountPublishesActiveCodeCount() {
        let harness = screenModelHarness()
        XCTAssertFalse(harness.model.hasAlarm)
        XCTAssertEqual(harness.model.alarmCount, 0)

        let status = ApexStatusV1(
            activeProfileIndex: 0, clockSeconds: 0, reservoirUnits: 161.9, deliveredTodayUnits: 0,
            lastStop: nil, tbrElapsedMinutes: 0, scheduledBasalRate: 0.65, suspended: true,
            locked: false, tbrActive: false, tbrRate: 0, tbrMode: 0, activeAlarmCodes: [42, 43],
            tbrDurationMinutes: 0, batteryBars: 2
        )
        harness.manager.driver.pumpState.applyStatus(status, raw: [], readAtMs: 2_000, settings: harness.baseSettings)
        harness.model.open()
        harness.model.close()

        XCTAssertTrue(harness.model.hasAlarm)
        XCTAssertEqual(harness.model.alarmCount, 2)
    }

    func testAlarmTextShowsTheCountOnlyAboveOne() {
        // The one alarm text shared by the banner and the announcement, byte-identical to
        // the two constructions it replaced.
        XCTAssertEqual(ApexPumpScreenModel.alarmText(alarmCount: 1), "Pump alarm")
        XCTAssertEqual(ApexPumpScreenModel.alarmText(alarmCount: 2), "Pump alarm (2)")
    }

    func testBatteryTextSplitsEstimatedPercentAndVolts() {
        let harness = screenModelHarness()
        defer { harness.model.close() }
        // V1 only (2 bars): percent with no volts is shown as an estimate with no detail.
        XCTAssertEqual(harness.model.batteryValueText, "≈ 50%")
        XCTAssertNil(harness.model.batteryDetailText)
        XCTAssertEqual(harness.model.batteryCategory, .normal)

        harness.manager.driver.pumpState.applyStatusV2(ApexStatusV2(activeInsulinUnits: 0, batteryVolts: 1.38))
        harness.model.open()
        harness.model.close()
        XCTAssertEqual(harness.model.batteryValueText, "≈ 52%")
        XCTAssertEqual(harness.model.batteryDetailText, "1.38 V")
        XCTAssertEqual(harness.model.batteryCategory, .normal)

        harness.manager.driver.pumpState.applyStatusV2(ApexStatusV2(activeInsulinUnits: 0, batteryVolts: 1.26))
        harness.model.open()
        harness.model.close()
        XCTAssertEqual(harness.model.batteryValueText, "≈ 10%")
        XCTAssertEqual(harness.model.batteryDetailText, "1.26 V")
        XCTAssertEqual(harness.model.batteryCategory, .critical)
    }

    func testBatteryCategoryThresholds() {
        let harness = screenModelHarness()
        defer { harness.model.close() }

        func applyVolts(_ volts: Double) {
            harness.manager.driver.pumpState.applyStatusV2(ApexStatusV2(activeInsulinUnits: 0, batteryVolts: volts))
            harness.model.open()
            harness.model.close()
        }

        // 50% from the V1 bars is normal.
        XCTAssertEqual(harness.model.batteryPercent, 50)
        XCTAssertEqual(harness.model.batteryCategory, .normal)

        // 21% normal, 20% and 11% low, 10% and below critical.
        applyVolts(1.2305 + 21.0 / 350.0)
        XCTAssertEqual(harness.model.batteryPercent, 21)
        XCTAssertEqual(harness.model.batteryCategory, .normal)

        applyVolts(1.2305 + 20.0 / 350.0)
        XCTAssertEqual(harness.model.batteryPercent, 20)
        XCTAssertEqual(harness.model.batteryCategory, .low)

        applyVolts(1.2305 + 11.0 / 350.0)
        XCTAssertEqual(harness.model.batteryPercent, 11)
        XCTAssertEqual(harness.model.batteryCategory, .low)

        applyVolts(1.2305 + 10.0 / 350.0)
        XCTAssertEqual(harness.model.batteryPercent, 10)
        XCTAssertEqual(harness.model.batteryCategory, .critical)

        applyVolts(1.20)
        XCTAssertEqual(harness.model.batteryPercent, 0)
        XCTAssertEqual(harness.model.batteryCategory, .critical)
    }

    func testUninitializedModelHasEmptyDisplay() {
        let manager = ApexPumpManager(state: ApexManagerState(), passwords: ApexMemoryPasswordStore())
        let model = ApexPumpScreenModel(manager)
        defer { model.close() }

        XCTAssertEqual(model.deliveryValueText, "—")
        XCTAssertNil(model.deliveryBadgeText)
        XCTAssertEqual(model.deliveryCategory, .uninitialized)
        XCTAssertEqual(model.deliverySpokenText, "no data")

        XCTAssertEqual(model.reservoirValueText, "—")
        XCTAssertNil(model.reservoirProgress)
        XCTAssertEqual(model.reservoirCategory, .unknown)
        XCTAssertEqual(model.reservoirSpokenText, "no data")

        XCTAssertEqual(model.batteryValueText, "—")
        XCTAssertNil(model.batteryDetailText)
        XCTAssertEqual(model.batteryCategory, .unknown)
        XCTAssertEqual(model.batterySpokenText, "no data")
    }

    func testActiveAlarmCodesPublishSortedDistinctAndUpdateWhileAlarmStaysActive() {
        let harness = screenModelHarness()

        func apply(activeAlarmCodes: [Int], readAtMs: Int) {
            let status = ApexStatusV1(
                activeProfileIndex: 0, clockSeconds: 0, reservoirUnits: 161.9, deliveredTodayUnits: 0,
                lastStop: nil, tbrElapsedMinutes: 0, scheduledBasalRate: 0.65, suspended: false,
                locked: false, tbrActive: false, tbrRate: 0, tbrMode: 0, activeAlarmCodes: activeAlarmCodes,
                tbrDurationMinutes: 0, batteryBars: 2
            )
            harness.manager.driver.pumpState.applyStatus(status, raw: [], readAtMs: readAtMs, settings: harness.baseSettings)
            harness.model.open()
            harness.model.close()
        }

        apply(activeAlarmCodes: [43, 42, 42], readAtMs: 2_000)
        XCTAssertEqual(harness.model.activeAlarmCodes, [42, 43])
        XCTAssertTrue(harness.model.hasAlarm)
        XCTAssertEqual(harness.model.alarmCount, 2)

        apply(activeAlarmCodes: [13], readAtMs: 3_000)
        XCTAssertEqual(harness.model.activeAlarmCodes, [13])
        XCTAssertTrue(harness.model.hasAlarm)
        XCTAssertEqual(harness.model.alarmCount, 1)
    }

    func testBatteryIcon() {
        XCTAssertEqual(ApexPumpScreenModel.batteryIcon(percent: nil), "questionmark.circle")
        XCTAssertEqual(ApexPumpScreenModel.batteryIcon(percent: 80), "battery.100")
        XCTAssertEqual(ApexPumpScreenModel.batteryIcon(percent: 75), "battery.100")
        XCTAssertEqual(ApexPumpScreenModel.batteryIcon(percent: 74), "battery.75")
        XCTAssertEqual(ApexPumpScreenModel.batteryIcon(percent: 50), "battery.75")
        XCTAssertEqual(ApexPumpScreenModel.batteryIcon(percent: 49), "battery.50")
        XCTAssertEqual(ApexPumpScreenModel.batteryIcon(percent: 25), "battery.50")
        XCTAssertEqual(ApexPumpScreenModel.batteryIcon(percent: 24), "battery.25")
        XCTAssertEqual(ApexPumpScreenModel.batteryIcon(percent: 10), "battery.25")
        XCTAssertEqual(ApexPumpScreenModel.batteryIcon(percent: 9), "battery.0")
        XCTAssertEqual(ApexPumpScreenModel.batteryIcon(percent: 5), "battery.0")
    }

    func testDeliveryCategoryTracksStateWithSuspendedPrecedence() {
        let harness = screenModelHarness()
        XCTAssertEqual(harness.model.deliveryCategory, .active)

        func apply(suspended: Bool = false, tbrActive: Bool = false, tbrRate: Double = 0, readAtMs: Int) {
            let status = ApexStatusV1(
                activeProfileIndex: 0, clockSeconds: 0, reservoirUnits: 161.9, deliveredTodayUnits: 0,
                lastStop: nil, tbrElapsedMinutes: 0, scheduledBasalRate: 0.65, suspended: suspended,
                locked: false, tbrActive: tbrActive, tbrRate: tbrRate, tbrMode: 0, activeAlarmCodes: [],
                tbrDurationMinutes: 0, batteryBars: 2
            )
            harness.manager.driver.pumpState.applyStatus(status, raw: [], readAtMs: readAtMs, settings: harness.baseSettings)
            harness.model.open()
            harness.model.close()
        }

        apply(tbrActive: true, tbrRate: 1.2, readAtMs: 2_000)
        XCTAssertEqual(harness.model.deliveryCategory, .temporary)

        // Suspended wins over a lingering temporary basal flag from the pump.
        apply(suspended: true, tbrActive: true, tbrRate: 1.2, readAtMs: 3_000)
        XCTAssertEqual(harness.model.deliveryCategory, .suspended)

        apply(readAtMs: 4_000)
        XCTAssertEqual(harness.model.deliveryCategory, .active)
    }

    func testDeliveryDisplayPinsRatePrecisionBadgesAndSuspendedValue() {
        let harness = screenModelHarness()
        defer { harness.model.close() }

        func apply(
            scheduledBasalRate: Double = 0.65, suspended: Bool = false,
            tbrActive: Bool = false, tbrRate: Double = 0, readAtMs: Int
        ) {
            let status = ApexStatusV1(
                activeProfileIndex: 0, clockSeconds: 0, reservoirUnits: 161.9, deliveredTodayUnits: 0,
                lastStop: nil, tbrElapsedMinutes: 0, scheduledBasalRate: scheduledBasalRate, suspended: suspended,
                locked: false, tbrActive: tbrActive, tbrRate: tbrRate, tbrMode: 0, activeAlarmCodes: [],
                tbrDurationMinutes: 0, batteryBars: 2
            )
            harness.manager.driver.pumpState.applyStatus(status, raw: [], readAtMs: readAtMs, settings: harness.baseSettings)
            harness.model.open()
            harness.model.close()
        }

        // Scheduled basal shows three decimals, matching the pump's 0.025 U/h step and spoken text.
        XCTAssertEqual(harness.model.deliveryValueText, "0.650 U/h")
        XCTAssertEqual(harness.model.deliveryBadgeText, "Scheduled")
        XCTAssertEqual(harness.model.deliverySpokenText, "0.65 units per hour")

        apply(scheduledBasalRate: 0.025, readAtMs: 2_000)
        XCTAssertEqual(harness.model.deliveryValueText, "0.025 U/h")
        XCTAssertEqual(harness.model.deliverySpokenText, "0.025 units per hour")

        // Temporary basal keeps the rate as the value and names the mode in the badge.
        apply(tbrActive: true, tbrRate: 1.25, readAtMs: 3_000)
        XCTAssertEqual(harness.model.deliveryValueText, "1.250 U/h")
        XCTAssertEqual(harness.model.deliveryBadgeText, "Temp Basal")
        XCTAssertEqual(harness.model.deliveryCategory, .temporary)
        XCTAssertEqual(harness.model.deliverySpokenText, "1.25 units per hour, temporary")

        // A zero temp basal is still a temporary rate of 0.000 U/h, not the suspended display.
        apply(tbrActive: true, tbrRate: 0, readAtMs: 4_000)
        XCTAssertEqual(harness.model.deliveryValueText, "0.000 U/h")
        XCTAssertEqual(harness.model.deliveryBadgeText, "Temp Basal")
        XCTAssertEqual(harness.model.deliveryCategory, .temporary)
        XCTAssertEqual(harness.model.deliverySpokenText, "0 units per hour, temporary")

        // Suspended shows 0.000 U/h with the Suspended badge, while VoiceOver says Suspended.
        apply(scheduledBasalRate: 0.65, suspended: true, readAtMs: 5_000)
        XCTAssertEqual(harness.model.deliveryValueText, "0.000 U/h")
        XCTAssertEqual(harness.model.deliveryBadgeText, "Suspended")
        XCTAssertEqual(harness.model.deliveryCategory, .suspended)
        XCTAssertEqual(harness.model.deliverySpokenText, "Suspended")
    }

    func testReservoirDisplayCategoriesAndProgress() {
        let harness = screenModelHarness()
        defer { harness.model.close() }

        func apply(units: Double, readAtMs: Int) {
            let status = ApexStatusV1(
                activeProfileIndex: 0, clockSeconds: 0, reservoirUnits: units, deliveredTodayUnits: 0,
                lastStop: nil, tbrElapsedMinutes: 0, scheduledBasalRate: 0.65, suspended: false,
                locked: false, tbrActive: false, tbrRate: 0, tbrMode: 0, activeAlarmCodes: [],
                tbrDurationMinutes: 0, batteryBars: 2
            )
            harness.manager.driver.pumpState.applyStatus(status, raw: [], readAtMs: readAtMs, settings: harness.baseSettings)
            harness.model.open()
            harness.model.close()
        }

        // Harness baseline: 161.9 U of the assumed 300 U reservoir.
        XCTAssertEqual(harness.model.reservoirValueText, "161.9 U")
        XCTAssertEqual(harness.model.reservoirProgress ?? -1, 161.9 / 300, accuracy: 1e-9)
        XCTAssertEqual(harness.model.reservoirCategory, .normal)

        // The harness low-reservoir setting is 35 U.
        apply(units: 35, readAtMs: 2_000)
        XCTAssertEqual(harness.model.reservoirValueText, "35.0 U")
        XCTAssertEqual(harness.model.reservoirCategory, .low)
        apply(units: 36, readAtMs: 3_000)
        XCTAssertEqual(harness.model.reservoirCategory, .normal)

        apply(units: 5, readAtMs: 4_000)
        XCTAssertEqual(harness.model.reservoirCategory, .critical)
        apply(units: 0, readAtMs: 5_000)
        XCTAssertEqual(harness.model.reservoirValueText, "0.0 U")
        XCTAssertEqual(harness.model.reservoirProgress, 0)
        XCTAssertEqual(harness.model.reservoirCategory, .empty)

        // The progress fraction is clamped to 1 for an over-capacity reading.
        apply(units: 350, readAtMs: 6_000)
        XCTAssertEqual(harness.model.reservoirValueText, "350.0 U")
        XCTAssertEqual(harness.model.reservoirProgress, 1)
        XCTAssertEqual(harness.model.reservoirCategory, .normal)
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

    func testSpokenValuesUseExpandedForms() {
        // Exact strings, as the connection-summary tests assert the resolved localized strings.
        XCTAssertEqual(
            ApexPumpScreenModel.deliverySpoken(rate: 0.65, suspended: false, temp: true),
            "0.65 units per hour, temporary"
        )
        XCTAssertEqual(
            ApexPumpScreenModel.deliverySpoken(rate: 0.65, suspended: false, temp: false),
            "0.65 units per hour"
        )
        XCTAssertEqual(
            ApexPumpScreenModel.deliverySpoken(rate: 0.65, suspended: true, temp: false),
            "Suspended"
        )
        XCTAssertEqual(
            ApexPumpScreenModel.deliverySpoken(rate: nil, suspended: false, temp: false),
            "no data"
        )
        XCTAssertEqual(
            ApexPumpScreenModel.batterySpoken(volts: 1.38, percent: 52),
            "1.38 volts, estimated 52 percent"
        )
        XCTAssertEqual(ApexPumpScreenModel.batterySpoken(volts: 1.38, percent: nil), "1.38 volts")
        XCTAssertEqual(ApexPumpScreenModel.batterySpoken(volts: nil, percent: 52), "estimated 52 percent")
        XCTAssertEqual(ApexPumpScreenModel.batterySpoken(volts: nil, percent: nil), "no data")
        XCTAssertEqual(ApexPumpScreenModel.reservoirSpoken(units: 161.9), "161.9 units")
        XCTAssertEqual(ApexPumpScreenModel.reservoirSpoken(units: nil), "no data")

        // The model carries the spoken forms of what the status card shows.
        let harness = screenModelHarness()
        XCTAssertEqual(harness.model.deliverySpokenText, "0.65 units per hour")
        XCTAssertEqual(harness.model.reservoirSpokenText, "161.9 units")
    }

    func testAnnouncementsFireOnlyOnCategoryTransitions() {
        // The harness baseline (applied before the model was created) is active delivery, no
        // alarm, link down. The first read in `init` establishes that baseline silently; the
        // seam is swapped for a collector afterwards, so every post below is a transition.
        // The seam has no injection point at `init` (its default posts for real), so the init
        // read's own silence is not observable here and is pinned only through the pure
        // builder's nil-baseline case below; installing the collector before the first
        // `open()` pins that read's silence directly.
        let harness = screenModelHarness()
        var announcements: [String] = []
        harness.model.announce = { announcements.append($0) }

        // First `open()` read, collector already installed: categories unchanged, no post.
        harness.model.open()
        harness.model.close()
        XCTAssertEqual(announcements, [])

        func apply(
            scheduledBasalRate: Double = 0.65, suspended: Bool = false, tbrActive: Bool = false,
            tbrRate: Double = 0, activeAlarmCodes: [Int] = [], readAtMs: Int
        ) {
            let status = ApexStatusV1(
                activeProfileIndex: 0, clockSeconds: 0, reservoirUnits: 161.9, deliveredTodayUnits: 0,
                lastStop: nil, tbrElapsedMinutes: 0, scheduledBasalRate: scheduledBasalRate, suspended: suspended,
                locked: false, tbrActive: tbrActive, tbrRate: tbrRate, tbrMode: 0,
                activeAlarmCodes: activeAlarmCodes, tbrDurationMinutes: 0, batteryBars: 2
            )
            harness.manager.driver.pumpState.applyStatus(status, raw: [], readAtMs: readAtMs, settings: harness.baseSettings)
            harness.model.open()
            harness.model.close()
        }

        // No category change: silence. A later answer advances the connection age text without
        // leaving its category (the category itself is pinned in `testConnectionSummaryPrecedence`
        // and in the builder test below; the harness link cannot come up), and a rate wiggle
        // within active delivery is not a delivery-category change either.
        apply(readAtMs: 2_000)
        apply(readAtMs: 3_000)
        apply(scheduledBasalRate: 0.7, readAtMs: 4_000)
        XCTAssertEqual(announcements, [])

        // Active -> suspended: exactly one announcement, naming the new delivery state.
        apply(scheduledBasalRate: 0.7, suspended: true, readAtMs: 5_000)
        XCTAssertEqual(announcements, ["Suspended"])

        // Suspended -> active: one more, with the expanded spoken rate.
        apply(scheduledBasalRate: 0.65, readAtMs: 6_000)
        XCTAssertEqual(announcements, ["Suspended", "0.65 units per hour"])

        // Active -> temporary announces; a temp-rate wiggle within temporary does not.
        apply(tbrActive: true, tbrRate: 1.2, readAtMs: 7_000)
        apply(tbrActive: true, tbrRate: 1.3, readAtMs: 8_000)
        XCTAssertEqual(announcements.count, 3)
        XCTAssertEqual(announcements.last, "1.2 units per hour, temporary")

        // An alarm appearing announces once; a second alarm code while one is active does not.
        apply(tbrActive: true, tbrRate: 1.3, activeAlarmCodes: [42], readAtMs: 9_000)
        apply(tbrActive: true, tbrRate: 1.3, activeAlarmCodes: [42, 43], readAtMs: 10_000)
        XCTAssertEqual(announcements.count, 4)
        XCTAssertEqual(announcements.last, "Pump alarm")

        // The alarm clearing announces its clearing.
        apply(tbrActive: true, tbrRate: 1.3, readAtMs: 11_000)
        XCTAssertEqual(announcements.count, 5)
        XCTAssertEqual(announcements.last, "Pump alarm cleared")

        // Delivery and alarm changing in the same read: still one post, joining both.
        apply(suspended: true, activeAlarmCodes: [7], readAtMs: 12_000)
        XCTAssertEqual(announcements.count, 6)
        XCTAssertTrue(announcements.last?.contains("Suspended") == true)
        XCTAssertTrue(announcements.last?.contains("Pump alarm") == true)
    }

    func testAnnouncementTextJoinsChangedCategoriesAndStaysSilentWithinThem() {
        // Baseline (no previous categories): silent, whatever the current values are.
        XCTAssertNil(ApexPumpScreenModel.announcementText(
            previousDelivery: nil, delivery: .suspended, deliverySpokenText: "Suspended",
            previousConnection: nil, connection: .notConnected, connectionText: "Not connected",
            previousAlarm: nil, alarm: true, alarmText: "Pump alarm"
        ))

        // Age-only change: the connection text advanced but its category did not, and nothing
        // else changed, so there is no announcement.
        XCTAssertNil(ApexPumpScreenModel.announcementText(
            previousDelivery: .active, delivery: .active, deliverySpokenText: "0.65 units per hour",
            previousConnection: .updated, connection: .updated, connectionText: "Connected · updated 5 min ago",
            previousAlarm: false, alarm: false, alarmText: "Pump alarm cleared"
        ))

        // Rate-only change within a delivery category: silent for the same reason.
        XCTAssertNil(ApexPumpScreenModel.announcementText(
            previousDelivery: .active, delivery: .active, deliverySpokenText: "0.7 units per hour",
            previousConnection: .notConnected, connection: .notConnected, connectionText: "Not connected",
            previousAlarm: false, alarm: false, alarmText: "Pump alarm cleared"
        ))

        // Connected (link up, no answer yet) -> updated (first answer landed): silent, so
        // bring-up does not post "Connected" and then "Connected · updated …" in succession.
        // Delivery and alarm are held constant to isolate the connection transition.
        XCTAssertNil(ApexPumpScreenModel.announcementText(
            previousDelivery: .active, delivery: .active, deliverySpokenText: "0.65 units per hour",
            previousConnection: .connected, connection: .updated, connectionText: "Connected · updated just now",
            previousAlarm: false, alarm: false, alarmText: "Pump alarm cleared"
        ))

        // The category is still stored as updated after that silent step, so a later move to
        // no-data announces once.
        XCTAssertEqual(
            ApexPumpScreenModel.announcementText(
                previousDelivery: .active, delivery: .active, deliverySpokenText: "0.65 units per hour",
                previousConnection: .updated, connection: .stale, connectionText: "Connected, no data",
                previousAlarm: false, alarm: false, alarmText: "Pump alarm cleared"
            ),
            "Connected, no data"
        )

        // Every other connection transition still announces, including connecting -> connected.
        XCTAssertEqual(
            ApexPumpScreenModel.announcementText(
                previousDelivery: .active, delivery: .active, deliverySpokenText: "0.65 units per hour",
                previousConnection: .connecting, connection: .connected, connectionText: "Connected",
                previousAlarm: false, alarm: false, alarmText: "Pump alarm cleared"
            ),
            "Connected"
        )

        // Delivery and connection changing together: one joined text for the one post.
        XCTAssertEqual(
            ApexPumpScreenModel.announcementText(
                previousDelivery: .active, delivery: .suspended, deliverySpokenText: "Suspended",
                previousConnection: .updated, connection: .stale, connectionText: "Connected, no data",
                previousAlarm: false, alarm: false, alarmText: "Pump alarm cleared"
            ),
            "Suspended; Connected, no data"
        )

        // Alarm appearing and clearing, each on its own.
        XCTAssertEqual(
            ApexPumpScreenModel.announcementText(
                previousDelivery: .active, delivery: .active, deliverySpokenText: "0.65 units per hour",
                previousConnection: .notConnected, connection: .notConnected, connectionText: "Not connected",
                previousAlarm: false, alarm: true, alarmText: "Pump alarm"
            ),
            "Pump alarm"
        )
        XCTAssertEqual(
            ApexPumpScreenModel.announcementText(
                previousDelivery: .active, delivery: .active, deliverySpokenText: "0.65 units per hour",
                previousConnection: .notConnected, connection: .notConnected, connectionText: "Not connected",
                previousAlarm: true, alarm: false, alarmText: "Pump alarm cleared"
            ),
            "Pump alarm cleared"
        )
    }
}
