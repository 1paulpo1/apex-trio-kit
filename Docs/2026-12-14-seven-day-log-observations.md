# ApexKit — seven-day log observations, 2026-12-07 … 2026-12-14

**Status:** review complete. The `aa87ff6` rate fix is verified in the field; the false short-bolus
fix (`274e24f`, in `27bdcf0`) was present but never triggered in this window; link-aware reads
(`7230fcc`) behaved in the builds that carry them. The 14 Dec CodeFault lock-out recovered only by an operator forget/re-pair; a self-heal
(three identical whole-journal breaks settle as new) and an opt-in readable APXT trace are
implemented on branch `feat/dec14-fixes` (not yet merged into `dev`). The device capture check
for the readable trace has **not** been run — it is an operator gate before merge. The remaining
rate-table warnings are Trio-host log noise and are out of ApexKit's scope (see §2.1).
**Window:** 2026-12-07 15:31 – 2026-12-14 15:30 (+03:00). This is the follow-up window to
[2026-12-09-seven-day-log-observations.md](2026-12-09-seven-day-log-observations.md): the export
starts inside that review's window (`90d956f` segment, from 7 Dec) and extends past its end
(9 Dec 14:25) to 14 Dec.
**Trio builds:** `.110` with ApexKit `90d956f` and `aa87ff6`; bench `.109` with `e7b25bf`;
`.133` with `27bdcf0`.
**ApexKit observed:** `90d956f`, `aa87ff6`, bench `e7b25bf`, `27bdcf0`; **current branch:**
`feat/dec14-fixes` at/after `3289cce` (based on `dev` `32b911c`); **SyaiKit:** `344752c`.
**Environment:** iOS 27.3, iPhone 16,1, Syai Ultra CGM, Apex TruCare III pump (carried over from the Dec-09 review — same bench setup).

**Important:** this is a personal bench run, not a clinical study. The export again contains
warn/error-level lines; the raw `APXT` trace is absent (every trace line is `<private>`, zero
`APXT|` lines), so link-level causes often cannot be established from the log alone. This
document records the observations as they were, then marks what changed.

**Counting note:** where a per-build volume is quoted below, the metric is the number of
`Trio [Pump] Pump status:` lines per build — 685 / 1057 / 14 / 205 in the table order in §1.
These are log lines, **not** pump cycles, and are not used as a cycle count anywhere in this
document.

## 1. Builds in the window

| Trio | ApexKit | `Pump status:` lines | Observations |
| --- | --- | ---: | --- |
| `.110` | `90d956f` | 685 | Segment from 7 Dec 15:31 (export start). 29 of 51 rate-table warnings were the on-step float artifact fixed by `aa87ff6`. |
| `.110` | `aa87ff6` | 1057 | False on-step rate warnings drop to 0 of 60. Link-aware reads (`7230fcc`, 9 Dec) are included in this build. |
| bench `.109` | `e7b25bf` | 14 | Short bench segment on the older `e7b25bf` bench build, recorded separately from the field segments. Installed on the evening of 13 Dec for a Syai V1.5 bench test, with no field evidence attributed to it. At 14 status lines it is a bench check, not a field run; it carries no evidence for or against the `90d956f` → `aa87ff6` change and is recorded for completeness. |
| `.133` | `27bdcf0` | 205 | Wave-3 merge build (`27bdcf0`, 13 Dec). Contains the 14 Dec CodeFault lock-out (§2.3). |

## 2. Per-build findings

### 2.1. Rate-table warnings — float artifact fixed; the rest is Trio-host noise — [LOW]

The Dec-09 review (§2.6 there) recorded false warnings caused by Double rounding in
`ApexProtocol.onStep`: rates that were exactly on the pump's 0.025 U/h step were logged as not
on the rate table. `aa87ff6` ("keep rates on the pump step exact") fixed that inside ApexKit,
and the fix is now **verified in the field**: on-step false warnings go from 29/51 on `90d956f`
to 0/60 on `aa87ff6` and 0/17 on `27bdcf0`.

