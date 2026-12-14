# Apex Deferred-Minors Cleanup Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Close the deferred Minor findings from the dec14-fixes and deep-logging plans in four batched, independently-reviewed commits, with no behaviour change beyond the documented fixes.

**Architecture:** Batch 1 fixes the only user-visible latent bug (pump-screen settings re-sync). Batch 2 hardens two production one-liners (break-hash length framing, `@Atomic tracePublic`). Batch 3 is pure test hardening. Batch 4 refreshes docs. Analysis of record: `.superpowers/sdd/2026-12-14-apex-deep-logging/minors-analysis.md` (independent re-assessment at `b5ef1ce`; dispositions D1–D6, L1–L5, NEW-1).

**Tech Stack:** Swift, ApexCore package/tests (`swift test`), ApexKit/ApexKitUI via `ApexKit.xcodeproj` schemes.

**Spec:** `Docs/superpowers/specs/2026-12-14-apex-dec14-fixes-design.md` + `Docs/superpowers/specs/2026-12-14-apex-deep-logging-design.md`; dispositions: minors-analysis report above.

## Global Constraints

- Work only in `/Users/paul/.apex-worktrees/2026-12-14-dec14-fixes`, branch `feat/dec14-fixes` (already checked out). ApexKit repo only; nothing under `/Users/paul/Trio*` is touched.
- Verification commands are pinned (established on this machine):
  - `swift test` (baseline at plan start: 579 passing — re-verify at execution start).
  - ApexCoreTests: `xcodebuild -project ApexKit.xcodeproj -scheme ApexCoreTests -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test`
  - ApexKitTests: `xcodebuild -project ApexKit.xcodeproj -scheme ApexKit -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -derivedDataPath ~/Library/Developer/Xcode/DerivedData/Trio-apex-tests -only-testing:ApexKitTests test` (no standalone `ApexKitTests` scheme exists; never verify via Trio workspace schemes — false-green trap).
- No behaviour change beyond each task's stated fix. In particular: D1 hash change intentionally resets persisted break counts once (fail-safe direction, say so in commit body); D5/L3/L5 are wontfix/defer per analysis — do not touch them beyond Task 5's documentation note.
- Commit messages: English imperative with scope prefix, matching repo history.
- Run builds/tests sequentially (host resource sensitivity observed earlier in session).

## Review Focus

1. **Screen re-sync publishes spuriously.** `read()` runs on a 2 s timer; unguarded assignments would break the pinned `testReadingUnchangedStatePublishesNothing` behaviour. *Pinned by Task 1 (guarded assignments + existing publication test must stay green).*
2. **Hash change resets live break counts.** Length-framed hash differs from every persisted hash; first post-upgrade break must start at 1, never force. *Pinned by Task 2 (existing self-heal suite stays green unchanged).*
3. **Atomic wrapper surprises.** `@Atomic` on `tracePublic` must not change any call site's syntax or semantics (init seed, onChange refresh, trace() read). *Pinned by Task 3 (existing wiring test stays green).*
4. **Test-hardening that weakens assertions.** XCTUnwrap/guard changes must keep or strengthen every existing assertion (counts, byte equality, ordering). *Pinned by Task 4 (diff must be assertion-monotonic).*
5. **Docs inventing facts.** Bench provenance clause may only state operator-confirmed facts from this session (installed 13 Dec evening, Syai V1.5 bench test, .109/e7b25bf); test counts must come from a fresh run in this task, not copied. *Pinned by Task 5 verification.*

---

### Task 1: Screen batch — `read()` re-sync + seed-from-true test (D2 + L4)

**Files:**
- Modify: `ApexKitUI/ApexPumpScreen.swift` (`read()` guarded-assignment block ~:152-164)
- Test: `ApexKitTests/ApexPumpScreenModelTests.swift`

**Interfaces:**
- Consumes: existing `ApexConst.heartbeatPeriod(_:)` normalization; `ApexManagerSettings.state` snapshot; model construction pattern at `ApexPumpScreenModelTests.swift:9-10`.
- Produces: `read()` re-syncs `heartbeatPeriod` (normalized), `tracePublicInLog`, `deepLogging` under `if !=` guards; no signature changes.

