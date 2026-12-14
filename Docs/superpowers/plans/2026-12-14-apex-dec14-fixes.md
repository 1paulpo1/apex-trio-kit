# Apex Dec-14 Log Fixes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stop the CodeFault lock-out from requiring a manual re-pair, make APXT trace readable in exports on operator opt-in, remove the noisy rate-table warning in Trio, and pin the 2026-12-14 pump answers as replay tests.

**Architecture:** ApexCore learns to count repeated identical whole-journal CodeFault breaks outside the failed transaction and, on the third identical break, settles the whole journal as new through the existing `WholeJournal.settle` path (mismatch/account-open gating unchanged). The trace channel becomes a dedicated `ApexLog.trace` routed privately by default and publicly only behind a persisted, default-off opt-in. The Trio change is deletion-only (warning line) plus a parity test. Replay characterization tests come first so the pump answers behind both incidents are pinned before behaviour changes.

**Tech Stack:** Swift 5.9 package `ApexCore` (macOS/iOS), XCTest via `swift test` and the `ApexCoreTests` Xcode scheme; Trio workspace (`Trio.xcworkspace`, scheme `Trio`) for the adapter/UI/host change.

**Spec:** `Docs/superpowers/specs/2026-12-14-apex-dec14-fixes-design.md`

## Global Constraints

- ApexKit base: branch `dev` at `32b911c` (wave4 merged). Work in a fresh worktree created with `superpowers:using-git-worktrees` at execution time; never touch the dirty main checkouts (`/Users/paul/Trio`, submodule at `4aa4db5` with local modifications).
- Trio base: branch `apex-kit` at `9b35cba5f`. Its existing worktree is `/Users/paul/Trio-worktrees/apex-kit`; create the execution worktree from that branch, do not commit there directly if it is in use — use a new linked worktree.
- Verification is local only (no GitHub Actions in ApexKit): `swift test` in the ApexKit worktree (baseline at base: 562 tests pass), `xcodebuild -project ApexKit.xcodeproj -scheme ApexCoreTests -destination 'platform=iOS Simulator,name=iPhone 17' test`, and for Trio `xcodebuild test -workspace Trio.xcworkspace -scheme Trio -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:TrioTests/BasalRoundingDriverParityTests`.
- Privacy default is unchanged: trace stays `privacy: .private` unless the new opt-in is on.
- Fail-safe semantics before the self-heal threshold are unchanged: nothing is kept on a break, the user is told, `emptyTooSoon` (5 h) and the `accountOpen` acknowledgement gate are untouched.
- No pump-protocol, frame-format, or alert-copy changes. No new user-visible alerts.
- Commit messages follow repo style: English imperative with scope prefix, e.g. `fix: keep rates on the pump step exact`.

## Review Focus

1. **Journal changes between breaks.** A bolus delivered between heartbeats changes the
   whole journal, so the hash must reset — a forced settle must never run on a journal
   that was not itself counted three times. *Pinned by Task 2 test 3 (whole-only change).*
2. **Daily statistics change every heartbeat** (basal/TBR counters grow; slot 0 changed
   between the 03:25 and 03:30 breaks in the log). The break hash covers the whole
   bolus journal only, never the days answer. *Pinned by Task 2 test 2 (advancing `dayRaw`).*
3. **App restart mid-sequence, and transaction rollback.** The count is written by
   `Reconciliation.run`'s catch, outside the failed transaction (an inner store would be
   rolled back by the outer snapshot — verified). It survives restart; if the pump journal
   changed while the app was dead, the hash differs and the count resets. *Pinned by
   Task 2 tests 4 (success clears) and 5 (fresh instances over the same store).*
