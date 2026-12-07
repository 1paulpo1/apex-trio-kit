# Apex Low Reservoir and Pump Alarm Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a 5...50 U low-reservoir wheel picker to the Apex pump settings and surface active Apex pump alarm codes as per-code LoopKit alerts.

**Architecture:** The units picker writes only `lowInsulinUnits` through the existing whole-block `changeSettings` path; `lowInsulinHalfHours` is preserved but not exposed. `ApexAlerts` gains a pure alarm label model and issue/retract methods. `ApexPumpManager` tracks the active code set, applies a pure set difference on each status, and retracts alerts when codes clear or the pump is forgotten.

**Tech Stack:** Swift 5.0, iOS 17.6, SwiftUI, LoopKit, XCTest, Swift Testing, Xcode 27.1, Trio workspace.

**Spec:** `Docs/superpowers/specs/2026-12-06-apex-low-reservoir-pump-alarms-design.md`

---

## Global Constraints

- ApexKit worktree: `/Users/paul/.apex-worktrees/2026-12-06-apexkit-xcodeproj`, branch `feat/apexkit-xcodeproj`, baseline `0cc8158`.
- Trio worktree: `/Users/paul/Trio`, branch `trio-apex-xcodeproj`, baseline `c3e07d0`.
- Low reservoir units range is exactly `5...50` U, step 1 U. No time picker and no write to `lowInsulinHalfHours`.
- No app-side low-reservoir alert. The pump alarms on its own.
- Alarm labels: `3` button error, `5` battery depleted, `13` reservoir empty, `14` daily limit. Codes `1`, `2`, `8` use the generic label; code `8` is not occlusion.
- Pump alarm identifiers are `pumpAlarm-<code>`; alerts are `.critical`; no duplicate issue while a code stays active.
- Retract a code when it clears and retract all tracked codes on `forgetPump()`.
- Do not write pump events or add a `PumpAlarmType` mapping in this slice.
- Do not change dosing, protocol frames, `ApexCore` payload fields, or the Xcode project.
- Do not induce a real pump alarm for testing. The manager and alert tests use synthetic statuses only.
- Do not touch unrelated dirty Trio files or the untracked nested `ApexKit/` backup in the ApexKit worktree.
- `Docs/` is ignored by the ApexKit repository's local exclude file. Force-add only the design and plan documents when committing docs.
- Use `iPhone 16 Pro` with `OS=18.6` for simulator commands; `OS=latest` does not have that device.

## Review Focus

These are the failure modes most likely to bite a user of this change. Each one has a test in the tasks below.

1. Changing low-reservoir units also changes the time or another settings field. **Test:** Task 1 settings-preservation test.
2. Every status update reissues the same pump alarm. **Test:** Task 3 repeated-status test.
3. A cleared pump alarm is not retracted, or the retraction uses the wrong identifier. **Test:** Task 3 cleared-alarm test and Task 2 identifier test.
4. Code 8 is shown as occlusion without confirmation. **Test:** Task 2 generic-code test.
5. Forgetting the pump leaves an active pump-alarm alert behind. **Test:** Task 3 forget-pump test.

---

## File Map

```text
ApexKit/
  Sources/ApexCore/Protocol/ApexSettings.swift          # add lowInsulinUnitsRange
  Tests/ApexCoreTests/Protocol/ApexSettingsTests.swift  # range and preservation tests
  TrioAdapter/ApexPumpScreen.swift                      # low-reservoir wheel picker
  TrioAdapter/ApexAlerts.swift                          # alarm model, issue/retract, delta
  TrioAdapter/ApexPumpManager.swift                     # active-code tracking and lifecycle

Trio/
  TrioTests/ApexPumpAlarmTests.swift                    # new test file
```

No new ApexKit source file is added, so `ApexKit.xcodeproj` does not need a file-reference edit. `TrioTests` uses a file-system-synchronized group, so the new Trio test file is picked up automatically.

---

## Task 1: Add the Low Reservoir Units Setting

**Files:**
- Modify: `Sources/ApexCore/Protocol/ApexSettings.swift`
- Modify: `Tests/ApexCoreTests/Protocol/ApexSettingsTests.swift`
- Modify: `TrioAdapter/ApexPumpScreen.swift`

**Interfaces:**
- Produces: `ApexSettings.lowInsulinUnitsRange: ClosedRange<Int>` (public, `5...50`).
- Consumes: existing `ApexSettings.lowInsulinUnits`, `ApexSettings.lowInsulinHalfHours`, and `ApexPumpScreenModel.changeSettings(_:)`.

