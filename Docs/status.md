# ApexKit status and field-test notes

Last updated: 2026-12-15. Update this file when the code or field-test state changes.

This is the detailed status record for the independent ApexKit fork. The README stays short and
links here. The field-test numbers below are from a single self-experiment, not a clinical study.

## State

- Code baseline: `dev` at `32b911c` (wave4 merge `feat/wave4-performance-simplification`; wave3
  merged at `27bdcf0`, wave2 at `2226859`, wave1 at `d25813e`).
- Dec-14 fixes: branch `feat/dec14-fixes` at/after `3289cce`, based on `32b911c` and **not yet merged
  into `dev`** — replay characterization tests for the 2026-12-14 pump answers (`b0084d0`),
  CodeFault self-heal (`f46775d`, `297e127`), the opt-in readable APXT trace (`9232615`,
  `3289cce`), and deep BLE logging (`f3bf7aa..936ce8f`; see Deep logging below). `swift test`:
  580 passing on this branch.
- Design and plan: `facb949`.
- Automation: none. The GitHub Actions workflow was removed on 2026-12-09 after hosted macOS
  runners repeatedly timed out. The last run (`48290926463`) failed because `core-macos`,
  `xcode-core`, and `trio-integration` were canceled after 15 minutes without a runner.
- UI-only low-reservoir change: `feat/pump-screen-low-reservoir` at `d195a99`; not merged into `dev`.
- SyaiKit: public `ru-backend` at `344752c`.
- Trio harness: `1paulpo1/Trio` branch `trio-apex-xcodeproj`; ApexKit submodule `90d956f`
  (as of 2026-12-09; not re-checked 2026-12-14), SyaiKit submodule `344752c`. The submodule
  commit is an ancestor of `dev`, so it remains reachable after the retired feature branch
  is deleted.
- Branches: `main` stable, `dev` integration, `feat/*` short-lived.

## Local verification

- Core package: `swift test`.
- Core Xcode tests: `xcodebuild -project ApexKit.xcodeproj -scheme ApexCoreTests \
  -destination 'platform=iOS Simulator,name=iPhone 17' test`; Xcode 26.2 or newer.
- Project format: `objectVersion = 100` (Xcode 26).
- Trio integration: run from a local Trio workspace using the harness above; it is not part of this
  repository's automation.

## Field-test coverage

Issue #4 covers 37 h 12 min on Trio 1.0.2 + ApexKit against an Apex TruCare III. The log is split
across ApexKit `e7b25bf` (about 14 h) and `20b993c` plus UI-only changes (about 23 h).

| Item | Value |
| --- | --- |
| Loop starts | 435; 417 determinations enacted |
| Temp basal | 219 commands; 216 finalized segments; 2,113 min; 15.3225 U |
| SMBs | 76; 6.325 U |
| Manual boluses | 16 |
| Reservoir | 202.375 U to 161.900 U |
| Suspend/resume | 2 cycles; both start paths exercised |
| Lost delivery | none observed in the log |

Environment: Trio 1.0.2, iOS 27.3, iPhone 16,1, Apex firmware 1.1.1 / protocol 4.12, Syai Ultra CGM.
The reservoir change is accounted for by the logged delivery; all but about 1 U is scheduled basal in
the short gaps between temp segments. Raw logs are private; issue #4 is the public summary.

A later 7-day log on ApexKit `90d956f` (2026-12-04 to 09) is summarized in
[Docs/2026-12-09-seven-day-log-observations.md](2026-12-09-seven-day-log-observations.md). It covers
one skipped daily-statistics read after BLE packet loss (8 Dec 12:32) and one 273 s heartbeat gap in
refill mode (7 Dec 22:49; pump on, battery in — expected pump behavior, watchdog restored it).

