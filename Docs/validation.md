# Validation checklist

Use this file for bench and field runs. Copy the run record at the end, fill it in while the run is
going, and summarize the finished record in `Docs/status.md`. Do not paste raw logs, serial numbers,
or passwords into the repository.

## 1. Automated checks

Run these on the exact commits you are about to install:

```bash
swift test
```

From a Trio checkout root:

```bash
CI=true xcodebuild test -workspace Trio.xcworkspace -scheme ApexKit \
  -destination 'platform=iOS Simulator,name=<iPhone>,OS=<OS>' \
  -skipPackagePluginValidation -skipMacroValidation -only-testing:ApexKitTests
```

Record the test counts from the actual output. Counts change as tests are added; a run record with
a bare "tests pass" is not evidence.

Replay characterization tests for captured pump answers are part of the suites above. There is no
separate replay command.

## 2. Device capture gates

Both checks close only with a recorded export from a device build. The readable APXT check passed
on the 2026-12-16 export; deep BLE logging passed for short frames, while the full-size frame check
is still open.

### Readable APXT trace

1. Enable **Readable trace in exported log** on the pump screen.
2. Let at least one heartbeat complete.
3. Export the log and count `APXT|` lines.
4. Confirm the lines are readable, not `<private>`.

Pass: `APXT|` count is greater than zero and the lines are readable. If the count is zero, record
the blocked export path (`OSLogCapture` scope/level) in the run record instead of guessing.

### Deep BLE logging

1. Enable **Deep BLE logging (raw traffic)**.
2. Run one heartbeat and one bolus.
3. Export the log and count `DEEP|` lines.
4. Confirm the lines are not `<private>`, at least one full-size frame line is present without
   truncation, and the TX hex matches the exchange outcome.

Pass: `DEEP|` count is greater than zero, one full frame survives untruncated, and the TX hex is
byte-exact. Record the count and the longest line length you observed. Deep exports contain the
serial number and any password-change payload; handle the file as private.

## 3. Bench scenarios

Run on a real pump before calling a build field-tested. Mark each scenario pass, fail, or not run,
and write the evidence next to it.

| Scenario | What to do | Pass condition |
| --- | --- | --- |
| Pairing | Pair with serial, password, and insulin type. Try a wrong password first. | Wrong password is refused without a half-pairing. Correct pairing completes once. |
| Setup and settings | Run pump setup, change low-reservoir, alarm signal/duration, display, language, and heartbeat. Restart the app. | Values read back unchanged. No unrelated setting changes. |
| Heartbeat | Watch several cycles on the pump screen. | Status advances with the configured period. No unexplained stale state. |
| Temporary basal | Run a nonzero temp and a 0 U/h temp. Let each expire or cancel it. | Temp is enacted and finalized. Delivery returns to the scheduled rate. Exact-step rates produce no false off-step warning. |
| Bolus and SMB | Deliver a manual bolus and let an SMB run. Include an exact-step manual bolus in the 2.025 U regression case when you can. | Pump journal and daily statistics reconcile within one 0.025 U step. No delivered bolus ends as `oursNoRecord` at 0 U. No duplicate command after reconnect or relaunch. |
| External change between heartbeats | Change bolus speed or lock state on the pump itself, without telling the app, then order a bolus. | The driver latches the current speed and blockers at bolus start. Live progress does not end before the pump finishes a slow bolus. A bolus ordered while locked is refused locally or by the pump without being counted as delivered. |
| Suspend and resume | Suspend from the app and resume. Suspend on the pump and resume if the pump allows it. | Screen, driver, and pump agree. Nothing delivers while suspended. |
| Pump alarms | Use a code that occurs, or leave this unrun. | The active-alarms section names the code and the action. Settings stay blocked while it is active. The LoopKit alert issues once and retracts when the code clears. An unknown code shows its number and no guessed name. |
| Disconnect and relaunch | Drop Bluetooth, then relaunch Trio during an idle period. Repeat once with a temp basal active if planned. | Reconnect and reconciliation complete. No insulin command is sent twice. No mismatch stays unresolved without a note in the record. |
| Battery | Record volts, bars, and percent at start, at a low reading, and at the end. Use an alkaline cell. | Volts are recorded. Percent is labelled as gauge. A 0.00 V reading is recorded as suspect data, not used as evidence of an empty cell. |
| Forget and re-pair | Only at the end of a run, if planned. | Pump alarms retract, stored secrets are cleared or replaced by the new pairing, and a fresh pairing works. |

## 4. Field soak

A release-candidate claim needs one continuous closed-loop run on a single named build.

- Record the start commits before the run. If the build changes mid-run, start a new record.
- Note battery changes, refills, and every incident on the day it happens.
- Export and count at the end: loop starts and enacted determinations, temp segments/minutes/units,
  SMBs, manual boluses, reservoir start/end, read-timeout incidents, `pump_down`, `oursNoRecord`,
  `journalMismatch`/`accountOpen`, CodeFault refusals, alarm episodes.