- [ ] **Step 1: Write the failing tests**

In `ApexPumpScreenModelTests`, add (mirror the existing test's manager/model
construction and close balancing; note the *existing* first test's double
`close()` is load-bearing — two `open()` calls — leave it alone):

```swift
func testReadingResyncsSettingsFieldsChangedBehindTheModel() {
    var state = ApexManagerState()
    state.heartbeatPeriod = 3
    state.tracePublicInLog = true
    state.deepLogging = true
    let manager = ApexPumpManager(state: state, passwords: ApexMemoryPasswordStore())
    let model = ApexPumpScreenModel(manager)
    defer { model.close() }
    // Init seeding already reflects the pre-set state for the two Bools.
    XCTAssertTrue(model.tracePublicInLog)
    XCTAssertTrue(model.deepLogging)
    // Change all three behind the model, then read() must re-sync them.
    manager.settings.update {
        $0.heartbeatPeriod = 6
        $0.tracePublicInLog = false
        $0.deepLogging = false
    }
    model.open()
    XCTAssertEqual(model.heartbeatPeriod, 6)
    XCTAssertFalse(model.tracePublicInLog)
    XCTAssertFalse(model.deepLogging)
}
```

(If `ApexPumpManager(state:passwords:)` parameter labels differ, copy the exact
construction from the existing test at :9-10 and mutate state via
`manager.settings.update` before model creation instead — report the deviation.)

Also fix the NEW deep-toggle test's redundant double `close()` (one `open()`-less
test, one needed `close()`): remove exactly one `model.close()` from its defer,
only in that test.

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild -project ApexKit.xcodeproj -scheme ApexKit -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -derivedDataPath ~/Library/Developer/Xcode/DerivedData/Trio-apex-tests -only-testing:ApexKitTests/ApexPumpScreenModelTests test`
Expected: FAIL (model fields stay at initial values after behind-the-model update).

- [ ] **Step 3: Implement the re-sync**

In `read()`, inside the existing guarded-assignment region (~:152-164), add
guarded assignments for the three settings fields, heartbeat normalized:

```swift
let newHeartbeatPeriod = ApexConst.heartbeatPeriod(state.heartbeatPeriod)
if heartbeatPeriod != newHeartbeatPeriod { heartbeatPeriod = newHeartbeatPeriod }
if tracePublicInLog != state.tracePublicInLog { tracePublicInLog = state.tracePublicInLog }
if deepLogging != state.deepLogging { deepLogging = state.deepLogging }
```

Match the block's existing guard/assignment style exactly. Do not touch setters.

- [ ] **Step 4: Run tests**

Run: Step 2 command.
Expected: PASS — including the pre-existing `testReadingUnchangedStatePublishesNothing`
(guards must suppress republication when nothing changed).

- [ ] **Step 5: Commit**

```bash
git add ApexKitUI/ApexPumpScreen.swift ApexKitTests/ApexPumpScreenModelTests.swift
git commit -m "fix(ui): re-sync settings fields in read() and pin seeding from true state"
```

### Task 2: Production hardening D1 — length-framed break hash

**Files:**
- Modify: `Sources/ApexCore/Bolus/BolusReconciliation.swift` (`wholeBreakHash`, :161-176)
- Test: `Tests/ApexCoreTests/Bolus/StartFaultsTests.swift`

**Interfaces:**
- Consumes: `ApexJournalAnswer<ApexBolusRecord>`, `ApexRead` (dummy records suffice).
- Produces: `static func wholeBreakHash(_ whole: ApexJournalAnswer<ApexBolusRecord>) -> String` (becomes `static`); same FNV-1a core plus length framing. Persisted hash values change format — documented fail-safe reset.

- [ ] **Step 1: Write the failing test**

Add to `StartFaultsTests.swift`:

```swift
/// Same concatenated bytes and recordCount, different partition into entries:
/// the identity of a whole journal must differ (length framing, D1).
func testWholeBreakHashDistinguishesEntryPartitions() {
    let bytes = (0..<46).map { UInt8($0) }
    func answer(_ lengths: [Int]) -> ApexJournalAnswer<ApexBolusRecord> {
        var offset = 0
        let reads = lengths.map { length -> ApexRead<ApexBolusRecord> in
            let frame = ApexResponseFrame(Array(bytes[offset..<offset + length]))
            offset += length
            // ApexBolusRecord is never inspected by the hash; any record value works.
            return ApexRead(frame, ApexBolusRecord(index: 0, clockSeconds: 0, rawRequested: 0, rawDelivered: 0))
        }
        return ApexJournalAnswer(reads, recordCount: 2)
    }
    XCTAssertNotEqual(
        BolusReconciliation.wholeBreakHash(answer([22, 24])),
        BolusReconciliation.wholeBreakHash(answer([24, 22]))
    )
}
```

(Adjust `ApexRead`/`ApexBolusRecord` initializer labels to the actual members —
read their declarations first; the hash must stay independent of record values.)

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter StartFaultsTests`
Expected: FAIL (hashes equal — concatenated bytes identical today).

