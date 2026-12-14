# Deep logging (raw BLE sniff) — design

Status: implemented on feat/dec14-fixes (2026-12-14); on-device capture gate pending — see Risks/Verification.
Supersedes no prior spec; companion to
`2026-12-14-apex-dec14-fixes-design.md` (the trace opt-in whose channel this reuses).

## Intent and why

The driver currently logs outcomes and decoded events, not the wire bytes. Two field
incidents showed the cost: the 2026-12-14 night CodeFault (pump answers that no
warn-level line can explain) and the 17:00 occlusion (bolus stopped, no completion
frame, no journal record, no alarm code in any status Trio read). In both cases the
bytes on the wire would have settled the question — fragmentation, CRC failures,
garbage before the marker, heartbeat-spliced frames, exact progress cadence — and in
both cases they were discarded by design (parser drops) or never captured.

Deep logging is a research instrument, not a product feature: with it on, an operator
can capture raw traffic during bench/protocol work and afterwards claim with high
confidence that what the driver asserts about the pump was observed on the wire,
repeatedly. It is default-off and stays off in normal use.

## Goals

- One persisted toggle (`deepLogging`, default off) that, while on, writes every
  pump-traffic chunk entering or leaving the driver into the exported Trio Logs
  through the existing `apex.kit` OSLog channel — no Trio-side code change.
- Capture at raw-chunk granularity in both directions, before any parsing or
  frame-splitting decisions, so fragmentation and corruption are visible.
- Zero behaviour change while off (no formatting, no allocation beyond the checks).
- Testable without hardware through the existing `TestLink` seam.

## Non-goals

- No reassembled-frame layer and no decoded-event layer (those exist: APXT trace).
- No capture of pairing/auth traffic (see Constraints — it structurally cannot
  reach the tap).
- No new Trio-side code; no exporter changes.
- No volume cap, rotation, or auto-disable logic in v1 (see Risks).
- Not a production feature: no attempt to make it safe-by-default for general users
  beyond default-off + UI warning copy.

## Anti-goals

- Making logs bigger "just in case" by default.
- Losing chunk order (no async dispatch that can scramble RX chunks vs EXCH lines).
- Polluting the pump-screen Driver Log ring with hex soup.

## Constraints (from code and protocol, verified 2026-12-14)

- Single choke points exist: RX — `ApexBluetoothLink.peripheral(_:didUpdateValueFor:)`
  → `ApexExchange.onDataReceived(_:)`; TX — `ApexExchange.send` → `link.write`.
  There is no MTU chunking code (frames ≤116 B, pump grants ATT MTU 251); one
  `writeValue` per frame.
- `ApexBluetoothLink` runs on the serial BLE queue `apex.bluetooth.link`, which is
  also the CB delegate queue; trace formatting already happens synchronously there.
  TX tap in `send` runs on the driver queue.
- Auth password presentation never traverses the exchange: `writePassword()` writes
  12 B directly to `FFC1` (`ApexBluetoothLink.swift:552-563`), bypassing `write()`.
  The exchange-level tap therefore cannot capture it.
- Every TX frame carries the identity block `APEX`+serial at frame bytes 6..17
  (`ApexFrame.buildRequest`); RX frames carry no identity (protocol §2.2).
  Password *change* (control opcode `0x35`) carries a reversible transformed
  password in payload bytes 18..23 of the TX frame.
- Trio's exporter `Redactor` will not catch hex-encoded serials/passwords
  (whole-token matching; password needle normally absent from rawState because the
  password lives in the Keychain). Source-side behaviour is the only protection.
- `OSLogStore` scope is the current process: exported deep lines only ever cover
  since-last-launch, regardless of the 1/3/7-day export window. There is no size
  cap anywhere in `LogExport`/`LogFileWriter`.
- Volume estimate (agent-derived from code constants): steady heartbeat picture
  ≈14 frames/2.2 KB exported text; ≈0.64 MB/day at 5-min period, ≈1.6 MB/day at
  2-min; bolus-heavy hour ≈+0.1 MB typical; worst realistic 7-day deep-on
  ≈20 MB pre-zip.

## Approaches considered

Granularity (user decision, 2026-12-14): **raw BLE chunks only**. Reassembled frames
were rejected because fragmentation/reassembly errors — a prime incident class —
become invisible; a dual layer was rejected as scope/volume double for a research
tool that will not ship to production.