4. **Readable trace leaking secrets.** Serial numbers leave the trace events (enumerated
   in Task 3 Step 1); reservoir values stay by explicit policy (already in every export via
   Trio's own Reservoir lines, and the exporter redacts serials). Opt-in default off.
   *Pinned by Task 3 audit step and the state round-trip test.*
5. **Forced settle draws `journalMismatch` and gates on `accountOpen`.** After self-heal
   the user still acknowledges once — the plan must not silently resume dosing past an
   unplaced bolus field. *Pinned by Task 2 tests 1–2 (notice kind asserted).*

---

### Task 1: Replay fixtures for the 2026-12-14 pump answers (tests only)

Pin, as characterization tests, the exact frames the pump returned at 2026-12-14 03:25
(Trio log lines 174667–174680 of the export named in the spec). No production code changes.

**Files:**
- Modify: `Tests/ApexCoreTests/Support/Fakes.swift` (`JournalBench.day` gains a `month:` parameter, default `11`)
- Modify: `Tests/ApexCoreTests/Protocol/ApexBolusRecordTests.swift`
- Modify: `Tests/ApexCoreTests/Protocol/ApexDailyRecordTests.swift`
- Modify: `Tests/ApexCoreTests/Pulse/SmallRulesTests.swift` (`BrokenRecordTests`)

**Interfaces:**
- Consumes: `hexToBytes(_:)` (space-separated hex) and `ApexResponseFrame` from existing test support; `JournalBench.day(bolusRaw:dayOfMonth:index:month:basalRaw:tbrRaw:)` after this task.
- Produces: nothing for later tasks (Task 2 tests use pre-existing helpers).

- [ ] **Step 1: Add the `month:` parameter to `JournalBench.day`**

In `Fakes.swift`, change the signature to
`static func day(bolusRaw: Int, dayOfMonth: Int, index: Int, month: Int = 11, basalRaw: Int = 0, tbrRaw: Int = 0) -> ApexRead<ApexDailyRecord>`
and set `raw[13] = UInt8(month)` (currently hardcoded `11`). No call-site changes.

- [ ] **Step 2: Write the bolus decode pin test**

Append to `ApexBolusRecordTests`:

```swift
/// The pump's latest-bolus answer at the 2026-12-14 03:25 reconciliation break, as logged:
/// the newest record is the 03:23 SMB, the next eight are 12.12 afternoon, the last is a spliced cell stamped 14:57:59.
func testTheAnswerOf20261214Decode() throws {
    let newest = try XCTUnwrap(ApexBolusRecord.decode(ApexResponseFrame(hexToBytes(
        "AA 16 80 A3 21 00 1A 0C 0E 03 17 3B 07 00 07 00 00 00 00 00 2A 9A"))))
    XCTAssertEqual(newest.clockSeconds, UtcClock.seconds(year: 2026, month: 12, day: 14, hour: 3, minute: 23, second: 59))
    XCTAssertEqual(newest.requestedUnits, 0.175, accuracy: 1e-9)
    XCTAssertEqual(newest.deliveredUnits, 0.175, accuracy: 1e-9)

    let december12 = try XCTUnwrap(ApexBolusRecord.decode(ApexResponseFrame(hexToBytes(
        "AA 16 80 A3 21 01 1A 0C 0C 11 03 3B 05 00 05 00 00 00 00 00 8D 5E"))))
    XCTAssertEqual(december12.clockSeconds, UtcClock.seconds(year: 2026, month: 12, day: 12, hour: 17, minute: 3, second: 59))

    let spliced = try XCTUnwrap(ApexBolusRecord.decode(ApexResponseFrame(hexToBytes(
        "AA 16 80 A3 21 09 1A 0C 0C 0E 39 3B 7F 00 80 00 00 00 00 00 59 9D"))))
    XCTAssertEqual(spliced.requestedUnits, 3.175, accuracy: 1e-9)
    XCTAssertEqual(spliced.deliveredUnits, 3.2, accuracy: 1e-9)
    XCTAssertFalse(spliced.dateBroken)
}
```

- [ ] **Step 3: Write the daily-statistics decode pin test**

Append to `ApexDailyRecordTests`:

```swift
/// The daily-statistics answer at the same break: slot 0 is 14.12 with a 6.4 U bolus
/// field, slot 1 carries a month-09 date.
func testTheAnswerOf20261214Decode() throws {
    let today = try XCTUnwrap(ApexDailyRecord.decode(ApexResponseFrame(hexToBytes(
        "AA 12 64 A3 26 00 00 01 00 00 01 00 1A 0C 0E 00 74 69"))))
    XCTAssertEqual(today.bolusUnits, 6.4, accuracy: 1e-9)
    XCTAssertEqual(today.dayClockSeconds, UtcClock.seconds(year: 2026, month: 12, day: 14))

    let older = try XCTUnwrap(ApexDailyRecord.decode(ApexResponseFrame(hexToBytes(
        "AA 12 64 A3 26 01 19 03 75 02 00 00 1A 09 0C 00 4C 24"))))
    XCTAssertEqual(older.bolusUnits, 19.825, accuracy: 1e-9)
    XCTAssertEqual(older.dayClockSeconds, UtcClock.seconds(year: 2026, month: 9, day: 12))
}
```

- [ ] **Step 4: Write the `brokenDay` start pin test**

Append to `BrokenRecordTests` in `SmallRulesTests.swift`:

```swift
/// At the start after the 2026-12-14 break the pump's slots 1–3 (month 09) no longer match
/// the December copy kept: they flicker against it, slot 4 is past the kept copy and does not.
func testClosedDaysThatNoLongerMatchTheCopyAtTheStartAreBroken() {
    let kept = [
        JournalBench.day(bolusRaw: 256, dayOfMonth: 14, index: 0, month: 12).frame.raw,
        JournalBench.day(bolusRaw: 800, dayOfMonth: 13, index: 1, month: 12).frame.raw,
        JournalBench.day(bolusRaw: 810, dayOfMonth: 12, index: 2, month: 12).frame.raw,
        JournalBench.day(bolusRaw: 820, dayOfMonth: 11, index: 3, month: 12).frame.raw,
    ]
    let answer = ApexJournalAnswer([
        JournalBench.day(bolusRaw: 256, dayOfMonth: 14, index: 0, month: 12),
        JournalBench.day(bolusRaw: 793, dayOfMonth: 12, index: 1, month: 9),
        JournalBench.day(bolusRaw: 840, dayOfMonth: 11, index: 2, month: 9),
        JournalBench.day(bolusRaw: 1120, dayOfMonth: 10, index: 3, month: 9),
        JournalBench.day(bolusRaw: 900, dayOfMonth: 9, index: 4, month: 9),
    ], recordCount: 5)
    XCTAssertEqual(BrokenRecord.brokenDay(answer, kept: kept, closedToo: true).map { $0.frame.recordIndex }, [1, 2, 3])
}
```

- [ ] **Step 5: Run the new tests**

Run: `swift test --filter "ApexBolusRecordTests|ApexDailyRecordTests|BrokenRecordTests"`
Expected: PASS (characterization — they pin current decode/brokenDay behaviour). If a decode
expectation fails, stop and re-derive it from the frame layout in
`Sources/ApexCore/Protocol/ApexBolusRecord.swift` / `ApexDailyRecord.swift` before changing
the assertion; do not change production code in this task.

- [ ] **Step 6: Run the full core suite, then commit**

Run: `swift test`
Expected: PASS (562 baseline + 3 new).

```bash
git add Tests/ApexCoreTests/Support/Fakes.swift Tests/ApexCoreTests/Protocol/ApexBolusRecordTests.swift Tests/ApexCoreTests/Protocol/ApexDailyRecordTests.swift Tests/ApexCoreTests/Pulse/SmallRulesTests.swift
git commit -m "test: pin the 2026-12-14 pump answers behind the reconciliation break"
```

### Task 2: Self-heal after three identical whole-journal breaks (ApexCore)

`WholeJournal.check` keeps throwing on breaks 1–2. When the **same whole journal**
breaks the reconciliation for the 3rd consecutive time, `Reconciliation.run` retries
the whole reconciliation with `forceWhole`, settling the cached whole journal from the
attempt that threw. Counting lives in `Reconciliation.run`'s catch, **outside** the
transaction (an inner count would be rolled back by the outer snapshot — do not store
it in `BolusReconciliation.settle`).

**Files:**
- Modify: `Sources/ApexCore/Bolus/BolusReconciliation.swift`
- Modify: `Sources/ApexCore/Pulse/Reconciliation.swift`
- Test: `Tests/ApexCoreTests/Bolus/StartFaultsTests.swift` (`WholeJournalTests`), `Tests/ApexCoreTests/Support/Fakes.swift` (`JournalBench` helpers)

**Interfaces:**
- Consumes: `WholeJournal.check`/`settle`/`emptyTooSoon`; `ApexStore.state/putState/transaction` (`Sources/ApexCore/Store/ApexStore.swift`); `CodeFaultError` (thrown by `WholeJournal.check`).
- Produces: `BolusReconciliation.settle(..., forceWhole: Bool = false)` (new parameter, default keeps existing callers compiling); internal `judgedWholeJournal()`, `noteWholeBreak(serial:) -> Int`, `clearWholeBreaks(serial:)`, constants `wholeBreakLimit = 3`, `breakHashKey`, `breakCountKey`; `Reconciliation.run` retry behaviour. No other public API change.

Data shape used by all tests below (derived empirically against `WholeJournalDays`):
`others` (3 records today, 0.1 U each) plus a filler of **yesterday** records
`JournalBench.ten(minutesBeforeTwo: 900).prefix(7)` (02.11, 23:00→22:54 — outside the
5 h acting window, so they never become rows; being yesterday makes `checkDays`
examine today). Today's sound records sum to 0.3 U against a bolus field of
`dayRaw: 92` (2.3 U), so the forced settle draws a `.journalMismatch` line.

- [ ] **Step 1: Write the failing tests**

Append to `WholeJournalTests` in `StartFaultsTests.swift` (the existing
`testTheJournalDoesNotLayOverTheCellsAndThePumpHoldsAsManyRecordsAnErrorOfTheDriverNothingIsWritten`
stays untouched — a first break still throws):

```swift
/// The forced settle reuses the whole journal the failing attempt read: one read serves both.
func testTheForcedSettleReusesTheWholeJournalTheFailingAttemptRead() throws {
    try bench.past(JournalBench.ten(), dayRaw: 80)
    let notOverlying = others + JournalBench.ten(minutesBeforeTwo: 900).prefix(7)
    bench.thenWhole(notOverlying, recordCount: BolusCells.capacity)
    XCTAssertThrowsError(try bench.settle(notOverlying, dayRaw: 92))
    XCTAssertTrue(bench.rows().isEmpty)
    XCTAssertTrue(try bench.settleForced(notOverlying, dayRaw: 92))
    XCTAssertEqual(bench.wholeReads, 1)
    XCTAssertEqual(bench.rows().count, 3)
    XCTAssertEqual(bench.rows().reduce(0.0) { $0 + $1.amountUnits }, 0.3, accuracy: 1e-9)
    XCTAssertTrue(bench.notices().contains { $0.kind == .journalMismatch })
}

/// Through the production path: two breaks throw and keep nothing, the third identical
/// break settles — the days moved on meanwhile, the bolus journal is the same one.
func testTheThirdIdenticalBreakThroughReconciliationSettles() throws {
    try bench.past(JournalBench.ten(), dayRaw: 80)
    let notOverlying = others + JournalBench.ten(minutesBeforeTwo: 900).prefix(7)
    bench.thenWhole(notOverlying, recordCount: BolusCells.capacity)
    XCTAssertThrowsError(try bench.reconcile(notOverlying, dayRaw: 92))
    bench.thenWhole(notOverlying, recordCount: BolusCells.capacity)
    XCTAssertThrowsError(try bench.reconcile(notOverlying, dayRaw: 93))
    bench.thenWhole(notOverlying, recordCount: BolusCells.capacity)
    XCTAssertTrue(try bench.reconcile(notOverlying, dayRaw: 94))
    XCTAssertEqual(bench.rows().count, 3)
    XCTAssertEqual(bench.rows().reduce(0.0) { $0 + $1.amountUnits }, 0.3, accuracy: 1e-9)
    XCTAssertTrue(bench.notices().contains { $0.kind == .journalMismatch })
    XCTAssertNil(bench.store.state(bench.serial, BolusReconciliation.breakCountKey))
}

/// The incremental answer stays the same but the older records of the whole journal
/// changed: the count restarts, only the third break of the new journal settles.
func testAChangedWholeJournalRestartsTheCount() throws {
    try bench.past(JournalBench.ten(), dayRaw: 80)
    let first = others + JournalBench.ten(minutesBeforeTwo: 900).prefix(7)
    let second = others + JournalBench.ten(minutesBeforeTwo: 900, raw: 12).prefix(7)
    for _ in 0..<2 {
        bench.thenWhole(first, recordCount: BolusCells.capacity)
        XCTAssertThrowsError(try bench.reconcile(first, dayRaw: 92))
    }
    for _ in 0..<2 {
        bench.thenWhole(second, recordCount: BolusCells.capacity)
        XCTAssertThrowsError(try bench.reconcile(first, dayRaw: 92))
    }
    bench.thenWhole(second, recordCount: BolusCells.capacity)
    XCTAssertTrue(try bench.reconcile(first, dayRaw: 92))
    XCTAssertEqual(bench.rows().count, 3)
}

/// A reconciliation that succeeds again clears the count.
func testASuccessfulReconciliationClearsTheCount() throws {
    try bench.past(JournalBench.ten(), dayRaw: 80)
    let notOverlying = others + JournalBench.ten(minutesBeforeTwo: 900).prefix(7)
    for _ in 0..<2 {
        bench.thenWhole(notOverlying, recordCount: BolusCells.capacity)
        XCTAssertThrowsError(try bench.reconcile(notOverlying, dayRaw: 92))
    }
    XCTAssertTrue(try bench.reconcile([at(0, 20)] + JournalBench.ten().prefix(9), dayRaw: 100))  // field moved 20 steps = the record's 0.5 U
    bench.clearWritten()
    for _ in 0..<2 {
        bench.thenWhole(notOverlying, recordCount: BolusCells.capacity)
        XCTAssertThrowsError(try bench.reconcile(notOverlying, dayRaw: 92))
    }
    bench.thenWhole(notOverlying, recordCount: BolusCells.capacity)
    XCTAssertTrue(try bench.reconcile(notOverlying, dayRaw: 92))
}

/// The count is kept in the store outside the failed transaction: fresh reconciler
/// instances over the same store (an app restart) continue the count, and the third
/// break settles with the whole journal read by that attempt.
func testTheCountSurvivesFreshInstancesOverTheSameStore() throws {
    try bench.past(JournalBench.ten(), dayRaw: 80)
    let notOverlying = others + JournalBench.ten(minutesBeforeTwo: 900).prefix(7)
    for _ in 0..<2 {
        bench.thenWhole(notOverlying, recordCount: BolusCells.capacity)
        XCTAssertThrowsError(try bench.reconcile(notOverlying, dayRaw: 92))
    }
    XCTAssertEqual(bench.store.state(bench.serial, BolusReconciliation.breakCountKey), "2")
    bench.thenWhole(notOverlying, recordCount: BolusCells.capacity)
    XCTAssertTrue(try bench.reconcileFresh(notOverlying, dayRaw: 94))
    XCTAssertNil(bench.store.state(bench.serial, BolusReconciliation.breakCountKey))
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter WholeJournalTests`
Expected: FAIL to compile (`settleForced`, `reconcile`, `reconcileFresh`, `forceWhole` do not exist yet).

- [ ] **Step 3: `BolusReconciliation` — judged-whole cache and break helpers**

In `Sources/ApexCore/Bolus/BolusReconciliation.swift`:

1. Add internal constants: `static let wholeBreakLimit = 3`,
   `static let breakHashKey = "bolusJournalBreakHash"`,
   `static let breakCountKey = "bolusJournalBreakCount"`.
2. Add a lock-guarded cache of the last whole journal read in `settleRows`
   (`NSLock` + private var), exposed internally as `judgedWholeJournal()`. Set it
   immediately after every successful `table.read(serial)` in `settleRows`.
3. Add `forceWhole: Bool = false` to `settle(...)` and to the private `settleRows(...)`.
   In `settleRows`' whole-journal branch: when `forceWhole` and a judged whole is
   cached, use the cache and do **not** call `table.read` again; otherwise read as
   today (and cache). Keep `emptyTooSoon` unconditional; guard the throw with
   `if !forceWhole { try table.check(...) }`.
4. Add internal helpers (their own `store.transaction` each, errors logged and swallowed
   as documented):
   - `wholeBreakHash(_ whole:) -> String`: FNV-1a 64-bit over `recordCount` and every
     `entry.frame.raw` byte; hex string.
   - `noteWholeBreak(serial:) -> Int`: guard `let whole = judgedWholeJournal()` else
     return `0`; read stored hash/count; new count is `storedHash == hash ? stored + 1 : 1`;
     persist both keys; return the new count. On store error return `0`.
   - `clearWholeBreaks(serial:)`: persist `nil` for both keys.
   A nil settle (no throw) never calls these — the count stands.

- [ ] **Step 4: `Reconciliation.run` — count outside the transaction, retry forced**

In `Sources/ApexCore/Pulse/Reconciliation.swift`: thread `forceWhole` through the
private `settle` into `bolusReconciliation.settle(..., forceWhole:)`, and rework `run`:

```swift
do {
    let result = try store.transaction { try settle(serial, picture, offsetMs: offsetMs, withPeriod: withPeriod, forceWhole: false) }
    bolusReconciliation.clearWholeBreaks(serial)
    for write in result.told { carrier.carry(write, serial: serial) }
    return result
} catch let fault as CodeFaultError {
    let count = bolusReconciliation.noteWholeBreak(serial)
    guard count >= BolusReconciliation.wholeBreakLimit else { throw fault }
    log.warn("Apex: the bolus journal broke the reconciliation \(count) times with the same records: it is taken whole as new")
    bolusReconciliation.clearWholeBreaks(serial)
    let result = try store.transaction { try settle(serial, picture, offsetMs: offsetMs, withPeriod: withPeriod, forceWhole: true) }
    for write in result.told { carrier.carry(write, serial: serial) }
    return result
}
```

Errors that are not the whole-journal `CodeFaultError` (no judged whole cached)
rethrow from `noteWholeBreak` returning `0` — never forced.

- [ ] **Step 5: `JournalBench` helpers in `Fakes.swift`**

Add, mirroring the existing `settleWith` (including `keepReconciled` only on success):
- `settleForced(_:dayRaw:nowMs:recordCount:)` calling `journal.settle(..., forceWhole: true)`.
- `reconcile(_:dayRaw:)` and `reconcileFresh(_:dayRaw:)`: build one `Reconciliation`
  (lazy instance for `reconcile`, a fresh one per call for `reconcileFresh`) over the
  bench's store/log/carrier/history/preferences, reusing the bench's `journal`
  `BolusReconciliation` for `reconcile` and a new one over the same read-whole queue
  for `reconcileFresh`. Construct the remaining collaborators by mirroring
  `ApexDriver`'s own wiring (`Sources/ApexCore/ApexDriver.swift`, the
  `TbrReconciliation`/`BasalPeriodKeeper`/`RunningBolus` constructions): `ApexManager`
  over a `TestLink` (verify its initializer at `ApexManager.swift:20`), `TestTime`,
  `CollectingNotifier`, and the `ApexBolusDelivery` fake used by `BolusCommandTests`.
  The picture per call:

