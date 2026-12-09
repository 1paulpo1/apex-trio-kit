# ApexKit — seven-day log observations, 2026-12-04 … 2026-12-09

**Status:** review complete. R1 (link-aware journal reads), H1 (no-pump-data status warning), F1
(exact pump-step rates), and the false short-bolus report are fixed; APXT diagnostics are enabled
for the next field export.
**Window:** 2026-12-04 00:34 – 2026-12-09 14:25 (+03:00); 176,932 lines; about 29 MB.
**Trio:** 1.0.2 (1), dev `1.0.2.110`, branch `trio-apex-xcodeproj`, commit `7a3cfce`.
**ApexKit observed:** `90d956f`; **current:** `274e24f`; **SyaiKit:** `344752c`.
**Environment:** iOS 27.3, iPhone 16,1, Syai Ultra CGM, Apex TruCare III pump.

**Important:** this is a personal bench run, not a clinical study. The original export contained
only Apex lines at warn/error level; the raw `APXT` trace and link-level events were absent. The
host log-export mapping now includes the `apex.kit` subsystem, so the next run can validate those
events. This document records the observations as they were, then marks what changed.

## 1. Builds in the window

| ApexKit | Window | Apex lines | Observations |
| --- | --- | ---: | --- |
| `e7b25bf` | 4 Dec 00:34–14:28 | 49 (23 timeouts) | Known bolus pairing 2.025→2.05 / `oursNoRecord`; temp-rate float cancels; heartbeat came on minute 57 instead of the 2-minute grid. |
| `20b993c` | 4 Dec 14:28–5 Dec 15:51 | 37 (18) | Malformed bolus-journal record on 5 Dec 04:20 (position 7); a 0.025 U bolus was finalized normally. |
| `219579c` | 5 Dec 15:51–22:26 | 10 (5) | Quiet; read timeouts only. |
| `961d39d` | 5 Dec 22:26–7 Dec 12:20 | 55 (26) | Link teardown on 6 Dec 15:03: write timeout, control `0x33` not sent, a 5-minute heartbeat unanswered; recovered without a loop crash. |
| `90d956f` | 7 Dec 12:20–9 Dec 14:25 | 100 (42) | The build described below. |

`timeout` means the `no answer to read 0x00` incidents; each produces two lines. In total there
were 114 incidents / 228 lines and 23 other Apex lines. The command timeout is 9 s
(`ApexConst.commandTimeoutMs`).

## 2. Build `90d956f`

Window 50 h 04 min.

| Metric | Value |
| --- | --- |
| Loop starts / finished / enacted | 593 / 592 / 578 |
| Loop failed | 1 (stale CGM) |
| Not enacted: pump suspended | 12 |
| Temp basal finalized | 286 (195 at 0 U/h), 2,933 min, 6.4175 U |
| Bolus finalized | 134, 46.4 U |
| Manual boluses / SMB enacted | 33 / 101 |
| Read timeouts | 42 incidents, all recovered on the second attempt |
| `oursNoRecord` / pump alarms / `pump_down` | 0 / 0 / 0 |

### 2.1. Read timeouts — resolved as expected noise

42 incidents: `no answer to read 0x00` → `asked again, 2 of 3`; all recovered, and no command was
lost. This is the main source of log noise: 84 of the 100 Apex lines. No action is required unless
the recovered-read pattern changes.

### 2.2. Daily statistics not read — 8 Dec 12:32:07–12:32:11 — [LOW/MED] — diagnostics pending

- 12:32:07.184 — 9 of 10 records arrived; the partial answer was not accepted, and `ReadAgain`
  asked again.
- 12:32:08.808 / 12:32:11.011 — both retries were not sent: `write attempted without a ready
  connection`.
- 12:32:11.015 — `records missing and no read came whole, it is not read this time`.

Mechanism: a partial daily-statistics answer is not accepted; without today's record, the next
heartbeat would count from yesterday. The next heartbeat at 12:34 read the accumulated statistics
and caught up. The 0.575 U/h temp basal active in that window was finalized at 12:34:21 (6 min);
there was no delivery loss. The 12:33 loop slot was missed by the iOS/CGM scheduler, not by Apex.

The operator's assessment is that BLE-side packet loss during the answer is the most likely cause.
The export did not show the exact link-level reason. The event was one attempt away from
`pump_down` (2 of 3 requests unavailable), but the next heartbeat reset the counter. With APXT
enabled, the next run should show `SESS`, `BLE`, and `EXCH` events around this path.