The follow-up 07–14.12 window (export 2026-12-07 15:31 – 2026-12-14 15:30 +03:00, on ApexKit
`90d956f` / `aa87ff6` / bench `e7b25bf` / `27bdcf0`) is summarized in
[Docs/2026-12-14-seven-day-log-observations.md](2026-12-14-seven-day-log-observations.md). Headlines:
the `aa87ff6` rate fix is verified in the field (false on-step warnings 29/51 → 0; the remaining
warnings are genuine off-step rates logged by Trio and are out of ApexKit's scope); 91 recovered
`no answer to read 0x00` incidents; and the 14 Dec CodeFault lock-out (03:25–03:37 on `27bdcf0`),
which recovered only by operator forget/re-pair — the self-heal and readable-trace opt-in under
Known issues come from that incident.

## Known issues and failure modes

The two upstream fixes are in `dev` (`291219c`, `82f6de4`), but only the temp-rate fix has meaningful
post-fix coverage.

### Bolus pairing (upstream PR #2)

- A 2.025 U manual bolus was recorded by the pump as 2.05 U, one 0.025 U step higher.
- `BolusAccount.pair` rejected the row; reconciliation finalized the manual row at 0 U and raised
  `oursNoRecord` with "delivered 0.000 U". Delivery was not lost; the accounting row was wrong.
- Fix `7821d1b` (integrated as `291219c`). **Not proven fixed:** the only post-rebuild manual bolus
  was 0.725 U, already on the pump's 0.025 U step. No regression was seen, but the fix was not
  exercised on an exact-step order.
- Upstream: [PR #2](https://github.com/russoturisto2026-create/apex-trio-kit/pull/2).

### Temp-rate float mismatch (upstream PR #3)

- `0.725` and `1.025` were logged as `0.7250000000000001024` and `1.0250000000000002048` against the
  pump history's `0.725` and `1.025`.
- Trio canceled the temp; one cycle ran at 0 U/h instead of the intended rate. The next cycle
  restored basal; no delivery was lost.
- Fix `8dc0fa3` (integrated as `82f6de4`). No recurrence in 23 h after the fix.
- Upstream: [PR #3](https://github.com/russoturisto2026-create/apex-trio-kit/pull/3).

### Protocol and parser events

- 39 read timeouts, each retried; no command was lost. The raw log records two lines per incident.
- One heartbeat arrived at minute 57 instead of the 2-minute grid; no effect.
- One malformed bolus-journal record (`position 7, read 1 of 3`); the driver logged it and continued;
  the 0.025 U bolus at 04:20 finalized normally.

### CodeFault lock-out and self-heal (2026-12-14)

- On 14 Dec 03:25–03:37 (`27bdcf0`) the pump answered the bolus journal full (128 records) but
  not laying over the driver's cells; every whole-journal check broke with `CodeFault` and the
  driver refused all insulin commands until the operator forgot/re-paired and acknowledged the
  `journalMismatch`/`accountOpen` alert (6.225 U of the day's bolus field had no journal record).
  The fail-safe itself behaved as designed; the defect was liveness: an identically breaking
  journal never recovered on its own. Whether the pump physically lost its 13.12 records on the
  02:41–03:00 power intervention or returns its ring in physical order cannot be told from the
  warn-level export (APXT trace `<private>`). See
  [Docs/2026-12-14-seven-day-log-observations.md](2026-12-14-seven-day-log-observations.md) §2.3.
- Fix on `feat/dec14-fixes` (`f46775d`, `297e127`; not yet merged into `dev`): consecutive
  breaks of the **same whole bolus journal** (daily statistics excluded — they change every
  heartbeat) are counted in `Reconciliation.run`'s catch, outside the failed transaction and
  only for the journal judged in that attempt; the count survives restart and resets on any
  journal change or successful reconciliation. On the **3rd identical break** the cached whole
  journal is settled as new, still drawing `journalMismatch`/`accountOpen` when the day's field
  is unplaced. Breaks 1–2 are unchanged (nothing kept, user told); `emptyTooSoon` (5 h) and the
  acknowledgement gate are untouched. **Not yet field-proven:** no real-pump run has exercised
  the self-heal; the 14 Dec pump answers are pinned as replay tests (`b0084d0`). The length-framing
  change (`63020bd`) reset persisted break hashes once: the first identical break after upgrading
  mismatches the stored hash and restarts the count at 1 — the fail-safe direction, tolerating one
  extra break before self-heal can fire.

### Readable APXT trace opt-in — device capture not yet verified

- The trace has been exported as `<private>` (zero `APXT|` lines in the 07–14.12 export), so the
  Dec-09 SESS/BLE/EXCH validation item is still open.
- Fix on `feat/dec14-fixes` (`9232615`, `3289cce`; not yet merged into `dev`): trace events go
  through a dedicated `ApexLog.trace` channel, logged at notice/`.public` **only** when the
  persisted `tracePublicInLog` setting is on (default off; privacy default unchanged), exposed
  as the pump-screen toggle "Readable trace in exported log". Serial fields were removed from
  trace events in the audit.
- **Known issue / gate:** the Step-9 device capture check has **not been run** — the ApexKit
  worktree has no Trio harness/pump to capture from. Before merge, the operator must enable the
  toggle on a device running the Trio harness built with this ApexKit, let one heartbeat run,
  export the log, and confirm `APXT|` lines are present and not `<private>`. If the count is
  still 0, the `OSLogCapture` scope/level is the blocker to report. Until then the readable
  trace is implemented but unverified on a device.

### Deep logging (`deepLogging`) — device capture not yet verified

- Implemented on `feat/dec14-fixes` (not yet merged into `dev`): `deepLogging` is
  default-off and persisted, and when on logs verbatim raw traffic (serial + any
  `0x35` password-change payload included) into exports at roughly 1–2 MB/day.
  For offline analysis, sort by seq/epoch-ms: cross-queue emission can invert file
  order, so a later-seq line can appear earlier in the file. TX lines are attempts,
  not proof of delivery — cross-check the EXCH outcome for whether the frame was
  actually sent.
- **Known issue / gate:** the on-device capture check has **not yet been run** and
  is a pre-merge operator gate on the Trio harness: toggle on → one heartbeat +
  one bolus → export → confirm `grep -c "DEEP|"` > 0, lines not `<private>`, at
  least one full-size frame line present **untruncated** (longest legitimate
  line ≈790 chars), and the TX hex **byte-exact** against the known exchange.
  Record the observed `DEEP|` count when run. Until then deep logging is
  implemented but unverified on a device.

### Code limitations

- Low reservoir is a pump-side setting. Trio writes it; it does not create an app-side low-reservoir
  alert.
- Suspend is indefinite. The app does not resume delivery on its own.
- Full pump lock is not implemented; the pump screen says so.

## Upstream references

- Original project: [russoturisto2026-create/apex-trio-kit](https://github.com/russoturisto2026-create/apex-trio-kit).
- Protocol: [apex-trucare-III-protocol](https://github.com/russoturisto2026-create/apex-trucare-III-protocol).
- Field report: [issue #4](https://github.com/russoturisto2026-create/apex-trio-kit/issues/4).
- Upstream PRs #1 to #3 were closed without merge.