```swift
PumpPicture(
    heartbeatAtMs: nowMs,
    status: ApexPumpState.StatusCard(status: deliveryStatus(), raw: [], readAtMs: nowMs, settings: nil),
    boluses: JournalRead(Self.answerOf(answer), repeatedBroken: false),
    bolusGate: BolusGate.Decision(true, "test"),
    days: JournalRead(Self.days(bolusRaw: dayRaw), repeatedBroken: false),
    tbr: nil,
    tbrGate: TbrGate.Decision(false, "test"),
    readAtMs: nowMs, start: false
)
```

  Return `result.succeeded` from `run(serial, picture, offsetMs: 0)`.

- [ ] **Step 6: Run the tests**

Run: `swift test --filter WholeJournalTests`
Expected: PASS (all five new tests + the pre-existing single-break throw test).

- [ ] **Step 7: Run the full core suite, then commit**

Run: `swift test`
Expected: PASS.

```bash
git add Sources/ApexCore/Bolus/BolusReconciliation.swift Sources/ApexCore/Pulse/Reconciliation.swift Tests/ApexCoreTests/Bolus/StartFaultsTests.swift Tests/ApexCoreTests/Support/Fakes.swift
git commit -m "fix(core): take a journal that broke reconciliation three times whole as new"
```

### Task 3: Opt-in readable APXT trace (ApexCore log channel + adapter + UI)