### 2.3. Heartbeat overdue for 273 s — 7 Dec 22:49:34 — [MED] — observability fixed

- Period 2 min; threshold 2×120 + 30 = 270 s; checked every 30 s → 273 s.
- By the watchdog calculation, the last heartbeat was about 22:45:01. At 22:49:34.401 the pump was
  polled; at 22:49:34.526 the reservoir read 95.95 → 306.0 U; at 22:49:34.529 the pump answered and
  the period was set again (128 ms).
- The pump was on, the batteries were in place, and it was in **refill mode** (confirmed by the
  operator). 22:14:04 suspend, 22:46:37 resume; device setup at 22:46:51 / 22:49:46 / 22:49:57;
  the loop ran open at 22:48 and 22:53, and closed at 22:58.
- There was no `pump_down`, no alert, and no delivery command in the gap.

Interpretation: in refill mode the pump does not emit its heartbeat at the normal cadence; the
watchdog correctly restored the period. This is not a driver defect. The remaining observability
gap was 4.5 min without pump data and no user-visible warning. H1 (`6d129e5`) now shows a
"No pump data" status warning at the watchdog threshold. It is deliberately a status warning, not
an OS alert; the 12-minute signal-loss critical alert is unchanged.

### 2.4. False short-bolus — 7 Dec 20:03:44 — [LOW] — fixed in `274e24f`

SMB 0.2 U; the completion frame did not arrive in time; the command reported the last known
0.075 U as delivered. The row was finalized as 0.2 U at 20:05:11, TDD +0.20 U. There was no
delivery loss: this is the normal fallback for a lost completion frame; only the "short" message
was false.

Fix: `BolusCommand.reportsShort` now reports a shortfall only when the pump's completion frame
confirms that less insulin went in. A lost completion frame, or an accepted cancel, is not a
shortfall; the reconciliation at the next heartbeat settles the dose from the pump journal. A
regression test covers the 7 Dec case, a confirmed short delivery, an accepted cancel, an exact
delivery, and the one-step boundary.

### 2.5. Manual boluses +0.025 U — pump rounding — [INFO]

Seven manual boluses ≥1 U with a third decimal digit of 5 were delivered one 0.025 U step higher:

`1.025→1.05`, `1.325→1.35`, `1.425→1.45`, `1.625→1.65`, `2.125→2.15`, `2.525→2.55`, `2.575→2.60`.

All manual boluses <1 U were exact (`0.725`, `0.975`, `0.225`, `0.025`). This matches the pump's
0.05 U bolus step for doses ≥1 U (half-up), the same behavior as the known `2.025→2.05`. There was
no `oursNoRecord`; TDD follows the delivered dose, so the pairing fix works. This is pump behavior;
no ApexKit change is planned.

### 2.6. False rate-table warnings — [LOW] — fixed in `aa87ff6`

There were 204 warnings over seven days (`Temp basal X U/h is not on the pump's rate table`), 52 in
the current build; every temp basal was still enacted. The cause was Double rounding in
`ApexProtocol.onStep`; delivery was unaffected. F1 (`aa87ff6`) keeps rates exactly on the pump step.
The next field run should show no such warnings; there is no field data for the fix yet.

### 2.7. Reservoir and battery — recorded as-is; low-battery UI is out of scope

- Refill: 95.95 → 306.0 U at 22:49:34. `ApexPumpManager` declares 300.0 U while the pump reports
  306.0 U; the above-nominal reading after refill does not affect delivery. [INFO]
- Battery: 10% from 9 Dec 12:30 to the end of the window; there was no app-side low-battery alert.
  Status V2 battery is derived from voltage; the transient 50% at app start comes from Status V1
  (2 bars). The low-battery setting is a pump setting, not an app alert. [INFO/LOW]

Low-battery user notification is not an ApexKit responsibility. It belongs to the host app/OS
presentation layer and is recorded here only as observed; no ApexKit work item is opened.

### 2.8. Suspend/resume and refusals — not defects

Seven suspend/resume cycles in seven days, two in the current build (7 Dec 22:14–22:46 and
9 Dec 09:10–09:40); all were manual or controlled (confirmed by the operator). There were 25
skipped determinations, 12 in the current build. These are not defects.

