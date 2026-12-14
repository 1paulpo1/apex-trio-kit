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

1. **Journal changes between breaks.** A bolus delivered between heartbeat N and N+1 changes the incremental answer, so the count must reset — a forced settle must never run on a stale hash. *Pinned by Task 2 test 2.*
2. **Daily statistics change every heartbeat** (basal/TBR counters grow). The break hash must exclude the days answer or the threshold never fires while basal delivers. *Pinned by Task 2 implementation note and test 1 (same bolus answer, advancing `dayRaw`).*
3. **App restart mid-sequence.** The break count is persisted outside the failed transaction, so it survives restart; if the pump journal legitimately changed while the app was dead, the hash differs and the count resets. *Pinned by Task 2 (count stored via `store.state`, asserted via a fresh `BolusReconciliation` over the same store in test 3).*
4. **Readable trace leaking secrets.** APXT lines must contain no serial, password, or reservoir values; the opt-in is default-off and persisted. *Pinned by Task 3 audit step (grep every `trace.event` field) and the state round-trip test.*
5. **Forced settle draws `journalMismatch` and gates on `accountOpen`.** After self-heal the user still acknowledges once — the plan must not silently resume dosing past an unplaced bolus field. *Pinned by Task 2 test 1 (notice kind asserted).*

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
/// the newest record is the 03:23 SMB, the next eight are 12.12 afternoon, the last is spliced.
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
        "AA 16 80 A3 21 09 1A 0C 0E 39 3B 7F 00 80 00 00 00 00 00 59 9D"))))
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

`WholeJournal.check` keeps throwing on breaks 1–2. When the **same incremental bolus
answer** breaks the reconciliation for the 3rd consecutive time, settle the freshly read
whole journal as new via the existing `table.settle` path.

**Files:**
- Modify: `Sources/ApexCore/Bolus/BolusReconciliation.swift`
- Test: `Tests/ApexCoreTests/Bolus/StartFaultsTests.swift` (`WholeJournalTests`)

**Interfaces:**
- Consumes: `BolusReconciliation.settle(...)` existing signature; `ApexStore.state/putState/transaction` (`Sources/ApexCore/Store/ApexStore.swift`); `CodeFaultError` from `WholeJournal.check`.
- Produces: unchanged public API. New private constants: `Self.wholeBreakLimit = 3`, state keys `"bolusJournalBreakHash"` / `"bolusJournalBreakCount"` (per serial, like `BolusCells.countKey`).

- [ ] **Step 1: Write the failing tests**

Append to `WholeJournalTests` in `StartFaultsTests.swift` (the existing
`testTheJournalDoesNotLayOverTheCellsAndThePumpHoldsAsManyRecordsAnErrorOfTheDriverNothingIsWritten`
stays untouched — a first break still throws):