Trace events travel on a dedicated `ApexLog.trace` channel. The adapter logs that channel
publicly only when the persisted opt-in `tracePublicInLog` (default off) is enabled;
otherwise `.private` exactly as today. A pump-screen toggle exposes the opt-in.

**Files:**
- Modify: `Sources/ApexCore/Host/ApexLog.swift` (protocol requirement + default implementation)
- Modify: `Sources/ApexCore/Trace/ApexTrace.swift` (`event` sends via `log.trace`)
- Modify: `ApexKit/ApexPumpManagerState.swift` (`ApexManagerLog.trace` override + `tracePublic` flag; `ApexManagerState.tracePublicInLog` persisted field, decode default `false`)
- Modify: `ApexKit/ApexPumpManager.swift` (wire `log.tracePublic` from settings at init and in `settings.onChange` inside `wire()`)
- Modify: `ApexKitUI/ApexPumpScreen.swift` (toggle mirroring the `heartbeatPeriod` binding pattern)
- Modify: `Sources/ApexCore/Manager/ApexManager.swift` (drop serial fields from the `pump_changed` trace event)
- Test: `Tests/ApexCoreTests/Pulse/SmallRulesTests.swift`, `Tests/ApexCoreTests/Support/Fakes.swift`, `ApexKitTests/ApexManagerStateTests.swift`