- [ ] **Step 1: Write the failing settings tests.**

In `Tests/ApexCoreTests/Protocol/ApexSettingsTests.swift`, add:

```swift
func testTheLowInsulinUnitsRangeIsThePumpMenuRange() {
    XCTAssertEqual(ApexSettings.lowInsulinUnitsRange, 5...50)
}

func testChangingLowInsulinUnitsLeavesTheTimeAlone() throws {
    let current = try decoded()
    let wanted = try XCTUnwrap(current.changing { $0.lowInsulinUnits = 12 })
    XCTAssertEqual(wanted.lowInsulinUnits, 12)
    XCTAssertEqual(wanted.lowInsulinHalfHours, current.lowInsulinHalfHours)
}
```

Also add this entry to the `changes` array in `testChangingOneSafeFieldLeavesEveryOtherFieldAlone`:

```swift
("low reservoir units", { $0.lowInsulinUnits = 12 }),
```

- [ ] **Step 2: Run the tests to verify they fail.**

```bash
swift test --package-path /Users/paul/.apex-worktrees/2026-12-06-apexkit-xcodeproj --filter ApexSettingsTests
```

Expected: compile failure because `ApexSettings.lowInsulinUnitsRange` does not exist.

- [ ] **Step 3: Add the range constant.**

In `Sources/ApexCore/Protocol/ApexSettings.swift`, next to the alarm constants, add:

```swift
/// The pump menu's range for the low insulin warning, U.
public static let lowInsulinUnitsRange = 5...50
```

- [ ] **Step 4: Run the tests to verify they pass.**

```bash
swift test --package-path /Users/paul/.apex-worktrees/2026-12-06-apexkit-xcodeproj --filter ApexSettingsTests
```

Expected: all `ApexSettingsTests` pass.

- [ ] **Step 5: Add the wheel picker and footer.**

In `TrioAdapter/ApexPumpScreen.swift`, inside the `else` group of `notificationsSection`, after the `Duration` picker, add:

```swift
Picker("Low reservoir", selection: lowReservoirUnitsBinding) {
    ForEach(ApexSettings.lowInsulinUnitsRange, id: \.self) { units in
        Text("\(units) U").tag(units)
    }
}
.pickerStyle(.wheel)
```

Replace the section footer with:

```swift
footer: Text("The pump warns on its own when the reservoir falls below this level. Trio only writes the setting and does not create an app alert for it. The pump has no separate volume; Duration is how long its alarm signal lasts.")
```

Add the binding next to `durationBinding`:

```swift
private var lowReservoirUnitsBinding: Binding<Int> {
    Binding(
        get: { model.settings?.lowInsulinUnits ?? ApexSettings.lowInsulinUnitsRange.lowerBound },
        set: { value in model.changeSettings { $0.lowInsulinUnits = value } }
    )
}
```

Do not add a time binding and do not add a separate section.

- [ ] **Step 6: Build the ApexKit framework.**

```bash
xcodebuild \
  -workspace /Users/paul/Trio/Trio.xcworkspace \
  -scheme ApexKit \
  -destination 'generic/platform=iOS Simulator' \
  build
```

Expected: build succeeds. If `ApexSettings.lowInsulinUnitsRange` is not visible, confirm the ApexCore framework rebuilt and the constant is `public`.

- [ ] **Step 7: Commit.**

```bash
cd /Users/paul/.apex-worktrees/2026-12-06-apexkit-xcodeproj
git add Sources/ApexCore/Protocol/ApexSettings.swift \
  Tests/ApexCoreTests/Protocol/ApexSettingsTests.swift \
  TrioAdapter/ApexPumpScreen.swift
git commit -m "feat: add low reservoir units setting"
```

---

## Task 2: Add Pump Alarm Labels and Alert Methods

**Files:**
- Modify: `TrioAdapter/ApexAlerts.swift`
- Create: `/Users/paul/Trio/TrioTests/ApexPumpAlarmTests.swift`

**Interfaces:**
- Produces: `ApexPumpAlarm(code:)` with `title` and `body` strings.
- Produces: `ApexAlerts.pumpAlarmName(_:)`, `ApexAlerts.pumpAlarm(code:)`, and `ApexAlerts.dismissPumpAlarm(code:)`.
- Consumes: existing `ApexAlerts.show(_:title:body:urgent:)` and `ApexAlerts.identifier(_:)`.