The warnings that remain (128 lines in the window) are genuine off-step rates — hundredths
against the pump's 0.025 step. The driver rounds at send, so delivery was unaffected: 123 of
the 128 warned temp basals were enacted; the 5 exceptions are the CodeFault lock-out attempts
of 03:28–03:34 on 14 Dec (§2.3), not rate rejections.

These remaining lines originate in Trio's `APSManager` logging (`Temp basal … is not on the
pump's rate table`), not in ApexKit. Removing that warning was considered during this review
(spec D3) and then **descoped by an explicit scope ruling on 2026-12-14: this work touches only
the ApexKit repository; Trio is out of scope.** The partial Trio edits made under D3 were
reverted and no Trio change exists. The warning therefore remains as Trio-host-side log noise;
it is recorded here as remaining noise, not as fixed or as planned ApexKit work. D3 is
superseded by that ruling.

### 2.2. Read timeouts — 91 recovered — [INFO]

91 incidents of `no answer to read 0x00` across all builds in the window, all recovered on the
in-driver retry, no command lost, mostly at heartbeat-second `:09`. Same pattern as the Dec-09
window (114 incidents there); no evidence of harm. Monitor only; no production change in this
work.

### 2.3. CodeFault lock-out — 14 Dec 02:41–03:37, build `27bdcf0` — [MED] — self-heal implemented on `feat/dec14-fixes`

- 02:41 — the link went down. Cause not established by the log; the operator reports a
  battery/power intervention in the 02:41–03:00 window, and the sustained battery reading jumps
  7% → 63% at 03:00, inside the empty window below.
- 02:44:12–03:20:12 — the pump answered the bolus journal **empty** for 36 min.
- From 03:20 — the pump answered the journal full (128 records) but the answer did not lay over
  the driver's cells; whole-journal breaks repeated at 03:25, 03:30, … The daily-statistics
  answer changed between breaks (slot 0 moved) while the bolus frames did not.
- 03:25–03:37 — the driver refused all insulin commands (`CodeFault`, the pre-existing fail-safe,
  unchanged since `e7b25bf`) until the operator **forgot and re-paired** the pump and
  acknowledged a `journalMismatch`/`accountOpen` alert: 6.225 U of the day's bolus field had no
  journal record.
- The pump's own latest-bolus answer in that window contains no records between 2026-12-12 17:03
  and 2026-12-14 03:23 except the newest, and its daily-statistics slots 1–9 carry month-09
  dates. Whether the pump journal physically lost its 13.12 records on power loss, or returns
  its ring in physical order, cannot be told from warn-level logs — the APXT trace that would
  show the exchange timing was exported as `<private>` (§3).

The fail-safe behaved as designed: nothing was kept on a break, the user was told, and the
`accountOpen` acknowledgement still gated delivery after re-pair. The defect was liveness, not
safety: a journal that breaks reconciliation identically forever required a manual re-pair to
escape.

**Self-heal (implemented on `feat/dec14-fixes`, commits `f46775d`/`297e127`; not merged into
`dev`):** when a whole-journal check throws `CodeFaultError`, the driver now counts consecutive
breaks whose **whole bolus journal is identical** (the daily statistics are excluded — basal
delivery legitimately changes them every heartbeat, and slot 0 changed between the 03:25 and
03:30 breaks while the bolus frames did not). Counting happens in `Reconciliation.run`'s catch,
outside the failed transaction (a count stored inside it would be rolled back), and only for
the whole journal judged in that attempt (cached when read); the count survives an app restart
and resets on any journal change or successful reconciliation. On the **third identical break**
the same whole journal is settled as new through the existing `WholeJournal.settle` path. The
existing `journalMismatch` line still applies: if the day's bolus field is unplaced, the user
still acknowledges once via `accountOpen`. Self-heal replaces forget/re-pair, not the
acknowledgement. Breaks 1–2 are unchanged (nothing kept, user told); `emptyTooSoon` (5 h) and
the acknowledgement gate are untouched. The 14 Dec pump answers behind the break are pinned as
replay characterization tests (`b0084d0`).

### 2.4. Bench segment — bench `.109` / `e7b25bf` — [INFO]