**Interfaces:**
- Consumes: `ApexLog` protocol; `ApexManagerState` coding-keys pattern (`decodeIfPresent ?? default`); `ApexPumpScreen` model/settings pattern (`pumpManager.settings.update { $0... }`).
- Produces: `ApexLog.trace(_:)`, `ApexManagerLog.tracePublic: Bool`, `ApexManagerState.tracePublicInLog: Bool` (default `false`).

- [ ] **Step 1: Audit trace events for secrets (multiline-aware), apply the enumerated redactions**

Trace-event field lists span lines, so a single-line grep is blind. Enumerate them:

```bash
python3 - <<'PYEOF_INNER'
import re, pathlib
for root in ["Sources/ApexCore", "ApexKit", "ApexKitUI"]:
    for f in pathlib.Path(root).rglob("*.swift"):
        text = f.read_text(errors="replace")
        for m in re.finditer(r"trace\.event\((?:[^()]|\([^()]*\))*\)", text, re.S):
            body = m.group(0)
            if re.search(r"serial|password|address|reservoir", body, re.I):
                print(f, repr(body[:220]))
PYEOF_INNER
```

Known hits to disposition (verified against the base; re-confirm in this step):
- `pump_changed` serials (`Sources/ApexCore/Manager/ApexManager.swift`, `["was": pumpState.serialNumber, "now": serial]`):
  **remove both fields** (keep the event with `["reason": "serial_changed"]`). The exporter
  redactor masks serials in Trio logs, but trace lines must be safe standalone.