- [ ] **Step 1: Write the failing tests.**

Create `/Users/paul/Trio/TrioTests/ApexPumpAlarmTests.swift`:

```swift
import ApexCore
import LoopKit
import Testing
@testable import ApexKit

@Suite("Apex pump alarms", .serialized) struct ApexPumpAlarmTests {

    @Test("Known alarm codes have their pump names") func knownCodes() {
        #expect(ApexPumpAlarm(code: 3).title == "Apex: button error")
        #expect(ApexPumpAlarm(code: 3).body == "The pump reports a button error. Clear the alarm on the pump.")
        #expect(ApexPumpAlarm(code: 5).title == "Apex: pump battery depleted")
        #expect(ApexPumpAlarm(code: 5).body == "Replace the pump battery now.")
        #expect(ApexPumpAlarm(code: 13).title == "Apex: reservoir empty")
        #expect(ApexPumpAlarm(code: 13).body == "Change the reservoir now.")
        #expect(ApexPumpAlarm(code: 14).title == "Apex: daily limit reached")
        #expect(ApexPumpAlarm(code: 14).body == "The pump's daily insulin limit has been reached. Check the pump.")
    }

    @Test("Unconfirmed codes stay generic") func unknownCodes() {
        for code in [1, 2, 8] {
            let alarm = ApexPumpAlarm(code: code)
            #expect(alarm.title == "Apex: pump alarm (code \(code))")
            #expect(alarm.body == "The pump reports alarm code \(code). Check the pump and clear the alarm.")
            #expect(!alarm.title.localizedCaseInsensitiveContains("occlusion"))
            #expect(!alarm.body.localizedCaseInsensitiveContains("occlusion"))
        }
    }

    @Test("An alarm is issued and retracted under its code") func issueAndRetract() {
        let alerts = ApexAlerts()
        var issued: [LoopKit.Alert] = []
        var retracted: [LoopKit.Alert.Identifier] = []
        alerts.issue = { issued.append($0) }
        alerts.retract = { retracted.append($0) }

        alerts.pumpAlarm(code: 13)

        let identifier = ApexAlerts.identifier(ApexAlerts.pumpAlarmName(13))
        #expect(issued.count == 1)
        #expect(issued[0].identifier == identifier)
        #expect(issued[0].interruptionLevel.rawValue == "critical")
        #expect(issued[0].foregroundContent?.title == "Apex: reservoir empty")

        alerts.dismissPumpAlarm(code: 13)
        #expect(retracted == [identifier])
    }
}
```

- [ ] **Step 2: Run the test to verify it fails.**

```bash
xcodebuild \
  -workspace /Users/paul/Trio/Trio.xcworkspace \
  -scheme "Trio Tests" \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro,OS=18.6' \
  test \
  -only-testing:TrioTests/ApexPumpAlarmTests
```

Expected: compile failure because `ApexPumpAlarm`, `pumpAlarmName`, `pumpAlarm`, and `dismissPumpAlarm` do not exist.

- [ ] **Step 3: Implement the model and alert methods.**

In `TrioAdapter/ApexAlerts.swift`, add below `ApexAlerts`:

```swift
/// A pump alarm as the app names it. Codes without a confirmed label stay generic.
struct ApexPumpAlarm: Equatable {

    let code: Int

    var title: String {
        switch code {
        case 3: return "Apex: button error"
        case 5: return "Apex: pump battery depleted"
        case 13: return "Apex: reservoir empty"
        // Code 14 is confirmed by the pump screen label, not by a second observation.
        case 14: return "Apex: daily limit reached"
        default: return "Apex: pump alarm (code \(code))"
        }
    }

    var body: String {
        switch code {
        case 3: return "The pump reports a button error. Clear the alarm on the pump."
        case 5: return "Replace the pump battery now."
        case 13: return "Change the reservoir now."
        case 14: return "The pump's daily insulin limit has been reached. Check the pump."
        default: return "The pump reports alarm code \(code). Check the pump and clear the alarm."
        }
    }
}
```

In `ApexAlerts`, add below `accountOpen`:

```swift
/// The alert name for one active pump alarm code.
static func pumpAlarmName(_ code: Int) -> String {
    "pumpAlarm-\(code)"
}

/// Post one active pump alarm. The pump is already signalling, so this is critical.
func pumpAlarm(code: Int) {
    let alarm = ApexPumpAlarm(code: code)
    show(Self.pumpAlarmName(code), title: alarm.title, body: alarm.body, urgent: true)
}

/// Retract the alert for one pump alarm that has cleared.
func dismissPumpAlarm(code: Int) {
    retract?(Self.identifier(Self.pumpAlarmName(code)))
}
```

