# ApexKit status and field-test notes

Last updated: 2026-12-09. Update this file when the code, CI, or field-test state changes.

This is the detailed status record for the independent ApexKit fork. The README stays short and
links here. The field-test numbers below are from a single self-experiment, not a clinical study.

## State

- Code baseline: `dev` at `cbfa4bc` (pairing extraction `9a76c34`).
- Design and plan: `facb949`.
- CI workflow: `.github/workflows/test.yml` at the current `dev` tip.
- UI-only low-reservoir change: `feat/pump-screen-low-reservoir` at `d195a99`; not merged into `dev`.
- SyaiKit: public `ru-backend` at `344752c`.
- Trio harness: `1paulpo1/Trio` branch `trio-apex-xcodeproj`; ApexKit submodule `90d956f`, SyaiKit
  submodule `344752c`. CI overlays the current ApexKit checkout over the submodule.
- Branches: `main` stable, `dev` integration, `feat/*` short-lived.

## CI pins

- Xcode jobs: `macos-26`; Xcode selected from `/Applications/Xcode_26.2.app/Contents/Developer`.
- Simulator: `iPhone 17` / iOS 26.2.
- Project format: `objectVersion = 100` (Xcode 26).
- Trio harness: `1paulpo1/Trio` branch `trio-apex-xcodeproj`.
- Harness submodules: ApexKit `90d956f`, SyaiKit `344752c`.
- Integration tests: `TrioTests/ApexReservoirTests` and `TrioTests/ApexPumpAlarmTests`.
- Core jobs: `core-linux` on `ubuntu-latest`, `core-macos` on `macos-26`.
- macOS jobs run sequentially (`core-macos` -> `xcode-core` -> `trio-integration`) because a hosted
  `macos-26` runner is not always available for more than one job at once.
- Triggers: pushes to `dev` and `main`, pull requests to those branches, manual dispatch.
- Logs: uploaded as workflow artifacts.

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