- Reservoir fields (e.g. `picture` in `PictureReport.swift`, `bolus_row_out_of_bounds` /
  `bolus_days_out_of_bounds` in `BolusReconciliation.swift`): **keep**, by policy — reservoir
  values already appear in every Trio export (`Trio [Pump] Reservoir …` lines) and are not
  secrets. Record this in the commit body.
- `sessionOpen(reason)` call sites (e.g. `ApexBluetoothLink.swift`): list every reason string;
  a reason carrying a peripheral name/serial/address must be replaced by a fixed token.
- Any `password`/`btPassword` field anywhere: stop the task and report — the opt-in must not
  change what is acceptable to emit, and removing a field from the trace format may need a
  `ApexTrace.version` bump (check the pinning tests first).

- [ ] **Step 2: Write the failing core test**

In `SmallRulesTests.swift`, next to the existing `ApexTrace` tests (~line 351), add a spy:

```swift
func testTraceEventsGoThroughTheTraceChannel() {
    final class SpyLog: ApexLog {
        var infos: [String] = []
        var traces: [String] = []
        func debug(_ message: String) {}
        func info(_ message: String) { infos.append(message) }
        func warn(_ message: String) {}
        func error(_ message: String) {}
        func trace(_ message: String) { traces.append(message) }
    }
    let log = SpyLog()
    let trace = ApexTrace(log, TestPreferences(), TestTime())
    trace.event(.sess, "open", ["reason": "test"])
    XCTAssertEqual(log.traces.count, 1)
    XCTAssertTrue(log.traces[0].contains("APXT|"))
    XCTAssertTrue(log.infos.isEmpty)
}
```

Also add to `CollectingLog` in `Fakes.swift`: `func trace(_ message: String) { lines.append("I " + message) }`
so `tracedEvents()` keeps working for every existing test.

- [ ] **Step 3: Run the test to verify it fails**

Run: `swift test --filter SmallRulesTests`
Expected: FAIL — `SpyLog` does not satisfy a `trace` requirement / event still goes to `info`.

- [ ] **Step 4: Add the channel**

`ApexLog.swift`: add `func trace(_ message: String)` to the protocol and a default
implementation in an extension that forwards to `info(_:)`. `ApexTrace.event`: replace
`log.info(body)` with `log.trace(body)`. Run `grep -rn ": ApexLog" Sources ApexKit Tests`
and confirm every conformer compiles (default extension covers those without an override).

- [ ] **Step 5: Run the core tests**

Run: `swift test`
Expected: PASS (all pre-existing trace assertions unchanged via `CollectingLog.trace`).