- [ ] **Step 4: Run the test to verify it passes.**

```bash
xcodebuild \
  -workspace /Users/paul/Trio/Trio.xcworkspace \
  -scheme "Trio Tests" \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro,OS=18.6' \
  test \
  -only-testing:TrioTests/ApexPumpAlarmTests
```

Expected: `ApexPumpAlarmTests` passes.

- [ ] **Step 5: Commit.**

```bash
cd /Users/paul/.apex-worktrees/2026-12-06-apexkit-xcodeproj
git add TrioAdapter/ApexAlerts.swift
git commit -m "feat: add Apex pump alarm labels"
```

The new Trio test file is in `/Users/paul/Trio`; do not stage it in the ApexKit commit. It is committed with the Trio worktree in Task 3.

---

## Task 3: Sync Active Pump Alarms in the Manager

**Files:**
- Modify: `TrioAdapter/ApexAlerts.swift`
- Modify: `TrioAdapter/ApexPumpManager.swift`
- Modify: `/Users/paul/Trio/TrioTests/ApexPumpAlarmTests.swift`

**Interfaces:**
- Produces: `ApexPumpAlarmDelta(issued: [Int], retracted: [Int])` and `ApexPumpAlarmDelta.between(old:new:)`.
- Consumes: `ApexAlerts.pumpAlarm(code:)`, `ApexAlerts.dismissPumpAlarm(code:)`, and `driver.pumpState.activeAlarmCodes`.

- [ ] **Step 1: Add the failing delta and manager tests.**

Append a second suite to `/Users/paul/Trio/TrioTests/ApexPumpAlarmTests.swift`:

```swift
@Suite("Apex pump alarm lifecycle", .serialized) struct ApexPumpAlarmLifecycleTests {

    private final class AlertLog {
        var issued: [LoopKit.Alert] = []
        var retracted: [LoopKit.Alert.Identifier] = []
    }

    private func makeManager() -> (ApexPumpManager, AlertLog) {
        let manager = ApexPumpManager(state: ApexManagerState())
        manager.settings.update { $0.onboarded = true }
        let log = AlertLog()
        manager.alerts.issue = { log.issued.append($0) }
        manager.alerts.retract = { log.retracted.append($0) }
        return (manager, log)
    }

    private func makeStatus(activeAlarmCodes: [Int]) -> ApexStatusV1 {
        ApexStatusV1(
            activeProfileIndex: 0,
            clockSeconds: 0,
            reservoirUnits: 100,
            deliveredTodayUnits: 0,
            lastStop: nil,
            tbrElapsedMinutes: 0,
            scheduledBasalRate: 0.65,
            suspended: false,
            locked: false,
            tbrActive: false,
            tbrRate: 0,
            tbrMode: 0,
            activeAlarmCodes: activeAlarmCodes,
            tbrDurationMinutes: 0,
            batteryBars: 4
        )
    }

    @Test("Only changes are issued and retracted") func delta() {
        #expect(ApexPumpAlarmDelta.between(old: [13], new: [13]) == .init(issued: [], retracted: []))
        #expect(ApexPumpAlarmDelta.between(old: [], new: [3, 13]) == .init(issued: [3, 13], retracted: []))
        #expect(ApexPumpAlarmDelta.between(old: [3, 13], new: [13]) == .init(issued: [], retracted: [3]))
        #expect(ApexPumpAlarmDelta.between(old: [13], new: [5, 13]) == .init(issued: [5], retracted: []))
    }

    @Test("A repeated status does not duplicate an alert") func repeatedStatus() {
        let (manager, log) = makeManager()
        manager.driver.pumpState.applyStatus(makeStatus(activeAlarmCodes: [13]), raw: [], readAtMs: 1000)
        manager.driver.pumpState.applyStatus(makeStatus(activeAlarmCodes: [13]), raw: [], readAtMs: 2000)
        #expect(log.issued.map(\.identifier.alertIdentifier) == ["pumpAlarm-13"])
    }

    @Test("A cleared alarm is retracted") func clearedAlarm() {
        let (manager, log) = makeManager()
        manager.driver.pumpState.applyStatus(makeStatus(activeAlarmCodes: [13]), raw: [], readAtMs: 1000)
        manager.driver.pumpState.applyStatus(makeStatus(activeAlarmCodes: []), raw: [], readAtMs: 2000)
        #expect(log.issued.map(\.identifier.alertIdentifier) == ["pumpAlarm-13"])
        #expect(log.retracted.map(\.alertIdentifier) == ["pumpAlarm-13"])
    }

    @Test("A reappearing alarm is issued again") func reappearingAlarm() {
        let (manager, log) = makeManager()
        manager.driver.pumpState.applyStatus(makeStatus(activeAlarmCodes: [13]), raw: [], readAtMs: 1000)
        manager.driver.pumpState.applyStatus(makeStatus(activeAlarmCodes: []), raw: [], readAtMs: 2000)
        manager.driver.pumpState.applyStatus(makeStatus(activeAlarmCodes: [13]), raw: [], readAtMs: 3000)
        #expect(log.issued.map(\.identifier.alertIdentifier) == ["pumpAlarm-13", "pumpAlarm-13"])
    }

    @Test("Forgetting the pump retracts active alarms") func forgottenPump() {
        let (manager, log) = makeManager()
        manager.driver.pumpState.applyStatus(makeStatus(activeAlarmCodes: [5]), raw: [], readAtMs: 1000)
        manager.forgetPump()
        #expect(log.retracted.map(\.alertIdentifier) == ["pumpAlarm-5"])
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail.**

```bash
xcodebuild \
  -workspace /Users/paul/Trio/Trio.xcworkspace \
  -scheme "Trio Tests" \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro,OS=18.6' \
  test \
  -only-testing:TrioTests/ApexPumpAlarmTests \
  -only-testing:TrioTests/ApexPumpAlarmLifecycleTests
