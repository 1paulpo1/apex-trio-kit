# ApexKit status

Updated 2026-12-19. Evidence so far comes from one pump and one phone. Where a row says
"supported", read it as implemented and unit-tested unless the same row says field-tested.

## Snapshot

| Item | Value |
| --- | --- |
| Latest bench build | ApexKit `0a1307d` with SyaiKit `ee0b433` (SyaiKit PR #5), built 2026-12-17. Device run recorded in [Docs/validation.md](validation.md) §5. Onboarding fixes `6f5a069` (ApexKit) and `0f011bdd4` (Trio harness) are committed but not yet in a bench build. |
| Branches | `dev` is the integration/default branch. Local `dev` is ahead of `origin/dev` and is not pushed as a release at this update. `main` is an older snapshot that does not track `dev`. |
| Tests at `6f5a069` | `swift test`: 588 passing. ApexKitTests in a Trio workspace: 130 passing. A further pump-screen refactor is in progress on `dev`. |
| Automation | None. The GitHub Actions workflow was removed on 2026-12-09 after hosted runners timed out. |
| License | AGPL-3.0. Trio adopted AGPL-3.0 in [nightscout/Trio#1840](https://github.com/nightscout/Trio/pull/1840), so the license no longer blocks integration. |

Internal specs and plans under `Docs/superpowers/` are local working documents. This file, the
dated field logs, and the upstream issue below are the published record.

## Tested environment

| Environment | Builds | Evidence |
| --- | --- | --- |
| iPhone 16,1, iOS 27.3, Trio 1.0.2, Apex firmware 1.1.1 / protocol 4.12, Syai Ultra CGM | `e7b25bf`, `20b993c`, `90d956f` | Issue #4 (37 h 12 min) and the [2026-12-09 log review](2026-12-09-seven-day-log-observations.md) |
| Same bench | `aa87ff6`, `27bdcf0`, bench `e7b25bf` | [2026-12-14 log review](2026-12-14-seven-day-log-observations.md) |

Field evidence covers protocol 4.12 only. Firmware 1.0.6.25 / protocol 4.10 and 4.11 are
code-supported by the protocol layer and have no field record yet. See roadmap gate G5 in
[Docs/roadmap.md](roadmap.md).

## Open gates

| Gate | State | Closes when |
| --- | --- | --- |
| Readable APXT trace capture | Implemented and merged in `460f178`; the 2026-12-16 export carried readable `APXT|` lines. Long-frame truncation was not exercised. | The capture check in [Docs/validation.md](validation.md) §2 passes on a recorded export with a full-size frame. |
| Deep BLE logging capture | Implemented and merged in `460f178`; the 2026-12-16 export carried 216 `DEEP|` lines, none `<private>`. The longest frame was 96 bytes, so the long-frame check is open. | The capture check in [Docs/validation.md](validation.md) §2 passes on a recorded export with an untruncated full-size frame. |
| Bolus-pairing regression | Fix merged. The exact-step case has not been exercised on a pump since the rebuild. | The 2.025 U scenario in [Docs/validation.md](validation.md) §3 records the accounting outcome. |
| CodeFault self-heal | Merged in `460f178`, covered by replay tests built from the 2026-12-14 pump answers. No real-pump occurrence since. | A field occurrence settles without forget/re-pair, or the PR description accepts replay-only evidence. |
| Current-build soak | The `0a1307d` bench build has no recorded soak; the 2026-12-17 run covered onboarding and bolus-latch scenarios only. | One recorded run meets the pass conditions in [Docs/validation.md](validation.md) §4. |

## Known issues

| Issue | State | Evidence |
| --- | --- | --- |
| Bolus pairing rejected a 2.05 U pump record for a 2.025 U order and finalized the row at 0 U (`oursNoRecord`). Delivery happened; the accounting row was wrong. | Fix merged (`291219c`, upstream PR #2). Proof open, see gates above. | [Upstream PR #2](https://github.com/russoturisto2026-create/apex-trio-kit/pull/2) |
| Float mismatch cancelled temp basals at 0.725 and 1.025 U/h for one cycle. | Fixed (`82f6de4`, upstream PR #3) and verified in the field: false on-step warnings went 29/51 to 0/60 after `aa87ff6`, with no recurrence in the follow-up window. | [Upstream PR #3](https://github.com/russoturisto2026-create/apex-trio-kit/pull/3), [2026-12-14 log review](2026-12-14-seven-day-log-observations.md) |
| CodeFault lock-out on 2026-12-14: the pump returned a full journal that never laid over the driver cells, and every insulin command was refused until forget/re-pair. | The fail-safe held. Self-heal merged in `460f178`; field proof open, see gates above. | [2026-12-14 log review](2026-12-14-seven-day-log-observations.md) §2.3 |
| Read timeouts (`no answer to read 0x00`). | 114 incidents in the Dec-09 window and 91 in the Dec-14 window, all recovered on retry with no command lost. Monitor the count on each run. | [2026-12-09 log review](2026-12-09-seven-day-log-observations.md), [2026-12-14 log review](2026-12-14-seven-day-log-observations.md) |
| Stale driver state after a change made on the pump between heartbeats. On 2026-12-16 the bolus speed was switched to slow on the pump after the last picture; the driver still timed a 0.1 U order at normal speed, ended live progress at 0.025 U after 8.8 s, and the journal later accounted the full 0.1 U. A lock applied in the same gap is likewise invisible to the driver and screen until the next picture, so a bolus sent then is rejected by the pump instead of locally. | Fixed in code (`cec49a2`, `a8c9eb6`): speed and blockers are latched from a fresh status read at bolus start (nil read sends nothing), and the completion deadline extends while the delivered amount advances. Covered by seam/command tests; the on-device re-run of the external-change scenario is still pending. | [Validation run record, 2026-12-16](validation.md#2026-12-16-deep-logging-bench-session) |
| Onboarding issues found on the 2026-12-17 bench run: the found pump showed CoreBluetooth's phone-local UUID as an address; the home screen kept `Pump setup incomplete` after setup until relaunch; an already-configured pump raised the `Apex: pump settings` "already set up" alert beside the completion message. | Fixed: `6f5a069` shows the advertisement signal instead of the UUID and keeps the already-set-up notice off onboarding; Trio harness `0f011bdd4` recomputes the highlight on completion and on manager updates. Not yet verified on a device. | [Validation run record, 2026-12-17](validation.md#2026-12-17-onboarding-and-bolus-latch-bench-session) |

## Limitations

- The battery percentage is calculated from voltage or bars. It is an alkaline gauge, with volts
  as the measured value. Other chemistries are unsupported and can read far from the remaining
  charge.
- Low-reservoir warning is pump-side. Trio writes the threshold and creates no app-side alert.
- Suspend continues until someone resumes it. The app does not resume delivery on its own.
- Full pump lock is not implemented. The pump screen says so.

## Local verification

```bash
swift test
```

From a Trio checkout root, the adapter and pump-screen model tests run in the Trio workspace. See
[Docs/validation.md](validation.md) §1 for the exact command.

## Published record

- [Issue #4](https://github.com/russoturisto2026-create/apex-trio-kit/issues/4): first field report.
- [2026-12-09 seven-day observations](2026-12-09-seven-day-log-observations.md)
- [2026-12-14 seven-day observations](2026-12-14-seven-day-log-observations.md)
- [2026-12-14 session summary](2026-12-14-dec14-fixes-session-summary.md)

Upstream: [apex-trio-kit](https://github.com/russoturisto2026-create/apex-trio-kit) and the
[protocol research](https://github.com/russoturisto2026-create/apex-trucare-III-protocol).