Tap placement (builder's call, delegated by user):

1. **Exchange level, both directions (chosen).** RX logged at entry of
   `ApexExchange.onDataReceived` (before `parser.feed`); TX logged in
   `ApexExchange.send` after `buildRequest`, before `link.write`.
   Sees exactly the bytes the driver acts on, including CRC-broken, garbage-skipped,
   heartbeat-spliced and foreign/late frames; TX is complete frames (no TX
   fragmentation exists in practice); auth password structurally excluded;
   testable via `TestLink` + `CollectingLog`; both taps read one live preference.
2. **Link level** (`didUpdateValueFor` / `write`): literally everything on the wire,
   but CoreBluetooth-only and currently untestable (no link tests exist), captures
   the auth password on `FFC1` (a must-not-forget redaction obligation), and needs
   frame-layout knowledge duplicated in the Bluetooth target. Rejected: only
   justified for pairing debugging, which is a non-goal.
3. **Post-parser frame tap only**: cleanest semantics, but silently loses CRC-broken
   frames, dropped garbage, and heartbeat-spliced lost bytes — precisely the
   diagnostic cases. Rejected as sole tap.
4. **Exchange RX chunk tap + post-parser frame tap**: belt-and-braces readability;
   roughly doubles volume for multi-frame chunks. Rejected: user chose single-layer
   raw; can be revisited if chunk logs prove hard to read.

## Decisions (user rulings, 2026-12-14)

- **Verbatim capture, no redaction at the tap.** TX frames are logged byte-for-byte,
  including the identity block (serial) and the `0x35` password-change payload.
  Rationale given by user: research use on own logs, data does not leave the
  operator's possession. This is a conscious, recorded choice — the UI copy must
  still warn that exports contain the serial and any password-change payload
  verbatim. (If this feature ever leaves bench use, this decision must be revisited.)
- **Persisted toggle, default off.** `deepLogging` lives in `ApexManagerState`
  like `traceEnabled`/`tracePublicInLog`; survives relaunches until turned off.
  User ruling: a forgotten-on toggle growing exports is the operator's
  responsibility; the UI warning copy carries that.
- **Independent of `traceEnabled`.** Deep emission is gated only on
  `deepLogging` (live read at the tap, same pattern as `ApexTrace.enabled`).
  Turning APXT trace off must not kill deep logging, and vice versa.
- **RX verbatim as received by the exchange** — chunks exactly as delivered by
  CoreBluetooth to `onDataReceived`, before reassembly.

## The how (builder-owned, from the code map)

### Preference and state

- `ApexPreferences` (`Sources/ApexCore/Host/HostSeams.swift`, beside `traceEnabled`
  at :47): add `var deepLogging: Bool { get }`. Conformers: `ApexManagerSettings`
  (adapter) and `TestPreferences` (tests). Provide a protocol-extension default
  `false` so any other conformer compiles unchanged.
- `ApexManagerState` (`ApexKit/ApexPumpManagerState.swift`): add
  `var deepLogging = false` beside `traceEnabled` (:81); CodingKeys case
  `deepLogging`; decode `try c.decodeIfPresent(Bool.self, forKey: .deepLogging) ?? false`;
  encode unconditionally (mirror `traceEnabled` at :133/:161). No
  `currentSchemaVersion` bump (absent key reads as old default, per existing contract).
- `ApexManagerSettings` getter mirrors `traceEnabled` (locked state snapshot read).
  No `onChange` wiring needed for the tap itself (live preference read), so
  `ApexPumpManager.wire()` is untouched by this feature.

### Log channel

- `ApexLog` (`Sources/ApexCore/Host/ApexLog.swift`): add requirement
  `func deep(_ message: String)` with default extension forwarding to `trace(_:)`
  (existing conformers unchanged; `NoLog` stays silent through its `info`).
- `ApexManagerLog` (adapter): override `deep` to write **only** to `os.Logger`
  at `system.notice` with `privacy: .public` — deliberately **not** through
  `keep()` (the 800-line pump-screen ring must not be evicted by hex soup) and not
  through `onProblem` (no Trio device-log copies). Rationale for always-public when
  called: the tap only calls it while `deepLogging` is on, which is itself the
  explicit opt-in to raw export; gating on `tracePublicInLog` too would need two
  toggles for one intent.
- `CollectingLog` (tests): override `deep` to append to a separate `deepLines`
  array (not `lines`, so APXT parsing in `tracedEvents()` is unaffected).

### Line format and sequencing

- `ApexTrace` gains `func deepChunk(_ direction: String, _ bytes: [UInt8])`
  (name indicative; builder may adjust to house style but keep the shape):
  formats `DEEP|1|<epochMs>|<seq>|<run>s<session>|<RX|TX>|len=<n>|<spaced hex>`
  reusing the existing seq/session/run machinery under the same lock, then calls
  `log.deep(line)`. The `DEEP` marker (distinct from `APXT`) makes deep lines
  greppable in exports. Gating inside `deepChunk` on `preferences.deepLogging`
  only — never on `enabled`/`traceEnabled`.
- Hex via existing `ApexFrame.hex(_:)` (spaced, lowercase — `ApexFrame.swift:21`). One log call per chunk
  (RX: as received; TX: the built request frame). No aggregation across chunks.

### Tap points

- RX: first statement of `ApexExchange.onDataReceived(_:)` (after `trace.countIn`
  or before — builder's ordering vs counters is immaterial while off):
  `trace.deepChunk("RX", chunk)` — gated inside `deepChunk`, synchronous on the
  BLE queue like existing trace calls there. No async dispatch (ordering vs
  `EXCH|done` lines must hold).
- TX: in `ApexExchange.send` after `ApexFrame.buildRequest(...)` succeeds, before
  `link.write(...)`: `trace.deepChunk("TX", request)`. Runs on the driver queue.
- Auth path (`writePassword`/`FFC1`, `authAnswered`/`FFC2`) gets **no** tap:
  pairing traffic is out of scope by construction. The toggle therefore also
  cannot capture the auth verdict byte stream; existing failure trace at
  `ApexBluetoothLink.swift:599` remains the only auth diagnostic.

### Trace-instance split (accepted limitation, builder's call)

Production already runs **two** `ApexTrace` instances: one for the BLE link
(`ApexKit/ApexPumpManager.swift:80`, receives `sessionOpen`/`sessionClose`) and one
for the driver/exchange (`Sources/ApexCore/ApexDriver.swift:80-81`, receives
`countIn`/`countOut`/`countExchange`). Consequences that predate this feature and
are **accepted unchanged** here:

- DEEP lines come from the driver instance: their session field is always `s0`
  and their `seq` counter is independent of BLE/SESS APXT lines.
- `SESS|close` exchange/byte counters read from the link instance stay zero
  (they are incremented on the driver instance). Pre-existing; not fixed here.

Unifying the instances would change existing APXT semantics (real session numbers
on EXCH/STATE lines, one global sequence, meaningful `SESS|close` counters) and
require an `ApexDriver` initialization change — scope creep into a research
feature's branch. Correlation between DEEP chunks and EXCH/SESS lines is by the
shared epoch-ms timestamps, which is sufficient for offline analysis. If a future
analysis needs unified sequencing, that is a separate, deliberate change.

### UI

- `ApexPumpScreenModel`: `@Published var deepLogging: Bool` seeded in `init` from
  `pumpManager.settings.state.deepLogging`, setter `setDeepLogging(_:)` doing
  `pumpManager.settings.update { $0.deepLogging = value }` (mirror
  `setTracePublicInLog` / `setHeartbeatPeriod`).
- Toggle in the same Heartbeat settings section, below the readable-trace toggle:
  `Toggle("Deep BLE logging (raw traffic)", isOn: Binding(get:set:))`.
- Footer/warning copy under the toggle (builder wording, must convey all three):
  exports will contain verbatim pump traffic incl. serial and any password-change
  payload; size grows roughly 1–2 MB/day; turn off when the test is done.

### Tests

- Core (`ApexCoreTests`, via `TestLink` + `CollectingLog.deepLines`):
  gating (off → zero deep lines even with traffic; on → RX chunk and TX frame lines
  with exact bytes), independence (`traceEnabled=false` + `deepLogging=true` still
  emits; `deepLogging=false` + trace on emits APXT but no DEEP), verbatim TX
  (identity bytes present in the logged copy — pins the no-redaction ruling),
  chunk-before-parser (a CRC-broken scripted reply still produces an RX deep line),
  ordering (deep RX line precedes the corresponding `EXCH|done`).
- State (`ApexKitTests`): legacy JSON without `deepLogging` decodes `false`;
  round-trip `true` preserved (mirror the `tracePublicInLog` tests).
- Full suites: `swift test`; xcodebuild `ApexCoreTests` and `ApexKitTests` (via the
  `ApexKit` scheme, as established in Task 3).

### Verification beyond tests

Operator gate before merge, same shape as the APXT Step-9 gate: on the Trio
harness with a real pump, enable the toggle, run one heartbeat + one bolus, export,
verify `DEEP|` lines present, byte-exact against a known exchange, and not
`<private>`. Record observed counts in the merge notes.

## Risks

- **Volume:** forgotten-on persisted toggle grows every export (~20 MB/week worst
  realistic pre-zip; no caps anywhere in the exporter). Accepted by user ruling;
  mitigated only by UI copy. Revisit if exports become a pain (rotation/auto-off
  are follow-ups, deliberately not v1).
- **BLE-queue cost:** hex formatting + one os_log per chunk on the serial BLE queue
  delays the next notification's processing. Existing trace calls already run there;
  chunks are ≤248 B. Acceptable for a research toggle; do not dispatch async
  (ordering).
- **Privacy:** verbatim serial + `0x35` payload in exported files — accepted by
  explicit user ruling for bench/research use; must be revisited before any
  non-research use. Auth password presentation remains structurally excluded.
- **Current-process scope:** lines before last relaunch never appear in exports;
  UI copy must not promise completeness across force-quits.
- **Emission order:** Seq allocation happens under lock but emission after unlock, so cross-queue (BLE RX vs driver TX sharing one ApexTrace instance) file order can invert seq order; offline analysis sorts by seq/epoch-ms.
- **TX tap before write:** TX deep line is emitted before `link.write` returns, so a refused write leaves a TX line for a frame never on the wire; offline analysis must cross-check EXCH outcomes.

## Out of scope / follow-ups

- Pairing/auth capture (would need link-level tap + redaction design).
- Post-parser frame annotations (approach 4) if chunk logs prove hard to read.
- Auto-expiry or size caps for the toggle.
- Any Trio-side change (exporter already surfaces `apex.kit`; `DEEP|` lines ride
  the same `[trace] [driver]` prefix).