```

Expected: compile failure because `ApexPumpAlarmDelta` does not exist; after adding it, the manager tests fail because no alerts are issued or retracted.

- [ ] **Step 3: Implement the delta.**

In `TrioAdapter/ApexAlerts.swift`, add below `ApexPumpAlarm`:

```swift
/// The pump alarm codes that appeared or cleared between two status reports.
struct ApexPumpAlarmDelta: Equatable {

    let issued: [Int]
    let retracted: [Int]

    static func between(old: Set<Int>, new: Set<Int>) -> ApexPumpAlarmDelta {
        ApexPumpAlarmDelta(
            issued: new.subtracting(old).sorted(),
            retracted: old.subtracting(new).sorted()
        )
    }
}
```

- [ ] **Step 4: Track and sync the codes in the manager.**

In `TrioAdapter/ApexPumpManager.swift`, add near `lastReservoir`:

```swift
private var activePumpAlarmCodes: Set<Int> = []
```

In `pumpChanged(_:)`, add `syncPumpAlarms()` at the end of the `.status` case:

```swift
case .status:
    noteDeliveryChange()
    rows.settle()
    reportReservoir()
    refreshStatus()
    syncPumpAlarms()
```

Add these methods near `pumpChanged`:

```swift
/// Issue alerts for newly active pump alarms and retract the ones that cleared.
private func syncPumpAlarms() {
    guard isOnboarded else {
        clearPumpAlarms()
        return
    }
    let new = Set(driver.pumpState.activeAlarmCodes)
    lock.lock()
    let old = activePumpAlarmCodes
    activePumpAlarmCodes = new
    lock.unlock()
    let delta = ApexPumpAlarmDelta.between(old: old, new: new)
    for code in delta.retracted {
        alerts.dismissPumpAlarm(code: code)
    }
    for code in delta.issued {
        alerts.pumpAlarm(code: code)
    }
}

/// Retract every pump alarm alert the manager is tracking.
private func clearPumpAlarms() {
    lock.lock()
    let old = activePumpAlarmCodes
    activePumpAlarmCodes = []
    lock.unlock()
    for code in old {
        alerts.dismissPumpAlarm(code: code)
    }
}
```

In `forgetPump()`, call `clearPumpAlarms()` before `settings.update`:

```swift
func forgetPump() {
    watch?.cancel()
    watch = nil
    link.release("pump removed")
    store.forgetPump(settings.state.serialNumber)
    clearPumpAlarms()
    lock.lock()
    lastSuspended = nil
    lock.unlock()
    settings.update { state in
        state.onboarded = false
        state.rows = []
        state.runningTbr = nil
    }
}
```

- [ ] **Step 5: Run the tests to verify they pass.**

```bash
xcodebuild \
  -workspace /Users/paul/Trio/Trio.xcworkspace \
  -scheme "Trio Tests" \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro,OS=18.6' \
  test \
  -only-testing:TrioTests/ApexPumpAlarmTests \
  -only-testing:TrioTests/ApexPumpAlarmLifecycleTests