- [ ] **Step 3: Implement**

In `wholeBreakHash`: feed `entries.count` as 8 LE bytes before the loop and each
`entry.frame.raw.count` as 4 LE bytes before that frame's bytes. Keep FNV-1a
constants/order otherwise identical. Make the function `static` (it uses only its
parameter) and update its single call site in `noteWholeBreak`.

- [ ] **Step 4: Run tests**

Run: `swift test --filter StartFaultsTests`, then full `swift test`.
Expected: PASS (existing self-heal suite unchanged — it never compares hashes across versions).

- [ ] **Step 5: Commit**

```bash
git add Sources/ApexCore/Bolus/BolusReconciliation.swift Tests/ApexCoreTests/Bolus/StartFaultsTests.swift
git commit -m "fix(core): length-frame the whole-journal break hash (persisted hashes reset once, fail-safe)"
```

### Task 3: Production hardening D3 — `@Atomic var tracePublic`

**Files:**
- Modify: `ApexKit/ApexPumpManagerState.swift` (`ApexManagerLog.tracePublic`, :443)
- Test: none new (existing `testManagerSeedsAndRefreshesLogTracePublicFromState` covers semantics)

**Interfaces:**
- Consumes: public `@Atomic` property wrapper in ApexCore (`Support/Atomic.swift`).
- Produces: identical access syntax at all call sites (`ApexPumpManager.swift:75,105`, `trace()` read, tests).

- [ ] **Step 1: Verify current failure mode is compile-only**

Run: none (no new test — deterministic race tests are flaky by nature, per analysis).
Record in the report that verification is the existing wiring test + full ApexKitTests.

- [ ] **Step 2: Implement**

Change `var tracePublic = false` to `@Atomic var tracePublic = false`.
No other changes in the file. (`onProblem` just below keeps its existing pattern — out of scope.)

- [ ] **Step 3: Run tests**

Run: pinned ApexKitTests xcodebuild (Global Constraints) and `swift test`.
Expected: PASS both, unchanged counts.

- [ ] **Step 4: Commit**

```bash
git add ApexKit/ApexPumpManagerState.swift
git commit -m "fix: guard ApexManagerLog.tracePublic with @Atomic"
```

### Task 4: Test-hardening batch (D4 + L1 + L2)

**Files:**
- Test: `Tests/ApexCoreTests/Pulse/SmallRulesTests.swift`
- Test: `Tests/ApexCoreTests/Exchange/ApexExchangeTimingTests.swift`

**Interfaces:** none (test-only; no production changes allowed in this task).

- [ ] **Step 1: Apply the three hardening edits**

1. D4 (`testTraceEventsGoThroughTheTraceChannel`, :371): add `throws` if absent and
   replace `log.traces[0]` with `try XCTUnwrap(log.traces.first)` before the
   `contains("APXT|")` assertion. Keep count assertion first.