```swift
/// The same journal breaks the reconciliation again and again: at the third break the answer
/// is what the pump holds, and the journal is taken whole as new instead of breaking for good.
func testTheSameJournalBreakingThreeTimesIsTakenWholeAsNew() throws {
    try bench.past(JournalBench.ten(), dayRaw: 80)
    let tenOthers = others + JournalBench.ten(minutesBeforeTwo: 30).prefix(7)
    bench.thenWhole(tenOthers, recordCount: BolusCells.capacity)
    XCTAssertThrowsError(try bench.settle(tenOthers, dayRaw: 92))
    XCTAssertTrue(bench.rows().isEmpty)
    // The days moved on (basal delivered meanwhile) — the bolus answer is the same one.
    bench.thenWhole(tenOthers, recordCount: BolusCells.capacity)
    XCTAssertThrowsError(try bench.settle(tenOthers, dayRaw: 93))
    bench.thenWhole(tenOthers, recordCount: BolusCells.capacity)
    XCTAssertTrue(try bench.settle(tenOthers, dayRaw: 94))
    XCTAssertEqual(bench.rows().count, 3)
    XCTAssertEqual(bench.rows().reduce(0.0) { $0 + $1.amountUnits }, 0.3, accuracy: 1e-9)
    // The day's bolus field (94 steps) is not accounted by the records (12 steps): the line
    // is drawn and told, the gate is the user's acknowledgement, not a re-pairing.
    XCTAssertTrue(bench.notices().contains { $0.kind == .journalMismatch })
}

/// A changed journal restarts the count: two breaks of one answer, then a different answer
/// breaks twice — still not settled; its third break is the first that settles.
func testBreaksOfAChangedJournalRestartTheCount() throws {
    try bench.past(JournalBench.ten(), dayRaw: 80)
    let first = others + JournalBench.ten(minutesBeforeTwo: 30).prefix(7)
    let second = [at(9, 12), at(7, 12), at(5, 12)] + JournalBench.ten(minutesBeforeTwo: 30).prefix(7)
    bench.thenWhole(first, recordCount: BolusCells.capacity)
    XCTAssertThrowsError(try bench.settle(first, dayRaw: 92))
    bench.thenWhole(first, recordCount: BolusCells.capacity)
    XCTAssertThrowsError(try bench.settle(first, dayRaw: 92))
    bench.thenWhole(second, recordCount: BolusCells.capacity)
    XCTAssertThrowsError(try bench.settle(second, dayRaw: 92))
    bench.thenWhole(second, recordCount: BolusCells.capacity)
    XCTAssertThrowsError(try bench.settle(second, dayRaw: 92))
    bench.thenWhole(second, recordCount: BolusCells.capacity)
    XCTAssertTrue(try bench.settle(second, dayRaw: 92))
    XCTAssertEqual(bench.rows().count, 3)
    XCTAssertEqual(bench.rows().reduce(0.0) { $0 + $1.amountUnits }, 0.9, accuracy: 1e-9)
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter WholeJournalTests`
Expected: FAIL — third identical settle still throws `CodeFaultError`.

- [ ] **Step 3: Implement the break counter in `BolusReconciliation`**

In `Sources/ApexCore/Bolus/BolusReconciliation.swift`:

1. Add constants next to the other statics:
   `private static let wholeBreakLimit = 3`,
   `private static let breakHashKey = "bolusJournalBreakHash"`,
   `private static let breakCountKey = "bolusJournalBreakCount"`.
2. Add a `forceWhole: Bool = false` parameter to the private `settleRows(...)`. In the
   whole-journal branch keep `emptyTooSoon` unconditional, and guard the throw:
   `if !forceWhole { try table.check(journal, whole, offsetMs: offsetMs) }`.
3. Rework the public `settle(...)` (the one wrapping `store.transaction`) into do/catch:

```swift
do {
    let settled = try store.transaction { try settleRows(..., forceWhole: false) }
    clearWholeBreaks(serial)
    return settled
} catch let fault as CodeFaultError {
    let hash = Self.breakHash(answer)
    let count = noteWholeBreak(serial, hash: hash)
    guard count >= Self.wholeBreakLimit else { throw fault }
    log.warn("Apex: the bolus journal broke the reconciliation \(count) times with the same records: it is taken whole as new")
    clearWholeBreaks(serial)
    return try store.transaction { try settleRows(..., forceWhole: true) }
}
```

   `noteWholeBreak` persists in **its own** `store.transaction` (the failed transaction
   rolled back): read `state(serial, breakHashKey)`/`breakCountKey`; new count is
   `storedHash == hash ? storedCount + 1 : 1`; write both keys; on any store error, log a
   warn and return `1` (never force on an unpersisted count). `clearWholeBreaks` writes
   nil to both keys in its own transaction, ignoring errors.
4. `breakHash(_:)`: FNV-1a 64-bit over `answer.recordCount` and every
   `entry.frame.raw` byte of the **incremental bolus answer only** (never the days
   answer), returned as a hex string. Pure function, no store access.