A short segment on the older bench build (`e7b25bf`, Trio bench `.109`), 14 `Pump status:`
lines. Operator-confirmed provenance: installed on the evening of 13 Dec and run as a Syai
V1.5 bench test (`.109`/`e7b25bf`, 14 Pump status lines, no field evidence attributed to it).
It is a bench check on that build, not field evidence: no deliveries in it are used to
judge any fix, and no incident in this window is attributed to it.

### 2.5. Single-incident clusters carried over from the Dec-09 review — [INFO]

The Dec-09 doc established these clusters. The 7/8 Dec entries are those same incidents, carried
over because this export overlaps the Dec-09 window; the 11/12 Dec entries are single later
incidents; the suspend/resume pattern spans both windows. Recorded as-is; none is a new defect
pattern.

- **Partial bolus, missing completion frame — 7 Dec 20:03.** SMB 0.2 U; the completion frame did
  not arrive in time and the command reported the last known 0.075 U. Delivered in full: the
  row finalized as 0.2 U at 20:05:11 (Dec-09 §2.4). Only the "short" message was false; the
  `274e24f` fix (9 Dec, see §2.6) addresses the message.
- **Pump-refused bolus `0x12` — 7 Dec 22:57.** A 0.1 U bolus rejected by the pump with opcode
  `0x12` during the refill-mode test; handled correctly (no row, no delivery, `bolusFailed`).
  Not a defect (Dec-09 §2.8).
- **Daily-statistics read not taken — 8 Dec 12:32.** 9 of 10 records arrived; the partial answer
  was not accepted and the retries were not sent (`write attempted without a ready connection`);
  the next heartbeat at 12:34 caught up with no delivery loss (Dec-09 §2.2).
- **Link lost on a Status V1 read — 11 Dec 10:00.** Single incident; the link was lost on the
  Status V1 read. Recorded as-is.
- **Control `0x33` not sent — 11 Dec 12:16.** Single incident; the control frame was not sent.
  Recorded as-is.
- **Off-grid heartbeat miss — 11 Dec 18:03.** Single incident; a heartbeat arrived off the
  2-minute grid. Recorded as-is.
- **Bolus history 6/10 missing, foreign answer on the link — 12 Dec 19:35.** Only 6 of 10 bolus
  history records arrived, with a foreign answer seen on the link. Single incident; recorded
  as-is. The warn-level export does not establish where the foreign answer came from.
- **Suspend/resume cycles — 7, 9, 11 and 14 Dec.** Manual or controlled cycles on those four
  days (operator-confirmed pattern from Dec-09 §2.8). Not defects.

### 2.6. Dec-09 items, verified

- **Rate fix (`aa87ff6`) — verified in the field.** False on-step warnings: 29/51 on `90d956f`
  → 0/60 on `aa87ff6`, 0/17 on `27bdcf0` (§2.1). The remaining warnings are genuine off-step
  rates logged by Trio, out of ApexKit's scope; the original spec item D3 (drop the Trio warning
  line) is **superseded** by the 2026-12-14 ApexKit-only scope ruling.
- **False short-bolus fix — present since `274e24f` (in `27bdcf0`), never triggered in this
  window.** The fix landed 9 Dec 18:03, after the `aa87ff6` pin, so only the `27bdcf0` segment
  carried it; and no lost completion frame exercised it after 7 Dec 20:03 — so it is present
  in the newest build and untested by this window, covered only by its regression test.
- **APXT export mapping — present, but trace still `<private>`.** The host `OSLogCapture`
  mapping for `apex.kit` (Dec-09 §4) is in place, yet this export contains zero `APXT|` lines:
  every trace line arrives as `<private>`. The Dec-09 validation item (SESS/BLE/EXCH events)
  is still unclosable from this export. An opt-in readable trace is implemented on
  `feat/dec14-fixes` (§4); whether it produces readable lines on a device is **not yet
  verified** — the capture check was not run (see the gate in §4).
