# Apex fixes from the 2026-12-14 log review — design

Status: approved direction, implementation plan in
`Docs/superpowers/plans/2026-12-14-apex-dec14-fixes.md`.
Evidence: `Docs/2026-12-09-seven-day-log-observations.md` (previous window) and the
2026-12-14 export (window 2026-12-07 15:31 – 2026-12-14 15:30 +03:00; Trio builds
`.110/90d956f`, `.110/aa87ff6`, bench `.109/e7b25bf`, `.133/27bdcf0`).

## Problem summary

1. **CodeFault lock-out (2026-12-14 03:25–03:37, build `27bdcf0`).** After a pump
   battery/power interruption, the pump answered the bolus journal empty for ~40 min,
   then full (128 records) but not laying over the driver's cells. The driver refused
   all insulin commands (`CodeFault`, pre-existing fail-safe, unchanged since `e7b25bf`)
   until the operator forgot and re-paired the pump and acknowledged a
   `journalMismatch`/`accountOpen` alert (6.225 U of the day's bolus field had no
   journal record). The pump's own latest-bolus answer in that window contains no
   records between 2026-12-12 17:03 and 2026-12-14 03:23 except the newest, and its
   daily-statistics slots 1–9 carry month-09 dates. Whether the pump journal physically
   lost its 13.12 records on power loss or returns ring-physical order cannot be told
   from warn-level logs (APXT trace is exported as `<private>`).
2. **APXT trace unreadable in exports.** Since `cd1af2a` the adapter logs driver lines
   with `privacy: .private`; Trio's `OSLogCapture` (apex-kit branch) reads the
   `apex.kit` subsystem but gets `<private>` for every trace line. The Dec-09 review's
   validation item (SESS/BLE/EXCH events) is still unclosable.
3. **Rate-table warnings persist legitimately.** The `aa87ff6` float fix is verified:
   on-step false warnings 29/51 on `90d956f`, 0/60 on `aa87ff6`, 0/17 on `27bdcf0`.
   The remainder are genuine off-step rates (hundredths vs the pump's 0.025 step);
   the driver rounds at send, so delivery was never affected and every warned temp
   basal was enacted. The warning line is now pure log noise (128 lines in the window).
4. **`no answer to read 0x00` persists in all builds** (91 incidents, all recovered on
   the in-driver retry, no command lost, mostly at heartbeat-second `:09`). No evidence
   of harm; treated as monitor-only, no production change in this work.

## Decisions

### D1. Self-heal repeated identical CodeFault breaks (ApexCore)

When `WholeJournal.check` throws `CodeFaultError`, count consecutive breaks whose
**incremental bolus answer is byte-identical** (frame bytes + record count; the daily
statistics are excluded — basal delivery legitimately changes them every heartbeat).
On the **3rd** identical break (the codebase's existing "same 3 times" rule,
`ReadRule.reads`/`StartTries.toldAfter`), settle the freshly-read whole journal as new
instead of throwing. Break tracking is persisted per serial in the store **outside**
the failed transaction (a throw rolls the transaction back), survives app restart, and
is cleared on any successful reconciliation or when the answer hash changes.

Semantics preserved: breaks 1–2 behave exactly as today (nothing kept, user told via
CodeFault). After a forced settle, the existing `WholeJournalDays` mismatch path still
applies — if the day's bolus field is unplaced, the mismatch line is drawn and
`accountOpen` still gates commands until the user acknowledges. Self-heal replaces
forget/re-pair, not the acknowledgement.

### D2. Opt-in readable trace (adapter + UI)

Add a dedicated `ApexLog.trace(_:)` channel (protocol requirement with a default
implementation forwarding to `info`, so existing conformers are untouched).
`ApexTrace.event` sends through it. The adapter's `ApexManagerLog` logs the trace
channel with `privacy: .public` only when a new persisted, default-off setting
(`tracePublicInLog`) is enabled; otherwise `.private` as today. A toggle next to the
existing pump-screen settings exposes it. Default behaviour is byte-identical to today.

### D3. Trio: drop the rate-table warning (Trio repo, apex-kit branch)

`APSManager.performBasal` stops logging `Temp basal … is not on the pump's rate table`.
Enacted values do not change for any pump (drivers already round at send; the new
Apex parity test pins the table). Add Apex to `BasalRoundingDriverParityTests`.

### D4. Replay fixtures (tests only)

Pin the pump answers of 2026-12-14 03:25 as characterization tests: decode of the
latest-bolus frames (03:23 newest, 12.12 run, spliced hour-57 record), decode of the
daily-statistics frames (slot 0 = 6.4 U on 14.12; slot 1 dated month 09),
`JournalOverlay` refusing the answer over December cells, and `BrokenRecord.brokenDay`
at the start flagging slots 1–3 against a December kept copy.

### D5. Field notes

New observations doc for the 09–14.12 window on the new builds, and a `status.md`
update, recording which Dec-09 items are now verified (rate fix yes; false-short fix
present in `27bdcf0` but never triggered in the window; APXT blocked by privacy).

## Non-goals

- No change to the `no answer to read 0x00` read/retry behaviour (monitor only).
- No pump-protocol or frame-format changes; no firmware-side assumptions.
- No change to CodeFault semantics before the threshold, to `emptyTooSoon` (5 h hold),
  or to the `accountOpen` acknowledgement gate.
- No new user-visible alerts.

## Constraints

- Bases: ApexKit `dev` at `32b911c`; Trio branch `apex-kit` at `9b35cba5f`. Work happens
  in fresh worktrees; the dirty main checkouts are not touched.
- Core verification is local: `swift test` (macOS) and the `ApexCoreTests` Xcode scheme
  (iOS Simulator). No CI (removed 2026-12-09).
- Privacy default unchanged: trace stays `.private` unless the operator opts in.