- [ ] **Step 4: Run the tests**

Run: `swift test --filter WholeJournalTests`
Expected: PASS (new tests + the pre-existing single-break throw test).

- [ ] **Step 5: Run the full core suite, then commit**

Run: `swift test`
Expected: PASS.

```bash
git add Sources/ApexCore/Bolus/BolusReconciliation.swift Tests/ApexCoreTests/Bolus/StartFaultsTests.swift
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
- Modify: `ApexKitUI/ApexPumpScreen.swift` (toggle mirroring the `alarmDuration` binding pattern)
- Test: `Tests/ApexCoreTests/Pulse/SmallRulesTests.swift`, `Tests/ApexCoreTests/Support/Fakes.swift`, `ApexKitTests/ApexManagerStateTests.swift`

**Interfaces:**
- Consumes: `ApexLog` protocol; `ApexManagerState` coding-keys pattern (`decodeIfPresent ?? default`); `ApexPumpScreen` model/settings pattern (`pumpManager.settings.update { $0... }`).
- Produces: `ApexLog.trace(_:)`, `ApexManagerLog.tracePublic: Bool`, `ApexManagerState.tracePublicInLog: Bool` (default `false`).

- [ ] **Step 1: Audit trace events for secrets**

Run: `grep -rn "trace.event" Sources/ApexCore ApexKit | grep -i "serial\|password\|reservoir"`
Expected: no matches. If any field carries a secret or dose/reservoir amount, stop and
remove/redact that field in this task before proceeding (the opt-in must not change what
is acceptable to emit).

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
        system.info("\(message, privacy: .public)")
    } else {
        system.info("\(message, privacy: .private)")
    }
    keep("I", message)
}
```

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
Run: `xcodebuild -project ApexKit.xcodeproj -list` to confirm the `ApexKitTests` scheme name,
then `xcodebuild -project ApexKit.xcodeproj -scheme ApexKitTests -destination 'platform=iOS Simulator,name=iPhone 17' test`
Expected: PASS.

- [ ] **Step 8: Pump-screen toggle**

In `ApexKitUI/ApexPumpScreen.swift`, mirror the `alarmDuration` computed property and its
settings-row binding: add a model accessor for `tracePublicInLog` backed by
`pumpManager.settings.state` / `settings.update { $0.tracePublicInLog = value }`, and a
`Toggle("Readable trace in exported log", ...)` in the same settings section as the
heartbeat-period picker (~line 784). Literal English label, matching neighbouring rows.

- [ ] **Step 9: Full verification, then commit (two commits: core+adapter, UI)**

Run: `swift test` and the `ApexCoreTests` + `ApexKitTests` xcodebuild commands above.
Expected: PASS.

```bash
git add Sources/ApexCore/Host/ApexLog.swift Sources/ApexCore/Trace/ApexTrace.swift ApexKit/ApexPumpManagerState.swift ApexKit/ApexPumpManager.swift Tests/ApexCoreTests/Pulse/SmallRulesTests.swift Tests/ApexCoreTests/Support/Fakes.swift ApexKitTests/ApexManagerStateTests.swift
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

In `BasalRoundingDriverParityTests`, add `import ApexKit` if absent (match
`ApexPumpAlarmTests.swift` imports) and add the argument
`("Apex TruCare III", ApexPumpManager.onboardingSupportedBasalRates)` to the existing
`arguments:` list.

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
Expected: PASS. If no iOS Simulator is available in the environment, fall back to the bench
build command in `AGENTS.md` (Release, `generic/platform=iOS`, unsigned) as a compile check
and state that in the commit/PR description.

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
operator-assisted recovery, bench segment purpose, and a "Dec-09 items, verified" section
(rate fix verified in field; false-short fix present since `274e24f` but never triggered;
APXT export mapping present but trace `<private>` until the opt-in lands; link-aware reads
`7230fcc` behaved). End with the same bottom-line style as the Dec-09 doc.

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
