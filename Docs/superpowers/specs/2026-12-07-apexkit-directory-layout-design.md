# ApexKit directory layout design

Date: 2026-12-07
Status: proposed

This design supersedes the earlier decision in
`2026-12-06-apexkit-xcodeproj-design.md` to keep the `TrioAdapter` folder name. The new goal is
directory parity with the other pump kits, not the smallest possible rename-only diff.

## Intent

Make ApexKit's Trio-side code read like the pump kits in Trio:

- `DanaKit/` and `MedtrumKit/` keep their core and UI in separate top-level folders but compile
  them into one kit framework target.
- Their plugin and tests are separate targets.
- The kit framework target is named after the kit, not after its host.

ApexKit already follows the target part of that pattern. Only its source layout is irregular:
`TrioAdapter/` mixes the LoopKit adapter, host history bridge, alerts, state, screens and assets.

This change is structural only. It must not change runtime behavior, public API, target names,
products, SwiftPM products, or Trio integration.

## Goals

- Rename `TrioAdapter/` to `ApexKit/` and keep non-UI adapter code there.
- Move UI code and the asset catalog to `ApexKitUI/`.
- Keep both directories compiled by the existing `ApexKit` framework target.
- Keep explicit Xcode groups; do not convert the project to synchronized groups in this pass.
- Leave `Sources/ApexCore/`, `Sources/ApexBluetooth/`, `Tests/ApexCoreTests/` and `Package.swift`
  unchanged.
- Leave `ApexKitPlugin/` and its target unchanged.
- Update current documentation and stale inline comments that name `TrioAdapter/`.

## Non-goals

- No separate `ApexKitUI` framework target.
- No target, scheme, product or bundle-identifier changes.
- No public/internal access-control changes.
- No changes to pump protocol, dosing, alerts, persistence, UI behavior or tests.
- No move of the SwiftPM core or its tests.
- No rewrite of historical `Docs/` plans, analyses or specs.

## Anti-goals

- A build that works only because an Xcode group was accidentally left pointing at the old path.
- A UI target split that forces adapter internals to become public.
- A SwiftPM layout change that breaks `swift test`.
- A "cleanup" that edits behavior while moving files.

## Current layout

```text
ApexKit/
  ApexKit.xcodeproj/
  Package.swift
  Sources/ApexCore/          # ApexCore framework and SwiftPM target
  Sources/ApexBluetooth/     # ApexBluetooth framework and SwiftPM target
  TrioAdapter/               # ApexKit framework: adapter + UI + assets
  ApexKitPlugin/             # ApexKitPlugin.loopplugin
  Tests/ApexCoreTests/       # ApexCoreTests.xctest and SwiftPM test target
  Docs/
```

Target graph:

```text
ApexCore.framework
ApexBluetooth.framework -> ApexCore
ApexKit.framework -> ApexCore, ApexBluetooth, LoopKit, LoopKitUI
ApexKitPlugin.loopplugin -> ApexKit
ApexCoreTests.xctest -> ApexCore
```

Trio links and embeds `ApexCore`, `ApexBluetooth` and `ApexKit`. It imports `ApexKit` and does not
link the plugin. None of that changes.

## Chosen approach

Variant A: adapter-only directory split, with the existing target graph and SwiftPM layout.

`ApexKit` framework sources will come from two top-level folders, mirroring DanaKit and
MedtrumKit:

```text
ApexKit/
  ApexKit/                   # non-UI adapter code
  ApexKitUI/                 # screens, UI coordinator, assets
  Sources/ApexCore/          # unchanged
  Sources/ApexBluetooth/     # unchanged
  ApexKitPlugin/             # unchanged
  Tests/ApexCoreTests/       # unchanged
```

The `ApexKit` target compiles both `ApexKit/` and `ApexKitUI/`. There is no new target.

## File map

| Current path | New path | Notes |
|---|---|---|
| `TrioAdapter/ApexAlerts.swift` | `ApexKit/ApexAlerts.swift` | adapter/alerts |
| `TrioAdapter/ApexHostRows.swift` | `ApexKit/ApexHostRows.swift` | host history/event bridge, not UI |
| `TrioAdapter/ApexPumpManager.swift` | `ApexKit/ApexPumpManager.swift` | adapter root |
| `TrioAdapter/ApexPumpManager+Commands.swift` | `ApexKit/ApexPumpManager+Commands.swift` | LoopKit commands |
| `TrioAdapter/ApexPumpManager+Compatibility.swift` | `ApexKit/ApexPumpManager+Compatibility.swift` | compatibility overloads |
| `TrioAdapter/ApexPumpManagerState.swift` | `ApexKit/ApexPumpManagerState.swift` | persisted state |
| `TrioAdapter/ApexPumpManager+UI.swift` | `ApexKitUI/ApexPumpManager+UI.swift` | UI conformance and coordinator |
| `TrioAdapter/ApexPairingView.swift` | `ApexKitUI/ApexPairingView.swift` | Pairing UI |
| `TrioAdapter/ApexPumpScreen.swift` | `ApexKitUI/ApexPumpScreen.swift` | Pump screen |
| `TrioAdapter/Assets.xcassets` | `ApexKitUI/Assets.xcassets` | remains in ApexKit target resources |
| — | `ApexKit/ApexPumpManager+Pairing.swift` | new file, extracted from `+UI` |

