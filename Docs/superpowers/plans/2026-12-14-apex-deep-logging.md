# Deep Logging (Raw BLE Sniff) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a persisted, default-off `deepLogging` toggle that writes every raw pump-traffic chunk (RX as received, TX as built) into the exported Trio Logs via a dedicated `DEEP|` log channel, verbatim and without Trio-side changes.

**Architecture:** A live preference (`ApexPreferences.deepLogging`) gates two taps in `ApexExchange` — RX at `onDataReceived` entry (before the parser) and TX in `send` after `buildRequest` — which format via `ApexTrace.deepChunk` and emit through a new `ApexLog.deep` channel. The adapter's `ApexManagerLog.deep` writes notice/`.public` to OSLog only (no pump-screen ring, no device-log copy). State, preference and UI follow the existing `tracePublicInLog` patterns exactly.

**Tech Stack:** Swift 5.9 package `ApexCore` (macOS/iOS), `ApexKit`/`ApexKitUI` targets built via `ApexKit.xcodeproj`, XCTest via `swift test` and xcodebuild schemes.

**Spec:** `Docs/superpowers/specs/2026-12-14-apex-deep-logging-design.md`

## Global Constraints

- Work in ApexKit only, worktree `/Users/paul/.apex-worktrees/2026-12-14-dec14-fixes`, branch `feat/dec14-fixes` (already checked out at `2c14a48` + session-summary commit). No Trio-side changes of any kind; no other checkout is touched.
- Capture is **verbatim**: no redaction at the tap — TX identity bytes (frame bytes 6..17) and the `0x35` password-change payload (bytes 18..23) are logged as-is (explicit user ruling for research use on own logs; UI copy must warn about it).
- Persisted toggle, **default off** everywhere: state field default `false`, decode-if-present `?? false`, **no** `currentSchemaVersion` bump.
- Deep emission is independent of `traceEnabled`/`ApexTrace.enabled`; it is gated only on `preferences.deepLogging`, read live at the tap.
- Deep lines go through the new `ApexLog.deep` channel: adapter writes `system.notice` + `privacy: .public`, and must **not** call `keep()` or `onProblem` (pump-screen ring and Trio device log stay free of hex soup).
- Auth traffic is out of scope by construction: no tap in `ApexBluetoothLink` (the `FFC1` password write must never be logged).
- One log line per chunk; no aggregation, no async dispatch (ordering vs EXCH lines must hold), no reassembly (RX logged exactly as delivered to `onDataReceived`).
- Verification is local: `swift test` (baseline 574), `xcodebuild -project ApexKit.xcodeproj -scheme ApexCoreTests -destination 'platform=iOS Simulator,name=iPhone 17' test`, and the `ApexKit` scheme for `ApexKitTests` (no checked-in `ApexKitTests` scheme exists — confirm via `-list`).
- Commit messages: English imperative with scope prefix, matching repo history.

## Review Focus

1. **Deep on, APXT trace off.** A researcher disables APXT trace for a quiet log but leaves deep logging on — DEEP lines must still appear. *Pinned in Task 2 (independence test).*
2. **Garbage / CRC-broken RX chunk.** A chunk the parser will drop (bad CRC, junk before the marker) must still produce an RX deep line with the exact bytes. *Pinned in Task 2 (pre-parser tap test).*
3. **Verbatim TX.** The logged TX copy contains the identity block bytes 6..17 unchanged (the no-redaction ruling is pinned, not just documented). *Pinned in Task 2.*
4. **Default-off safety.** Fresh/migrated state decodes `deepLogging == false`; with the toggle off, zero deep lines are emitted and no existing test changes count. *Pinned in Tasks 1 (preference default) and 3 (legacy decode).*
5. **Pump-screen ring protection.** Deep lines must not enter `ApexManagerLog`'s 800-line `keep()` ring or the Trio device log (`onProblem`). *Pinned in Task 3 (override test).*

---

### Task 1: Core channel — `ApexLog.deep`, `ApexTrace.deepChunk`, preference seam

