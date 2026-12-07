# Apex low reservoir threshold and active pump alarms

Date: 2026-12-06
Status: Approved in conversation
Decision: Units-only low reservoir setting; per-code LoopKit alerts for active pump alarms

## Intent

The Apex pump has its own low-reservoir warning and its own active alarm list. Trio can already
read and write the pump's settings block, and already receives the pump's active alarm codes in each
status. This change exposes only the useful, reliable part of the low-reservoir setting and turns
active pump alarms into app alerts.

The low-reservoir **time** setting is deliberately not exposed. The pump estimates time from its
basal schedule and its own IOB; in a closed loop Trio constantly writes temporary basal rates, so
that estimate is not reliable enough to present as a user setting. The pump still keeps its current
time value, and Trio preserves it when writing the settings block.

The low-reservoir warning itself is pump-side. Trio only writes the threshold; it does not create an
app alert for low reservoir. The pump beeps on its own.

## Goals

- Add a **Low reservoir** wheel picker to the existing Notifications section of the Apex pump
  settings screen.
- Offer the pump menu's confirmed range: 5...50 U in 1 U steps.
- Write only `lowInsulinUnits` through the existing whole-block `changeSettings` path.
- Preserve the current `lowInsulinHalfHours` value without exposing or changing it.
- Show active pump alarm codes as LoopKit alerts with known names where the code is confirmed.
- Issue each active code once, retract it when it clears, and retract all pump-alarm alerts when the
  pump is forgotten.
- Keep the existing pump settings UI, connection header, reservoir behavior, and tests intact.

## Non-goals

- No low-reservoir time picker or time write.
- No app-side low-reservoir alert.
- No pump event or alarm-history writes; `PumpAlarmType` is not used in this slice.
- No refill history, extended bolus, presets, or profile changes.
- No dosing changes and no protocol changes.
- No labels for unconfirmed alarm codes.

## Anti-goals

- Do not show a low-reservoir time that Trio cannot estimate reliably.
- Do not create a second low-reservoir alarm in the app while the pump already alarms.
- Do not reissue the same active alarm on every status update.
- Do not retract an alarm while its code is still active.
- Do not call code 8 occlusion, or otherwise guess a label, until the code is confirmed.
- Do not write any settings field other than the one the user changed.

## Constraints

- The pump menu range for low reservoir is 5...50 U, step 1 U. This was checked in the pump menu.
- `lowInsulinUnits` and `lowInsulinHalfHours` are bytes in the settings payload; the protocol does
  not define a narrower range.
- The low-reservoir beep uses the pump's existing Signal and Duration settings. There is no separate
  low-reservoir interval field in the captured settings block.
- Confirmed alarm code labels:
  - `3` button error
  - `5` battery depleted
  - `13` reservoir empty
  - `14` daily limit (confirmed by the pump screen label, not by a second observation)
- Codes `1`, `2`, and `8` remain unverified and must use a generic label.
- Active alarm slots are `a3/00` offsets 56-59 and are partly assumption-based; code 0 means empty.
- Alerts go through `ApexAlerts`, which is already wired to `PumpManagerDelegate`.
- Alert identifiers are `pumpAlarm-<code>`.
- Pump alarms are safety events and use `.critical` interruption level, like the existing
  `accountOpen` alert.
- ApexKit targets use iOS 17.6 and Swift 5.0.
- Do not touch unrelated dirty Trio work or the nested untracked backup in the ApexKit worktree.

## Approaches considered

### Option 1: Units-only threshold and per-code LoopKit alerts (chosen)

Use the existing settings block and `changeSettings` for the units picker. Use the existing
`ApexAlerts` plumbing for active alarms, with one alert per active code and a set difference in
`ApexPumpManager` to issue and retract only changes.

This is the smallest change that delivers the user-visible value. It keeps the pump's own warning
authoritative, avoids an unreliable time setting, and gives each known alarm its own alert and
identifier.

### Option 2: Units and time pickers

Rejected. The pump's time estimate depends on its basal schedule and IOB. Closed-loop temporary
basal rates make that estimate unreliable, and exposing it would invite users to tune a number Trio
cannot make meaningful.

### Option 3: App-side low-reservoir alert

Rejected. The pump already alarms at the threshold. A second app alert would duplicate the pump's
alarm and would suggest Trio is driving the warning when it is not.

### Option 4: One combined pump-alarm alert

Rejected. A single alert cannot be retracted per code when one of several alarms clears, and it
loses the known alarm names. One alert per code maps cleanly to the pump's active-code set.

## Chosen design

### Low reservoir units

In `ApexPumpScreen.notificationsSection`, after `Duration`, add:

```swift
Picker("Low reservoir", selection: lowReservoirUnitsBinding) {
    ForEach(ApexSettings.lowInsulinUnitsRange, id: \.self) { units in
        Text("\(units) U").tag(units)
    }
}
.pickerStyle(.wheel)
```

The binding reads `settings.lowInsulinUnits` and writes through:

```swift
model.changeSettings { $0.lowInsulinUnits = value }
```

No time binding is added. The whole-block write takes `lowInsulinHalfHours` from the current pump
settings, so the existing time value is preserved.

`ApexSettings` gets a public constant:

```swift
/// The pump menu's range for the low insulin warning, U.
public static let lowInsulinUnitsRange = 5...50
```

The footer becomes:

> The pump warns on its own when the reservoir falls below this level. Trio only writes the setting
> and does not create an app alert for it. The pump has no separate volume; Duration is how long its
> alarm signal lasts.

The picker remains inside the existing `Group` that is disabled when settings cannot be changed.

### Pump alarm model and alert methods

`ApexAlerts.swift` gets a small pure model:

```swift
struct ApexPumpAlarm: Equatable {
    let code: Int
    var title: String { ... }
    var body: String { ... }
}
```

Exact strings:

| Code | Title | Body |
|---|---|---|
| 3 | Apex: button error | The pump reports a button error. Clear the alarm on the pump. |
| 5 | Apex: pump battery depleted | Replace the pump battery now. |
| 13 | Apex: reservoir empty | Change the reservoir now. |
| 14 | Apex: daily limit reached | The pump's daily insulin limit has been reached. Check the pump. |
| other | Apex: pump alarm (code N) | The pump reports alarm code N. Check the pump and clear the alarm. |

Code 14 gets a comment in the code that it is a screen-label observation. Codes 1, 2, and 8 use the
generic row; code 8 is not labeled occlusion.

`ApexAlerts` gets:

```swift
static func pumpAlarmName(_ code: Int) -> String  // "pumpAlarm-<code>"
func pumpAlarm(code: Int)                         // issue, urgent: true
func dismissPumpAlarm(code: Int)                  // retract the matching identifier
```

`pumpAlarm(code:)` builds `ApexPumpAlarm(code:)`, calls the private `show` with `urgent: true`, and
uses `pumpAlarmName(code)` as the alert name. `dismissPumpAlarm(code:)` retracts the same identifier.

### Alert lifecycle

`ApexPumpManager` keeps the codes it has already handled. The set is also saved in
`ApexManagerState.activePumpAlarmCodes`, so a later app launch can retract an alarm that cleared
while the app was not running:

```swift
private var activePumpAlarmCodes: Set<Int> = []
```

A small pure delta type keeps the comparison testable:

```swift
struct ApexPumpAlarmDelta: Equatable {
    let issued: [Int]
    let retracted: [Int]
    static func between(old: Set<Int>, new: Set<Int>) -> ApexPumpAlarmDelta
}
```

`syncPumpAlarms()` runs on every `.status` change on a private serial queue:

1. If the manager is not onboarded, clear all tracked pump-alarm alerts and return.
2. Take `Set(driver.pumpState.activeAlarmCodes)` as the new set.
3. If it differs from the tracked set, replace it and compute the delta.
4. Retract cleared codes, then issue new codes.
5. Save the new set in `ApexManagerState`, so a relaunch can retract it later.

Consequences:

- A repeated status with the same codes produces an empty delta and no new alert.
- A code that disappears is retracted.
- A code that disappears and later reappears is issued again.
- A code that clears while the app is terminated is retracted on the first status after launch,
  because the set survives in the manager's raw state.
- Multiple simultaneous codes produce one alert per code.
- Acknowledging an alert does not change the tracked set; while the code remains active it is not
  reissued.
- `forgetPump()` sets `onboarded = false`, clears the saved codes, and retracts all tracked
  pump-alarm alerts on the same serial queue. A status cannot interleave between those steps.
- A status after `forgetPump()` sees `isOnboarded == false` and clears again harmlessly.
- On the app side, a retraction clears every unacknowledged history row for the identifier, not
  just the first, so a cold-start replay plus a genuine re-issue cannot leave a duplicate behind.

No pump events are written and no `PumpAlarmType` mapping is added in this slice.

## Tests

- `ApexSettingsTests`
  - `lowInsulinUnitsRange` is `5...50`.
  - Changing `lowInsulinUnits` leaves `lowInsulinHalfHours` and every other field unchanged.
- `TrioTests/ApexPumpAlarmTests`
  - Codes 3, 5, 13, and 14 produce the exact titles and bodies above.
  - Codes 1, 2, and 8 produce the generic title/body and do not mention occlusion.
  - `pumpAlarm(code:)` issues one alert with identifier `pumpAlarm-<code>` and `.critical` level.
  - `dismissPumpAlarm(code:)` retracts the same identifier.
  - `ApexPumpAlarmDelta` returns only issued and retracted changes.
  - A manager status with a code issues once; a repeated status does not duplicate it; a cleared
    status retracts it; a reappearing code issues again.
  - A relaunch with a saved active code does not reissue it; a relaunch after the code cleared
    retracts it.
  - `forgetPump()` clears onboarding, retracts an active pump alarm, and a status after it does not
    issue again.
  - `AlertHistoryStorage.removeAllAlerts` removes every unacknowledged duplicate for one manager and
    leaves acknowledged history alone.

## What is left to the builder

- Place the new strings in the existing `ApexAlerts.swift` style; do not start a separate
  localization migration.
- Use the existing `ApexSettings` whole-block change path; do not add a second settings write path.
- Keep the picker in the existing Notifications `Group` so the existing disabled/busy behavior
  applies.
- Verify the wheel picker on the simulator and, if a pump is available, check that changing the
  value reads back from the pump.
- No protocol, dosing, or pump-event work.

## Approval

Approved in conversation on 2026-12-06 with two corrections: the low-reservoir time setting is not
exposed, and the units range is 5...50 U with a wheel picker. The implementation plan is the next
gate; no product code is written before that plan is reviewed.