2. L1 (`testDeepChunkFormatsAndGatesOnDeepLoggingOnly`): add
   `XCTAssertTrue(log.lines.isEmpty)` after the deep emission, and a full-line pin:
   with fixed `TestTime()` default (1_793_714_400_000 ms) and run derivation in
   `ApexTrace`, assert the emitted deep line equals
   `DEEP|1|1793714400000|1|re8e0s0|RX|len=3|aa 02 ff`
   (verify run string from a green run first; if it differs, use the observed
   correct value and note it in the report — do not guess).
3. L2 (`ApexExchangeTimingTests` deep tests): make the `seq` helper throwing via
   `try XCTUnwrap(Int(...))`; add `XCTAssertEqual(link.writes.count, 1)` before the
   verbatim test's guard (or `XCTFail` in its else); optionally add
   `seq(RX) < seq(done)` assertion to the CRC-broken test. Do not touch the
   CRC placement sub-concern (wontfix per analysis).

- [ ] **Step 2: Run tests**

Run: `swift test --filter 'ApexTraceChannelTests|ApexExchangeTimingTests'`, then full `swift test`.
Expected: PASS, executed counts show the touched tests ran (not vacuous filters).

- [ ] **Step 3: Commit**

```bash
git add Tests/ApexCoreTests/Pulse/SmallRulesTests.swift Tests/ApexCoreTests/Exchange/ApexExchangeTimingTests.swift
git commit -m "test: harden deep/trace assertions (unwrap subscripts, pin full deep line)"
```

### Task 5: Docs batch (D6 qualifiers + NEW-1 + L5 caveats)

**Files:**
- Modify: `Docs/status.md`
- Modify: `Docs/2026-12-14-seven-day-log-observations.md`

**Interfaces:** none (documentation only).

- [ ] **Step 1: Get the authoritative test count**

Run: `swift test` and record the executed count. (Expected 580 after Task 2's +1 hash test; use the observed number, never a copied one.)

- [ ] **Step 2: Apply the doc edits**

1. `status.md` State section: refresh the stale count from Step 1 and cross-reference
   the deep-logging commits/range (fix NEW-1).
2. `status.md` Trio-harness submodule line: add as-of qualifier
   `(as of 2026-12-09; not re-checked 2026-12-14)` — do not change the pin value.
3. `status.md` window short-names: `09–14.12` → `07–14.12` where the full span is
   meant (both occurrences).
4. Observations doc environment line: append `(carried over from the Dec-09 review — same bench setup)`.
5. Observations doc bench provenance: one clause in §1 table row and/or §2.4 stating
   only operator-confirmed session facts: installed 13 Dec evening, Syai V1.5 bench
   test (`.109`/`e7b25bf`, 14 status lines, no field evidence attributed). Do not invent any further detail.
6. `status.md` deep-logging entry: append the two L5 caveats in one sentence each —
   sort by seq/epoch-ms (cross-queue emission can invert file order) and TX lines
   are attempts (cross-check EXCH outcome).

- [ ] **Step 3: Verify and commit**

Run: `grep -n "as of 2026-12-09\|carried over\|07–14.12\|sort by seq\|attempt" Docs/status.md Docs/2026-12-14-seven-day-log-observations.md` and `swift test`.
Expected: all markers present; suite green at the Step 1 count.

```bash
git add -f Docs/status.md Docs/2026-12-14-seven-day-log-observations.md
git commit -m "docs: qualify field-notes provenance and refresh status counts"
```

## Self-review notes

- Spec coverage: D1→Task 2, D2+L4→Task 1, D3→Task 3, D4+L1+L2→Task 4, D6+NEW-1+L5-docs→Task 5. D5 wontfix, L3 defer-to-gate, L5 code wontfix — deliberately no task, per analysis dispositions.
- Type consistency: `wholeBreakHash` static-ness changes only Task 2-internal; `@Atomic` access syntax unchanged for Task 3 callers; test counts in Task 5 come from a fresh run, not copied.
- Proportion: five tasks mirroring the analysis batches 1:1; no production code beyond the three pinned one-to-five-line hardenings.