Pass conditions:

- No unexplained lost delivery.
- No unresolved `journalMismatch` or open bolus account at the end. Acknowledged mismatches are
  recorded with their amounts.
- Read timeouts recovered by retry and counted. A rising count is a finding, not a footnote.
- No duplicate bolus or temp after a reconnect or relaunch.
- Every incident is either explained in the record or carried into `Docs/status.md`.

## 5. Past runs

| Window | Builds | Record |
| --- | --- | --- |
| 2026-12-04 … 2026-12-09 | `e7b25bf`, `20b993c`, `219579c`, `961d39d`, `90d956f` | Seven-day field review, 2026-12-09 (internal working notes) |
| 2026-12-07 … 2026-12-14 | `90d956f`, `aa87ff6`, bench `e7b25bf`, `27bdcf0` | Seven-day field review, 2026-12-14 (internal working notes) |
| 2026-12-15 | ApexKit `b50b8cf` bench build | Built for device testing. No run recorded yet. |
| 2026-12-16 | ApexKit `b50b8cf` bench build | Deep-logging bench session below. Readable APXT capture passed; deep logging passed for short frames. Slow-bolus scenario failed on stale speed latch. |
| 2026-12-17 | ApexKit `0a1307d` bench build (bolus-latch + onboarding) | Onboarding and bolus-latch bench session below. Working overall; three UI/state defects found, fixed in `6f5a069` and Trio harness `0f011bdd4`, not yet rebuilt. |

### 2026-12-17 onboarding and bolus-latch bench session

- Build: ApexKit `0a1307d` (merges of `feat/bolus-speed-latch` and `feat/onboarding`) with SyaiKit `ee0b433`.
- Onboarding: the three screens, image cards, floating action bar, search-then-password flow, signal caption, Cancel rollback and persisted setup step behaved as designed on the device.
- Bolus: speed/blocker latch and the extended watch were not reported as problems on this run.
- Defects found: (1) the found pump's caption showed CoreBluetooth's phone-local UUID instead of a useful reading; (2) `Pump setup incomplete` stayed on the home screen after setup finished until Trio restarted; (3) on a pump configured before, the "already set up" alert appeared beside the completion message.
- Follow-up: (1) and (3) fixed in `6f5a069` (signal caption, quiet setup write on onboarding); (2) fixed in the Trio harness `0f011bdd4` (recompute highlight on completion and on manager updates). None of the three has been re-run on a device yet.
- Result: pass with defects; device re-run pending.

### 2026-12-16 deep-logging bench session

- Capture: 216 `DEEP|` lines from 18:29:58 to 18:40:05, none `<private>`. Largest frame was 96 bytes, so the long-frame truncation check was not exercised. 132 readable `APXT|` lines arrived in the same window.
- Settings: heartbeat period and pump settings were written from the pump screen at the start of the window. One settings write (`control_0x32`) completed at 18:30:21.
- Lock: the pump was locked on the pump, then a 0.1 U bolus was ordered at 18:34:18. The driver sent the command from the previous picture, the pump rejected `0x12`, and the bolus was reported not started. The pump screen showed no alarm block for the lock; the lock state only becomes visible after the next picture.
- Bolus speed: speed was changed to slow on the pump after the 18:36:07 picture. A 0.1 U order at 18:36:42 was timed at normal speed, live progress ended after 8.8 s at a reported 0.025 U, and slow progress frames continued to 18:37:03. Reconciliation at 18:38:09 accounted the full ordered 0.1 U from the pump journal/statistics. A following 0.1 U order at normal speed completed in 4.5 s with 4 progress frames.
- Result: incomplete. Readable APXT capture passed. Deep logging passed for short frames (largest frame 96 bytes; long-frame truncation not exercised). The external-change scenario failed; the fix landed in `cec49a2`/`a8c9eb6` (see Update below), and the device re-run is pending.
- Update: the fresh latch and deadline extension landed in `cec49a2`/`a8c9eb6` with seam and command tests (586 SwiftPM, 91 ApexKitTests green at the time). The external-change scenario still needs its device re-run to close.

## Run record template

Copy this block for each run:

```text
Run:
Operator:
ApexKit commit:
Trio commit / build:
SyaiKit commit (if used):
iPhone / iOS:
Pump firmware / protocol:
Battery cell:
CGM:
Planned duration:
Automated checks: command, test count, result
Capture gates: APXT count / DEEP count / result
Scenario results: pass, fail, or not run, with one line of evidence each
End counts: loops, temps, SMBs, manual boluses, reservoir, timeouts, mismatches, alarms
Incidents:
Open items carried to status.md:
Result: pass / fail / incomplete
```