**Files:**
- Modify: `Sources/ApexCore/Host/ApexLog.swift`
- Modify: `Sources/ApexCore/Host/HostSeams.swift` (`ApexPreferences`)
- Modify: `Sources/ApexCore/Trace/ApexTrace.swift`
- Test: `Tests/ApexCoreTests/Support/Fakes.swift` (`CollectingLog`, `TestPreferences`)
- Test: `Tests/ApexCoreTests/Pulse/SmallRulesTests.swift`

**Interfaces:**
- Consumes: existing `ApexTrace` seq/session machinery (`ApexTrace.swift` `event(_:_:_:)`), `ApexFrame.hex(_:)`.
- Produces: `ApexLog.deep(_ message: String)` (requirement + default forwarding to `trace`), `ApexTrace.deepChunk(_ direction: String, _ bytes: [UInt8])`, `ApexPreferences.deepLogging: Bool { get }` (requirement + extension default `false`), `CollectingLog.deepLines: [String]`, `TestPreferences.deepLogging: Bool = false`.

- [ ] **Step 1: Write the failing tests**

In `SmallRulesTests.swift`, next to `testTraceEventsGoThroughTheTraceChannel`, add:

```swift
func testDeepChunkFormatsAndGatesOnDeepLoggingOnly() {
    let log = CollectingLog()
    let preferences = TestPreferences()
    let trace = ApexTrace(log, preferences, TestTime())
    // Off by default: nothing emitted, no sequence consumed.
    trace.deepChunk("RX", [0xAA, 0x02, 0xFF])
    XCTAssertTrue(log.deepLines.isEmpty)
    // On, with APXT trace disabled: still emitted, APXT-shaped with DEEP marker.
    preferences.traceEnabled = false
    preferences.deepLogging = true
    trace.deepChunk("RX", [0xAA, 0x02, 0xFF])
    XCTAssertEqual(log.deepLines.count, 1)
    let line = log.deepLines[0]
    XCTAssertTrue(line.hasPrefix("DEEP|1|"), line)
    XCTAssertTrue(line.contains("|RX|len=3|"), line)
    XCTAssertTrue(line.hasSuffix("aa 02 ff"), line)
    XCTAssertTrue(log.tracedEvents().isEmpty)
}
```