```

Expected: all `ApexPumpAlarmTests` pass.

- [ ] **Step 6: Commit the ApexKit changes.**

```bash
cd /Users/paul/.apex-worktrees/2026-12-06-apexkit-xcodeproj
git add TrioAdapter/ApexAlerts.swift TrioAdapter/ApexPumpManager.swift
git commit -m "feat: alert on active Apex pump alarms"
```

- [ ] **Step 7: Commit the Trio test file.**

```bash
cd /Users/paul/Trio
git add TrioTests/ApexPumpAlarmTests.swift
git commit -m "test: cover Apex pump alarm alerts"
```

---

## Task 4: Full Verification and Simulator Check

**Files:**
- No source changes expected.
- Verify: ApexKit tests, ApexCore Xcode tests, ApexKit framework build, Trio build, Trio Apex tests.

- [ ] **Step 1: Run the core SwiftPM tests.**

```bash
swift test --package-path /Users/paul/.apex-worktrees/2026-12-06-apexkit-xcodeproj
```

Expected: all tests pass. The previous baseline was 453 tests; the new settings tests add to that count.

- [ ] **Step 2: Run the ApexCore Xcode tests.**

```bash
xcodebuild \
  -project /Users/paul/.apex-worktrees/2026-12-06-apexkit-xcodeproj/ApexKit.xcodeproj \
  -scheme ApexCoreTests \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro,OS=18.6' \
  test
```

Expected: all tests pass, including the new `ApexSettingsTests`.

- [ ] **Step 3: Build ApexKit and Trio.**

```bash
xcodebuild \
  -workspace /Users/paul/Trio/Trio.xcworkspace \
  -scheme ApexKit \
  -destination 'generic/platform=iOS Simulator' \
  build

xcodebuild \
  -workspace /Users/paul/Trio/Trio.xcworkspace \
  -scheme Trio \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro,OS=18.6' \
  build
```

Expected: both builds succeed.

- [ ] **Step 4: Run the Apex-related Trio tests.**

```bash
xcodebuild \
  -workspace /Users/paul/Trio/Trio.xcworkspace \
  -scheme "Trio Tests" \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro,OS=18.6' \
  test \
  -only-testing:TrioTests/ApexPumpAlarmTests \
  -only-testing:TrioTests/ApexPumpAlarmLifecycleTests \
  -only-testing:TrioTests/ApexReservoirTests \
  -only-testing:TrioTests/AlertHistoryStorageAckTests
```

Expected: all four suites pass. `ApexReservoirTests` remains unchanged; the alert-storage suite covers duplicate retraction.

- [ ] **Step 5: Smoke-test the settings screen.**

Launch Trio on the `iPhone 16 Pro` simulator, open the Apex pump settings, and confirm:

- Notifications still shows Signal and Duration.
- Low reservoir is a wheel picker with values 5 through 50 U.
- The footer says the pump warns on its own and Trio does not create an app alert.
- Changing the picker does not produce a time picker and does not change the displayed Signal or Duration.
- If a pump is connected, the value reads back from the pump; if no pump is available, record that the UI check was limited to the simulator.

- [ ] **Step 6: Check the worktrees.**

```bash
git -C /Users/paul/.apex-worktrees/2026-12-06-apexkit-xcodeproj status --short
git -C /Users/paul/Trio status --short
```

Expected: only the intended ApexKit files and `TrioTests/ApexPumpAlarmTests.swift` are new or modified in this work. The pre-existing dirty Trio submodules, `Trio.xcscheme`, `Localizable.xcstrings`, and the nested untracked `ApexKit/` backup remain untouched.

- [ ] **Step 7: Confirm the design and plan are committed.**

```bash
cd /Users/paul/.apex-worktrees/2026-12-06-apexkit-xcodeproj
git log --oneline -1 -- Docs/superpowers/specs/2026-12-06-apex-low-reservoir-pump-alarms-design.md
git log --oneline -1 -- Docs/superpowers/plans/2026-12-06-apex-low-reservoir-pump-alarms.md
```

Expected: both paths have a commit in the branch history. If either is missing, force-add and commit them before handing off.