At 22:57:32 a 0.1 U bolus was rejected by the pump with opcode `0x12` during the refill-mode test;
the test was controlled, and the app handled it correctly (no row, no delivery, `bolusFailed`).
Not a defect.

## 3. Outside Apex

- **9 Dec 03:58–04:29, 31-minute gap:** stale CGM plus iOS background scheduling. The pump kept
  running the 120-minute 0 U/h temp basal set at 02:53 for another 105 minutes; the 04:29 loop
  failed on stale CGM, and recovery finished at 04:38. There were no Apex errors. This is recorded
  as-is; iOS background scheduling and host loop timing are out of scope for ApexKit.
- **`trio.aps.loop.notActive` storm:** 9,264 issued lines over 5.5 days (six levels per loop) while
  the loop was running every 5 minutes. This is a separate Trio alerting anomaly, not Apex. It is
  recorded as-is; the ApexKit logging does not cause or fix it.

## 4. Export limitations

- The original export contained only Apex warn/error lines; `info`, `debug`, and `APXT` were absent,
  so link up/down, heartbeat-period commands, and the exact BLE disconnect reason were not visible.
  **Changed:** the host `OSLogCapture` mapping now includes `ApexTruCare → apex.kit`, so APXT info
  lines are included in the pump export. This is a one-line host-side change in
  `Trio/Sources/Logger/Export/OSLogCapture.swift`, not part of the ApexKit submodule commit. The next
  run must confirm it.
- `log.warn` and `log.error` are both exported as `Pump [error]`; severity has to be inferred from
  the text. This remains a host export limitation.
- `ReadAgain` used to write `got no answer` even when the request was never sent, which was
  misleading. **Fixed in `7230fcc`:** a read that cannot be sent because the link is down is
  reported as not made/not sent, and it is left for the next heartbeat.
- The raw frame of the lost daily-statistics record is not available, so CRC failure and parse
  failure cannot be distinguished. APXT adds link and exchange context but does not reconstruct the
  raw frame; this limitation remains.

### APXT events to check in the next export

The trace already emits these events; the export mapping is the only change needed to see them.
The exported lines are prefixed `[trace] [driver]`; grep for `APXT|` to find them.

- `SESS|open reason=…`, `SESS|ready`, `SESS|close reason=…` — connection lifetime and its reason;
- `BLE|ready`, `BLE|gatt_disconnected why=…`, `BLE|link_dead why=…` — link up and down;
- `SESS|heartbeat_period minutes=… answer=…` and `BLE|heartbeat period=…` — period changes;
- `SESS|heartbeat_grid step=… minute=… misses=…`, `SESS|heartbeat_overdue ms=… connected=…` —
  grid moves and overdue recovery;
- `EXCH|…` — request/answer timing and failures around the daily-statistics read.

## 5. Improvements and their status

1. **Log link up/down and heartbeat period, and include `ApexTrace` in the export.**
   **Implemented:** the trace already emits the events above; `Trio/Sources/Logger/Export/OSLogCapture.swift`
   now maps `ApexTruCare` to `apex.kit`. The next seven-day run validates the export.
2. **Distinguish "not sent" from "no answer" in `ReadAgain`.**
   **Fixed in `7230fcc`.** The link is checked before sending; a down link produces a "not made" or
   "not sent" message, not an unanswered read.
3. **For a journal read, retry after the link recovers (bounded wait), not two immediate sends
   during reconnect.**
   **Fixed in `7230fcc`.** The read stops while the link is down and the next heartbeat reads the
   object again; no blocking retry was added on purpose.
4. **Consider a user-visible "no pump data" alert when the heartbeat is overdue.**
   **Implemented in `6d129e5`.** It is a status warning, not an intrusive OS alert; the existing
   critical signal-loss alert at 12 minutes is unchanged.
5. **Document the heartbeat in refill mode; add a regression test for period restoration after a
   refill/power cycle.**
   **Done.** This document records the 273 s refill case; `6d129e5` adds
   `testThePeriodComesBackAfterARefillHeartbeatGap`, which covers the watchdog ask and the restored
   2-minute period.

## 6. Bottom line

The driver recovered from every read timeout, the link teardown, the partial daily-statistics
answer, and the refill-mode heartbeat gap. There was no insulin delivery loss in the reviewed
window. The real defects were the false short-bolus message and the false rate-table warnings; both
are now fixed with regression tests. The next field run should use a build from `274e24f` or newer,
export the pump log, and verify the APXT link/heartbeat events and the absence of the false
warnings.