(Adjust the hex-suffix expectation to whatever `ApexFrame.hex` already produces in this codebase — check its case/separator before writing the assertion; the bytes must round-trip through `hexToBytes` in tests.)

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter SmallRulesTests`
Expected: FAIL (compile: `deepLogging`/`deepChunk`/`deepLines` do not exist).

- [ ] **Step 3: Add the channel and preference**

`ApexLog.swift`: add `func deep(_ message: String)` to the protocol; in the existing
public extension add `func deep(_ message: String) { trace(message) }`.

`HostSeams.swift`: add `var deepLogging: Bool { get }` beside `traceEnabled` (:47);
add a protocol extension default `var deepLogging: Bool { false }` so conformers
without the property still compile.

`ApexTrace.swift`: add

```swift
public func deepChunk(_ direction: String, _ bytes: [UInt8]) {
    if !preferences.deepLogging { return }
    lock.lock()
    seq += 1
    let body = "\(Self.markerDeep)|\(Self.version)|\(time.nowMs())|\(seq)|\(run)s\(sessionId)|\(Self.clean(direction))|len=\(bytes.count)|\(ApexFrame.hex(bytes))"
    lock.unlock()
    log.deep(body)
}
```

with `static let markerDeep = "DEEP"` beside `marker`. Mirror `event`'s lock/seq
discipline exactly (read its current body first; `sessionId` there is a computed
lock-guarded property — reuse it, do not add a second counter).

`Fakes.swift`: `TestPreferences` gains `var deepLogging = false`;
`CollectingLog` gains `private(set) var deepLines: [String] = []` and
`func deep(_ message: String) { deepLines.append(message) }` (override, so test
traffic never enters `lines`/`tracedEvents()`).

- [ ] **Step 4: Run tests**

Run: `swift test --filter SmallRulesTests`
Expected: PASS.

- [ ] **Step 5: Full suite, then commit**

Run: `swift test`
Expected: PASS (574 baseline + 1 new; `NoLog`/`TestLog` conformers compile via the defaults).

```bash
git add Sources/ApexCore/Host/ApexLog.swift Sources/ApexCore/Host/HostSeams.swift Sources/ApexCore/Trace/ApexTrace.swift Tests/ApexCoreTests/Support/Fakes.swift Tests/ApexCoreTests/Pulse/SmallRulesTests.swift
git commit -m "feat(core): add the deep-log channel and deepChunk formatting"
```

### Task 2: Exchange taps — RX chunk in, TX frame out

**Files:**
- Modify: `Sources/ApexCore/Exchange/ApexExchange.swift`
- Test: `Tests/ApexCoreTests/Exchange/ApexExchangeTimingTests.swift` (or the nearest existing exchange test file — check where `ApexExchange` + `TestLink` benches live)

**Interfaces:**
- Consumes: `ApexTrace.deepChunk(_:_:)` and `ApexPreferences.deepLogging` from Task 1; existing `TestLink` (`writes`, `replyScript`), `TestTime`, `CollectingLog.deepLines`.
- Produces: RX tap at `ApexExchange.onDataReceived` entry; TX tap in `ApexExchange.send` after `buildRequest`, before `link.write`. No signature changes.

- [ ] **Step 1: Write the failing tests**

Using the file's existing exchange bench, add tests asserting on `log.deepLines`:

```swift
func testDeepLoggingCapturesRxChunkTXFrameAndGates() throws {
    // deepLogging = false (default): a full request/reply exchange emits no deep lines.
    // deepLogging = true: exactly one TX line (bytes == link.writes.first) and one RX
    // line per scripted reply chunk, in order, before the EXCH done trace line.
}

func testDeepLoggingCapturesACrcBrokenReplyChunk() throws {
    // Script a reply chunk with a corrupted CRC (build a valid frame then flip a byte
    // after CRC computation via crcMadeGood-style helpers in TestSupport).
    // Assert: one RX deep line with the exact corrupted bytes, even though the
    // parser drops the frame and the request times out/retries per existing rules.
}

func testDeepLoggingIsIndependentOfTraceEnabled() throws {
    // preferences.traceEnabled = false, deepLogging = true:
    // deep lines present, tracedEvents() (APXT) empty.
}

func testDeepTxLineIsVerbatimIncludingIdentity() throws {
    // deepLogging = true; perform one read; assert the TX deep line's hex decodes
    // (hexToBytes) to exactly link.writes[0], identity bytes 6..<18 included.
}
```

Name them in the file's existing style; reuse its exchange-construction helper
verbatim rather than building a second bench.

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter ApexExchange`
Expected: FAIL (no deep lines emitted).

- [ ] **Step 3: Add the taps**

In `ApexExchange.onDataReceived(_:)`: first statement after the chunk arrives
(before `parser.feed`, adjacent to the existing `countIn` call):
`trace.deepChunk("RX", chunk)`.

In `ApexExchange.send(...)`: after the request frame is built and immediately
before `link.write(request)` (adjacent to the existing `trace.countOut(request.count)`):
`trace.deepChunk("TX", request)`.

No other exchange changes: no async dispatch, no filtering by opcode, no
redaction of any bytes (verbatim ruling).

- [ ] **Step 4: Run tests**

Run: `swift test --filter ApexExchange`
Expected: PASS (new tests + all pre-existing exchange tests unchanged).

- [ ] **Step 5: Full suite, then commit**

Run: `swift test`
Expected: PASS (574 + Task 1's 1 + Task 2's new tests).

```bash
git add Sources/ApexCore/Exchange/ApexExchange.swift Tests/ApexCoreTests/Exchange/ApexExchangeTimingTests.swift
git commit -m "feat(core): sniff raw RX chunks and TX frames at the exchange when deep logging is on"
```