- [ ] **Step 6: Adapter: public-trace override + persisted opt-in**

In `ApexKit/ApexPumpManagerState.swift`:
- `ApexManagerLog`: add `var tracePublic = false` and

```swift
func trace(_ message: String) {
    if tracePublic {
        system.notice("\(message, privacy: .public)")
    } else {
        system.info("\(message, privacy: .private)")
    }
    keep("I", message)
}
```

Notice level for the public branch: the export reads the OSLog store for the current
process, and info-level lines are not reliably persisted there across a multi-day window
(the 2026-12-14 export contains zero `APXT|` lines even though the trace defaults on —
whether `traceEnabled` was on is unverified, hence Step 9's capture check).

- `ApexManagerState`: add `var tracePublicInLog = false`, coding key `tracePublicInLog`,
  decode `try c.decodeIfPresent(Bool.self, forKey: .tracePublicInLog) ?? false`, encode it
  (mirror `traceEnabled` exactly; do **not** bump `currentSchemaVersion` — absent key reads
  as the old default, per the existing decoder contract).

In `ApexKit/ApexPumpManager.swift`: set `log.tracePublic = settings.state.tracePublicInLog`
once where the manager is initialized (next to `let log = ApexManagerLog()` usage) and again
inside the existing `settings.onChange` closure in `wire()`.

- [ ] **Step 7: Adapter state tests**

In `ApexKitTests/ApexManagerStateTests.swift` add:
1. decoding the existing fixture JSON (no `tracePublicInLog` key) yields `false`;
2. round-trip: set `true`, encode, decode, still `true`.
Run: `xcodebuild -project ApexKit.xcodeproj -list` (expect an autogenerated `ApexKitTests`
scheme; there is no checked-in shared scheme for it), then
`xcodebuild -project ApexKit.xcodeproj -scheme ApexKitTests -destination 'platform=iOS Simulator,name=iPhone 17' test`
Expected: PASS.

- [ ] **Step 8: Pump-screen toggle**

`tracePublicInLog` is manager state, not a pump setting — mirror `heartbeatPeriod`, not
`alarmDuration`: add `@Published var tracePublicInLog: Bool` to the screen model,
initialized in its `init` from `pumpManager.settings.state.tracePublicInLog` (next to the
`heartbeatPeriod` initialization) with a setter doing
`pumpManager.settings.update { $0.tracePublicInLog = value }` (mirror `setHeartbeatPeriod`).
The `@Published` assignment in `init` is load-bearing: the screen's refresh timer only
publishes changed values, so a plain computed accessor would not refresh. Add
`Toggle("Readable trace in exported log", isOn: $model.tracePublicInLog)` in the same
settings section as the heartbeat-period picker. Literal English label, matching
neighbouring rows. The existing `settings.onChange` wiring (Task 3 Step 6) pushes the
value into `log.tracePublic`.

- [ ] **Step 9: Full verification incl. end-to-end capture, then commit (two commits: core+adapter, UI)**

Run: `swift test` and the `ApexCoreTests` + `ApexKitTests` xcodebuild commands above.
Expected: PASS. Then the capture check the Dec-14 export makes necessary: on a device or
simulator running the Trio harness, enable the toggle (and confirm `traceEnabled` is on in
the pump state), let one heartbeat run, export the log, and verify
`grep -c "APXT|" <export>` is greater than 0 and trace lines are not `<private>`.
If the count is still 0, stop: the capture level/store, not privacy, is the blocker —
report which (`OSLogCapture` scope/level) before merging. Record the observed counts in
the commit body.

```bash
git add Sources/ApexCore/Host/ApexLog.swift Sources/ApexCore/Trace/ApexTrace.swift Sources/ApexCore/Manager/ApexManager.swift ApexKit/ApexPumpManagerState.swift ApexKit/ApexPumpManager.swift Tests/ApexCoreTests/Pulse/SmallRulesTests.swift Tests/ApexCoreTests/Support/Fakes.swift ApexKitTests/ApexManagerStateTests.swift
git commit -m "feat: log the APXT trace readably only on opt-in"
git add ApexKitUI/ApexPumpScreen.swift
git commit -m "feat(ui): add the readable-trace toggle to the pump screen"
```

### Task 4: Trio — drop the rate-table warning, pin Apex in the parity test

**Files:**
- Modify: `Trio/Sources/APS/APSManager.swift` (`performBasal`)
- Test: `TrioTests/BasalRoundingDriverParityTests.swift`

**Interfaces:**
- Consumes: `ApexPumpManager.onboardingSupportedBasalRates` (`ApexKit/ApexPumpManager+Commands.swift`); import style from `TrioTests/ApexPumpAlarmTests.swift`.
- Produces: no behaviour change for any pump (enacted values byte-identical to today).

- [ ] **Step 1: Add Apex to the parity test**

In `BasalRoundingDriverParityTests` there are **three** table lists — the two
`@Test(arguments:)` lists and `tablesNormaliseCleanly`. Add
`("Apex TruCare III", ApexPumpManager.onboardingSupportedBasalRates)` to **all three**
(the second list is the handed-over-`Double` identity `performBasal` relies on).
Add `import ApexKit` if absent (match `ApexPumpAlarmTests.swift` imports).

- [ ] **Step 2: Run the parity test**

Run: `xcodebuild test -workspace Trio.xcworkspace -scheme Trio -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:TrioTests/BasalRoundingDriverParityTests`
Expected: PASS already (pins current behaviour; if it fails, the Apex table shape differs
from the algorithm's — stop and report, do not weaken the test).

- [ ] **Step 3: Remove the warning**

In `performBasal`, delete the `if pump.roundToSupportedBasalRate(...) != ...` debug branch
and replace the comment with:

```swift
// the algorithm floors against the pump's own table and every driver rounds at send,
// so the enacted rate is on the table by construction; a mismatch here is float noise
// in the comparison, not a delivery problem (see BasalRoundingDriverParityTests)
```

Keep the enacted value and call exactly as they are.

- [ ] **Step 4: Verify and commit (Trio repo, apex-kit branch)**

Run: the Step 2 command plus `-only-testing:TrioTests/RoundBasalTests`.
Expected: PASS. If no iOS Simulator is available, fall back to a compile-only bench build
(`AGENTS.md` is not present on this branch; the command from the main checkout is):

```bash
CI=true xcodebuild build -workspace Trio.xcworkspace -scheme Trio -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$HOME/Library/Developer/Xcode/DerivedData/Trio-bench" \
  -skipPackagePluginValidation -skipMacroValidation -quiet \
  COMPILER_INDEX_STORE_ENABLE=NO CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM=""
```

State in the commit/PR description if the fallback was used.

```bash
git add Trio/Sources/APS/APSManager.swift TrioTests/BasalRoundingDriverParityTests.swift
git commit -m "fix: drop the rate-table warning that only ever fired on float noise"
```

### Task 5: Field notes for the 09–14.12 window (docs)

**Files:**
- Create: `Docs/2026-12-14-seven-day-log-observations.md`
- Modify: `Docs/status.md`

**Interfaces:** none (documentation only).

- [ ] **Step 1: Write the observations doc**

Mirror `Docs/2026-12-09-seven-day-log-observations.md`: header (window, builds table
`90d956f`/`aa87ff6`/bench `e7b25bf`/`27bdcf0` with Trio commits, environment), then per-build
findings with the counts from the spec evidence: rate-warning split by build (29/51 false →
0), 91 recovered `no answer to read 0x00`, the 2026-12-14 03:25 CodeFault sequence and its
operator-assisted recovery, bench segment purpose, the single-incident clusters the Dec-09
doc already established that recurred or matter here (partial bolus with missing completion
frame 07.12 20:03 — delivered in full; pump-refused bolus 0x12 07.12 22:57; daily-statistics
read not taken 08.12 12:32; link lost on Status V1 read 11.12 10:00; control 0x33 not sent
11.12 12:16; off-grid heartbeat miss 11.12 18:03; bolus history 6/10 missing with a foreign
answer on the link 12.12 19:35; suspend/resume cycles on 07/09/11/14.12), and a "Dec-09
items, verified" section
(rate fix verified in field; false-short fix present since `274e24f` but never triggered;
APXT export mapping present but trace `<private>` until the opt-in lands; link-aware reads
`7230fcc` behaved). If cycle counts are quoted, define the metric inline (`Trio [Pump] Pump status:` lines per
build: 685 / 1057 / 14 / 205) rather than calling them pump cycles. End with the same
bottom-line style as the Dec-09 doc.

- [ ] **Step 2: Update `Docs/status.md`**

Set `Last updated: 2026-12-14`; update the State baseline to `dev` at the post-plan tip
(after Tasks 1–3 merge) including the wave3/wave4 merges; add the 09–14.12 window to
Field-test coverage with a link to the new doc; extend Known issues with the CodeFault
self-heal behaviour and the readable-trace opt-in.

- [ ] **Step 3: Verify links and commit**

Run: `grep -n "2026-12-14" Docs/status.md Docs/2026-12-14-seven-day-log-observations.md` and
`swift test` (docs must not affect the suite).
Expected: links resolve to files in `Docs/`; suite PASS.

```bash
git add Docs/2026-12-14-seven-day-log-observations.md Docs/status.md
git commit -m "docs: record the 09-14 December field window and fix status"
```

## Self-review notes

- Spec coverage: D1→Task 2, D2→Task 3, D3→Task 4, D4→Task 1, D5→Task 5. Monitor-only
  `no answer 0x00` is a stated non-goal in the spec; no task touches it.
- Every production step names its file, signature, and constants; test steps carry exact
  assertions. The only executor judgement calls are mechanical (scheme name confirmation in
  Task 3 Step 7, import style in Task 4 Step 1), each with its check stated.
- Tasks 1, 3, 4, 5 are independent; Task 2 depends only on existing helpers. Recommended
  execution: subagent-driven, one reviewer gate per task, because Task 2 changes insulin
  accounting behaviour and Task 3 changes a privacy boundary.