- **Link-aware reads (`7230fcc`) — behaved in the builds that carry them.** Reads that cannot be
  sent because the link is down are reported as not made/not sent and left for the next
  heartbeat; no regression of the Dec-09 §4/§5 items was seen in the `aa87ff6` / `27bdcf0`
  segments that include the fix.

## 3. Export limitations

- The export again contains warn/error-level lines only; `APXT` trace lines are `<private>`
  (zero `APXT|` lines in the whole window). Link up/down, heartbeat-period commands, and the
  exact BLE disconnect reason at 02:41 on 14 Dec are therefore not visible, and the CodeFault
  sequence (§2.3) cannot be narrowed to "records lost on power loss" vs "ring returned in
  physical order" from this log.
- **Changed in progress (`feat/dec14-fixes`, not merged):** the trace channel is now routed
  privately by default and publicly (notice level) only behind the persisted, default-off
  `tracePublicInLog` opt-in (§4). The next export after that work merges — with the opt-in on —
  must confirm readable `APXT|` lines; the device capture check for this is still outstanding.
- `log.warn` and `log.error` are both exported as `Pump [error]`; severity has to be inferred
  from the text. This remains a host export limitation, unchanged in this window.
- Serial numbers were removed from the trace events that carried them as part of the opt-in
  audit (§4) — `pump_changed` now keeps only `reason=serial_changed`. Reservoir values stay in
  the trace by explicit policy (they are already in every Trio export, and the exporter redacts
  serials).

## 4. Improvements and their status

1. **Self-heal repeated identical CodeFault breaks (no manual re-pair).**
   **Implemented on `feat/dec14-fixes`** (`f46775d`, refined `297e127`): identical whole-journal
   breaks are counted outside the failed transaction, only for the journal judged in that
   attempt; on the third identical break the cached whole journal is settled as new, still
   drawing `journalMismatch`/`accountOpen` when the day's field is unplaced. Replay tests pin
   the 14 Dec pump answers (`b0084d0`). Not yet merged into `dev`; no field run has exercised
   the self-heal yet.
2. **Readable APXT trace in exports, on opt-in.**
   **Implemented on `feat/dec14-fixes`** (`9232615`, UI toggle `3289cce`): a dedicated
   `ApexLog.trace` channel; `ApexManagerLog` emits it at notice/`.public` only when the
   persisted `tracePublicInLog` setting is on (default off, privacy default unchanged), with a
   pump-screen toggle ("Readable trace in exported log"). Serial fields were removed from trace
   events in the audit. **Gate:** the Step-9 device capture check (enable the toggle on a device
   running the Trio harness built with this ApexKit, let one heartbeat run, export, and confirm
   `grep -c 'APXT|'` > 0 with lines not `<private>`) has **not been run** — there is no pump in
   the ApexKit worktree to capture from. This is an operator gate before merge; if the count is
   still 0 there, the `OSLogCapture` scope/level is the blocker to report.
3. **Rate-table warnings.**
   The float-artifact half is **fixed and verified** (`aa87ff6`, §2.1/§2.6). The remaining
   genuine off-step warnings are Trio-host logging; per the 2026-12-14 scope ruling they are
   **remaining Trio-side log noise, explicitly out of ApexKit's scope** — not removed by this
   work and not presented as planned ApexKit work.
4. **Read timeouts (`no answer to read 0x00`).**
   Unchanged: 91 recovered incidents, monitor only, no production change (§2.2).

## 5. Bottom line

The driver recovered from every read timeout and every single-incident cluster in this window,
and the `aa87ff6` rate fix is verified in the field (false warnings 29/51 → 0). The one real
liveness defect is the 14 Dec CodeFault lock-out: a whole journal that breaks reconciliation
identically, forever, could only be escaped by forget/re-pair. The self-heal on
`feat/dec14-fixes` counts three identical breaks of the judged whole journal and settles it as
new — keeping the `accountOpen` acknowledgement — so the next such morning should recover on
its own. Two things remain unverified until the next field export: whether the self-heal fires
correctly on a real pump, and whether the opt-in readable trace actually appears in an export
(the capture gate above). The remaining rate-table warnings are Trio-host noise and stay.