(Adjust the test-file path in the `git add` to the file you actually extended.)

### Task 3: Adapter state + log override

**Files:**
- Modify: `ApexKit/ApexPumpManagerState.swift` (state field; `ApexManagerSettings` getter; `ApexManagerLog.deep` override)
- Test: `ApexKitTests/ApexManagerStateTests.swift`

**Interfaces:**
- Consumes: `ApexLog.deep(_:)` from Task 1; `ApexPreferences` conformance lives on `ApexManagerSettings` in this file.
- Produces: persisted `ApexManagerState.deepLogging: Bool` (default `false`); `ApexManagerSettings.deepLogging`; `ApexManagerLog.deep` override (notice/`.public`, no `keep()`, no `onProblem`).

- [ ] **Step 1: Write the failing tests**

In `ApexManagerStateTests`, mirroring the existing `tracePublicInLog` tests:

```swift
func testDeepLoggingDefaultsFalseWithoutTheKeyAndRoundTrips() throws {
    // decode the existing legacy fixture JSON (no deepLogging key) -> false
    // set true, encode, decode -> true
}

func testDeepOverrideDoesNotTouchTheKeptLines() {
    let log = ApexManagerLog()
    log.deep("DEEP|1|0|1|r0s0|RX|len=1|aa")
    XCTAssertTrue(log.lines.isEmpty)
}
```

(`ApexManagerLog` is internal to the ApexKit target — the test target already uses
`@testable import ApexKit`; verify the existing import style in the file first.)

- [ ] **Step 2: Run tests to verify they fail**

Run: `xcodebuild -project ApexKit.xcodeproj -list` (confirm scheme), then
`xcodebuild -project ApexKit.xcodeproj -scheme ApexKit -destination 'platform=iOS Simulator,name=iPhone 17' test -only-testing:ApexKitTests/ApexManagerStateTests`
Expected: FAIL (no such property/method).

- [ ] **Step 3: Implement**

In `ApexManagerState.swift`:
1. Add `var deepLogging = false` beside `traceEnabled` (:81); add `deepLogging` to
   `CodingKeys`; decode `try c.decodeIfPresent(Bool.self, forKey: .deepLogging) ?? false`;
   encode unconditionally. No `currentSchemaVersion` bump.
2. `ApexManagerSettings`: add `var deepLogging: Bool { state.deepLogging }`
   mirroring the `traceEnabled` getter (locked snapshot read).
3. `ApexManagerLog`: add `var tracePublic` untouched; add override exactly:

```swift
func deep(_ message: String) {
    system.notice("\(message, privacy: .public)")
}
```

No `keep("I", …)` call, no `onProblem` — deliberate, per spec (ring protection).

- [ ] **Step 4: Run tests**

Run: the Step 2 xcodebuild command, plus `swift test` in the worktree root.
Expected: PASS both.

- [ ] **Step 5: Commit**

```bash
git add ApexKit/ApexPumpManagerState.swift ApexKitTests/ApexManagerStateTests.swift
git commit -m "feat: persist deepLogging and log deep lines at notice/public without the keep ring"
```

### Task 4: Pump-screen toggle

**Files:**
- Modify: `ApexKitUI/ApexPumpScreen.swift`
- Test: existing screen-model tests in `ApexKitTests` (mirror the nearest `tracePublicInLog`/`heartbeatPeriod` model test; if none exists for the toggle pattern, extend `ApexManagerStateTests` instead and say so in the report)

**Interfaces:**
- Consumes: `ApexManagerState.deepLogging` + `ApexManagerSettings.update` from Task 3; existing `@Published`/init-seed/setter pattern (`tracePublicInLog` at :26/:48/:170).
- Produces: `@Published var deepLogging: Bool`, `setDeepLogging(_:)`, Toggle + warning footer in the Heartbeat settings section.

- [ ] **Step 1: Write the failing test**