### Pairing extraction

`ApexPumpManager+UI.swift` currently contains both the `PumpManagerUI` conformance/coordinator and
the `pair(address:serial:password:insulin:done:)` method. The method is adapter behavior, not UI.

Move that method verbatim to `ApexKit/ApexPumpManager+Pairing.swift`:

- same signature;
- same body;
- same access level;
- same call sites.

Do not split `ApexUICoordinator` out of `ApexPumpManager+UI.swift` in this pass. That is a larger
file-level change and is not needed for the top-level directory standard.

## Xcode project changes

Keep the existing explicit `PBXGroup` structure:

- Rename the `TrioAdapter` group to `ApexKit` and set its path to `ApexKit`.
- Create an `ApexKitUI` group with path `ApexKitUI`.
- Move the three UI file references and the `Assets.xcassets` reference into `ApexKitUI`.
- Add a file reference and `PBXBuildFile` for `ApexPumpManager+Pairing.swift`; add it to the
  `ApexKit` target's Sources phase.
- Keep every existing file reference in the `ApexKit` target's Sources/Resources phases.
- Do not change build settings, schemes, target dependencies, product types or wrapper extensions.

The resource catalog stays in the `ApexKit` target. `Bundle(for: ApexPumpManager.self)` must keep
finding `apex-pump` in `ApexKit.framework`.

## Documentation

Update current references only:

- `README.md` (English and Russian sections) to describe `ApexKit/` and `ApexKitUI/`.
- The stale `TrioAdapter/Assets.xcassets` comment in `ApexPumpManager+UI.swift`.
- The `TrioAdapter` comment in `TrioTests/DeviceCatalogTests.swift`, if it describes the current
  asset location.

Leave historical design documents, plans and analysis under `Docs/` unchanged; they describe the
state at their dates. This design document is the current source of truth for the new layout.

## Behavior preservation

The change stays inside one framework target:

- no files move between modules;
- no declarations change access level;
- no target names or products change;
- no serialized state or alert identifiers change;
- no UI text, layout or interaction changes;
- the asset remains in the same framework bundle.

The only code-shape change is moving the `pair` method to another file in the same module. Its body
is not edited.

## Verification

Minimum checks after the move:

1. `git diff --check` and inspect `git status`.
2. `swift test` in `ApexKit`, proving `Package.swift` and the core targets are unaffected.
3. Build the `ApexKit` scheme from `Trio.xcworkspace` with code signing disabled.
4. Run the existing Trio Apex tests:
   - `TrioTests/ApexReservoirTests`
   - `TrioTests/ApexPumpAlarmTests`
5. Inspect the built `ApexKit.framework`:
   - `apex-pump` is present in the compiled asset catalog;
   - no active source or resource path still points at `TrioAdapter/`.
6. Confirm the `ApexKit` target's Sources phase contains all moved files plus the new pairing file.

If the standalone `ApexKit` scheme cannot build from the workspace because of LoopKit, build the
`Trio` scheme instead; the required proof is that the same framework target compiles and embeds.

## Approaches considered

- **A. Adapter-only split (chosen).** Minimal churn, matches DanaKit/MedtrumKit, keeps target graph
  and SwiftPM untouched.
- **B. Move core and tests to top-level too.** Closer to a uniform repository tree, but requires
  `Package.swift` path changes and a larger Xcode project rewrite without a functional benefit.
- **C. Separate `ApexKitUI` framework target.** Rejected: DanaKit and MedtrumKit do not do this, and
  it would force internal adapter types across a module boundary.
- **D. Convert to synchronized groups.** Deferred. It is a project-format change, not required for
  directory clarity; it can be evaluated separately.

## Risks

- A stale Xcode group path can exclude a file from the build. The build and Sources-phase checks
  catch this.
- A missed asset-catalog move can make `onboardingImage`/`smallImage` nil. The built-framework asset
  check catches this.
- The pairing extraction can drift from the original body. Move it verbatim and diff the removed
  block against the new file.
- Top-level `ApexKit/` and `ApexKitUI/` folders are outside SwiftPM's `Sources/` tree, so SwiftPM
  should ignore them; `swift test` proves it.

## Out of scope

- Splitting `ApexPumpScreen.swift` into smaller view/model files.
- Splitting `ApexUICoordinator` into its own file.
- Renaming `ApexManagerState`, `ApexAlerts`, `ApexHostRows` or any public type.
- Adding an `ApexKitTests` target.
- Moving tests out of Trio.
- Any pump behavior, protocol, dosing, alert or persistence change.