Mirror the existing screen-model toggle test for `tracePublicInLog` (or heartbeatPeriod):
construct the model over a manager double/state with `deepLogging` unset → model value
`false`; call `setDeepLogging(true)` → `pumpManager.settings.state.deepLogging == true`.

- [ ] **Step 2: Run test to verify it fails**

Run: `xcodebuild -project ApexKit.xcodeproj -scheme ApexKit -destination 'platform=iOS Simulator,name=iPhone 17' test -only-testing:ApexKitTests`
Expected: FAIL (no such property).

- [ ] **Step 3: Implement**

In `ApexPumpScreen.swift`:
1. `@Published var deepLogging: Bool` beside `tracePublicInLog` (:26).
2. Init seed beside :48: `deepLogging = pumpManager.settings.state.deepLogging`.
3. Setter beside `setTracePublicInLog` (:170), mirroring its exact body shape:

```swift
func setDeepLogging(_ value: Bool) {
    deepLogging = value
    pumpManager.settings.update { $0.deepLogging = value }
}
```

4. Toggle directly under the readable-trace toggle (:796 area):

```swift
Toggle("Deep BLE logging (raw traffic)", isOn: Binding(
    get: { model.deepLogging },
    set: { model.setDeepLogging($0) }
))
Text("Exports then contain verbatim pump traffic — including the serial and any "
    + "password-change payload — and logs grow by roughly 1–2 MB per day. "
    + "Turn off when the test is done.")
    .font(.footnote)
    .foregroundStyle(.secondary)
```

Exact label/warning wording above is the pinned UI copy; keep it verbatim.

- [ ] **Step 4: Run tests**

Run: Step 2 command.
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add ApexKitUI/ApexPumpScreen.swift ApexKitTests/ApexManagerStateTests.swift
git commit -m "feat(ui): add the deep BLE logging toggle to the pump screen"
```

(Adjust paths to the test file you actually extended.)

### Task 5: Status docs + operator gate record

**Files:**
- Modify: `Docs/status.md`

**Interfaces:** none (documentation only).

- [ ] **Step 1: Update `Docs/status.md`**

In Known issues / field-test coverage add an entry (builder wording, must state):
`deepLogging` exists on this branch, is default-off and persisted, logs verbatim raw
traffic (serial + any `0x35` payload included) into exports at roughly 1–2 MB/day;
the on-device capture check (toggle on → one heartbeat + one bolus → export →
`grep -c "DEEP|"` > 0, lines not `<private>`) is **not yet run** and is a pre-merge
operator gate on the Trio harness. Do not claim it verified.

- [ ] **Step 2: Verify and commit**

Run: `grep -n "deepLogging\|DEEP|" Docs/status.md` and `swift test`.
Expected: entry present; suite still green (docs-only change).

```bash
git add Docs/status.md
git commit -m "docs: record deep logging and its unverified capture gate in status"
```

(Force-add with `git add -f` if the local Docs ignore rule refuses it, as with prior docs commits in this repo.)

## Self-review notes

- Spec coverage: verbatim raw chunks (§decisions) → Tasks 1–2; auth structurally
  excluded → Task 2 taps are exchange-only, no link tap anywhere; persisted
  default-off toggle → Tasks 3–4; verbatim TX ruling → Task 2 verbatim test +
  Task 4 warning copy; keep-ring bypass → Task 3 override test; capture gate →
  Task 5 + plan-level operator gate (cannot be automated here); trace-instance
  split acceptance → no task touches `ApexDriver` init (documented limitation).
- Type consistency: `deepChunk(_:_:)` (Task 1) is consumed identically in Task 2;
  `deepLogging` name is identical across preference (Task 1), state (Task 3) and
  UI (Task 4); `ApexLog.deep(_:)` single spelling everywhere.
- Proportion: five tasks for a feature touching core, adapter, UI and docs — each
  task is independently testable and committable; no task's code is transcribed
  beyond the pinned snippets (override body, toggle copy, setter bodies).
