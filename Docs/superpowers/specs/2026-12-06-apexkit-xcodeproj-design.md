# ApexKit as a DanaKit-style framework and plugin

Date: 2026-12-06
Status: Proposed
Decision: Layered Xcode project (option 1)

## Intent

ApexKit is currently two things at once:

- a local Swift package with `ApexCore` and `ApexBluetooth` products, linked into Trio as a package; and
- a `TrioAdapter` source folder compiled directly inside the Trio app target.

Every other pump/CGM kit in Trio is a separate Xcode project in `Trio.xcworkspace`, with framework
products that Trio links and embeds. DanaKit is the reference: `DanaKit.framework`, a
`DanaKitPlugin.loopplugin`, and a test target, all in `DanaKit.xcodeproj`.

The goal is to make ApexKit a real module of the same kind, without losing the completed Apex pump
settings UI, the connection header, the reservoir feature, the 453-test core suite, or the existing
branches.

## Goals

- Add `ApexKit.xcodeproj` with framework, plugin, and test targets.
- Add the project to `Trio.xcworkspace` and make Trio consume ApexKit as a framework instead of
  compiling `TrioAdapter` into the app target.
- Keep `ApexCore` and `ApexBluetooth` as separate modules. They are deliberately layered and
  `ApexCore` is plain Swift, testable on Linux.
- Move the LoopKit compatibility shim from Trio into ApexKit so Trio does not need access to
  ApexKit internals.
- Expose only the API Trio and the plugin actually need.
- Keep `Package.swift` as a secondary build and test path for the core.
- Preserve current behavior and pass all existing tests.

## Non-goals

- No new pump features, UI redesign, or protocol changes.
- No change to the pump settings or reservoir behavior that was just completed.
- No merge, rebase, or cleanup of unrelated Trio changes or dirty submodules.
- No attempt to make Trio load pump plugins dynamically. Trio continues to use `DeviceCatalog` and
  `ApexPumpManager` directly, as it does for DanaKit.
- No runtime verification of `ApexKitPlugin` inside the Loop app. The plugin is built and packaged
  as a DanaKit-shaped artifact; Trio does not load it, and the Loop app's LoopKit version is outside
  this change.
- No migration of Apex UI strings into a standalone ApexKit string catalog. The existing strings stay
  in Trio's catalog for this structural change.
- No App Store signing, team setup, or release packaging changes.

## Anti-goals

- Two copies of the same source, or a package target and an Xcode target that can drift apart.
- Losing the 453 core tests or the Linux test path.
- Making `driver`, the store, or settings public just to satisfy Trio.
- Leaving the old local package reference or the old `ApexKit/TrioAdapter` synchronized group in
  Trio after the migration.
- Breaking the existing Apex settings screen, pairing flow, connection header, or reservoir.

## Constraints

- Xcode targets use iOS 17.6, matching Trio and DanaKit.
- `Package.swift` keeps its current iOS 15 / macOS 12 platforms and its Linux/macOS test jobs.
- Trio uses Swift 5 language mode; the Xcode targets should match Trio rather than introducing a
  Swift 6 migration in this change.
- ApexKit is a git submodule of Trio. Work happens on a new ApexKit branch and a new Trio branch;
  existing branches and worktrees are left alone.
- The ApexKit project is intended to be opened in `Trio.xcworkspace`, like DanaKit. The adapter and
  plugin targets need `LoopKit.framework` and `LoopKitUI.framework`, which come from the workspace.
  Opening `ApexKit.xcodeproj` alone can build and test the core, but not the adapter or plugin.

## Approaches considered

### Option 1 — layered Xcode project (chosen)

One `ApexKit.xcodeproj` contains:

- `ApexCore.framework`
- `ApexBluetooth.framework`
- `ApexKit.framework` (the current `TrioAdapter` sources and UI)
- `ApexKitPlugin.loopplugin`
- `ApexCoreTests.xctest`

Trio links and embeds `ApexCore`, `ApexBluetooth`, and `ApexKit`. `Package.swift` remains for the
core-only test path.

This preserves the existing module boundaries and the pure-Swift core while giving ApexKit the same
framework/plugin shape as DanaKit. The cost is more targets and three frameworks to embed.

### Option 2 — one `ApexKit.framework`

Put all 71 sources into one framework target, plus the plugin and tests. This is the closest literal
match to DanaKit's single framework.

It was rejected because it would collapse `ApexCore` and `ApexBluetooth`, require removing their
module imports, and effectively abandon the Swift package and Linux test path unless the source is
duplicated or made conditional. That is a much larger and riskier change for no user-visible gain.

### Option 3 — hybrid project

Keep `ApexCore` and `ApexBluetooth` as Swift package products and create an Xcode project only for
`ApexKit.framework` and the plugin.

This is the smallest change, but the project would not be self-contained, Trio would still carry
package products for the core, and the result would not match the DanaKit project structure. It was
rejected as a half-step.

## Chosen design

### Repository layout

```
ApexKit/
  ApexKit.xcodeproj/
  Package.swift                         # unchanged, secondary core path
  Sources/ApexCore/                     # ApexCore.framework
  Sources/ApexBluetooth/                # ApexBluetooth.framework
  TrioAdapter/                          # ApexKit.framework (sources + Assets.xcassets)
  ApexKitPlugin/
    ApexKitPlugin.swift
    Info.plist
  Tests/ApexCoreTests/                  # ApexCoreTests.xctest
  Docs/
  .github/workflows/test.yml            # core tests stay; project build check added
  .gitignore                            # stop ignoring *.xcodeproj; keep ignoring xcuserdata
```

`TrioAdapter` is not renamed. It is the adapter's role, and keeping the folder avoids a large
rename-only diff. The framework target is named `ApexKit`.

The `.gitignore` currently ignores every `*.xcodeproj/`, so `ApexKit.xcodeproj` would be invisible to
git until that rule is removed. User-specific Xcode data stays ignored (`xcuserdata/`,
`*.xcuserstate`).

### Target graph

```
ApexCore.framework
  sources: Sources/ApexCore

ApexBluetooth.framework
  sources: Sources/ApexBluetooth
  depends on: ApexCore, CoreBluetooth

ApexKit.framework
  sources: TrioAdapter
  resources: TrioAdapter/Assets.xcassets
  depends on: ApexCore, ApexBluetooth, LoopKit, LoopKitUI

ApexKitPlugin.loopplugin
  sources: ApexKitPlugin
  depends on: ApexKit, LoopKitUI
  embeds: ApexKit, ApexCore, ApexBluetooth

ApexCoreTests.xctest
  sources: Tests/ApexCoreTests
  resources: Tests/ApexCoreTests/Resources
  depends on: ApexCore
```

`ApexCore` and `ApexBluetooth` are dynamic frameworks. `ApexKit` links them; Trio and the plugin
embed them so they are present at runtime. `ApexKit` itself is a dynamic framework.

The plugin product is a framework target with `WRAPPER_EXTENSION = loopplugin`, mirroring
`DanaKitPlugin.loopplugin`. Its `Info.plist` carries:

- `com.loopkit.Loop.PumpManagerIdentifier` = `ApexTruCare`
- `com.loopkit.Loop.PumpManagerDisplayName` = `Apex TruCare III`
- `NSPrincipalClass` = `ApexKitPlugin.ApexKitPlugin`

The plugin class is a `PumpManagerUIPlugin` returning `ApexPumpManager.self` for `pumpManagerType`
and `nil` for `cgmManagerType`.

The plugin's acceptance is build and packaging, not runtime loading in Loop. Trio does not use
plugin loading, and testing against the Loop app would add a second host and LoopKit version to the
scope. The plugin is still a real `PumpManagerUIPlugin` target with the same shape as DanaKit's, so
runtime loading can be verified later without restructuring it.

### Localization

ApexKit's UI strings currently live in Trio's `Localizable.xcstrings`. They stay there for this
change. `Text("...")` and `String(localized:)` in `ApexKit.framework` resolve against the host app's
main bundle, so Trio's translations continue to work.

This means ApexKit is not yet self-contained for localization. Adding an ApexKit string catalog and
migrating the existing translations is a separate change, not part of the framework conversion. It
also avoids touching a file that currently has unrelated local changes.

### Build settings

- iOS deployment target: 17.6 for all Xcode targets.
- Swift language mode: 5.0, matching Trio.
- Framework targets: `DEFINES_MODULE = YES`, `SKIP_INSTALL = YES`, generated Info.plist.
- Plugin target: explicit `ApexKitPlugin/Info.plist`, `GENERATE_INFOPLIST_FILE = NO`,
  `SKIP_INSTALL = YES`, automatic code signing, iPhone/iOS Simulator platforms.
- `ApexKit` links `LoopKit.framework` and `LoopKitUI.framework` from `BUILT_PRODUCTS_DIR`, exactly
  as DanaKit does. The workspace supplies those products.
- `ApexKit` and the plugin use `@executable_path/Frameworks` and `@loader_path/Frameworks` runpaths.
- Bundle identifiers are project-owned (`com.apex.ApexKit`, `com.apex.ApexKitPlugin`,
  `com.apex.ApexCore`, `com.apex.ApexBluetooth`, `com.apex.ApexCoreTests`) unless an existing
  repository convention requires a different prefix. The exact prefix is a builder call.

Shared schemes:

- `ApexKit` — builds `ApexCore`, `ApexBluetooth`, `ApexKit`.
- `ApexKitPlugin` — builds the plugin.
- `ApexCoreTests` — runs the core test target.

The `ApexKit` and `ApexKitPlugin` schemes are usable from `Trio.xcworkspace`, not standalone, because
of the LoopKit dependencies.

### Public API boundary

The current adapter is compiled inside Trio, so almost everything is internal. Moving it into a
framework requires a deliberate boundary.

Public:

- `ApexPumpManager` class and its `DeviceManager`, `PumpManager`, and `PumpManagerUI` conformance
  requirements.
- `ApexPumpManager.pluginIdentifier`, `localizedTitle`, `onboardingSupportedBasalRates`,
  `currentReservoir`, `rawState`, `isOnboarded`, and `init?(rawState:)`.
- `ApexPumpManager.lastSync`, only because `PumpManager` requires it. It is not made public as a
  convenience for Trio.
- Nothing else in `TrioAdapter` unless a compiler requirement forces it.

Internal:

- `ApexManagerState`, `ApexManagerSettings`, the store, the Bluetooth link, the driver, `settings`,
  `forgetPump`, `startDriver`, and the UI implementation types.
- `ApexPumpScreen`, `ApexPairingView`, `ApexUICoordinator`, alerts, and rows.

The LoopKit compatibility extension currently in
`Trio/Sources/APS/Devices/ApexPumpManager+Compatibility.swift` moves into the `ApexKit` target. It
can then use the driver and `lastSync` internally. The `DoseEntry` compatibility initializer moves
with it. Trio's copy is deleted.

Trio tests that need internals use `@testable import ApexKit`. The `ApexKit` framework is built with
testability enabled in Debug, and the Trio test target links it. This is the baseline; no sixth
target is added up front.

If Xcode cannot import the framework testably from the hosted Trio test target, the fallback is to
add an `ApexKitTests` target to `ApexKit.xcodeproj` and move `ApexReservoirTests` there. That target
would depend on `ApexKit` and `ApexCore`; it can only run from `Trio.xcworkspace` because of LoopKit,
and it is not part of ApexKit's standalone CI. The five reservoir tests are not dropped either way.
The driver and settings stay internal.

### Trio integration

In `Trio.xcworkspace`:

- Add `ApexKit/ApexKit.xcodeproj`.

In `Trio.xcodeproj`:

- Remove `XCLocalSwiftPackageReference "ApexKit"`, the `ApexCore`/`ApexBluetooth` package product
  dependencies, and their framework build files.
- Remove the `ApexKit/TrioAdapter` `PBXFileSystemSynchronizedRootGroup` and its membership in the
  Trio target.
- Add `ApexCore.framework`, `ApexBluetooth.framework`, and `ApexKit.framework` as
  `BUILT_PRODUCTS_DIR` file references.
- Link all three in the Trio target and embed all three in the Trio `Embed Frameworks` phase.
- Do not link or embed `ApexKitPlugin` in Trio. DanaKitPlugin is not linked by Trio either; the
  plugin target exists for module completeness and Loop compatibility.
- Add `import ApexKit` to `DeviceCatalog.swift`, `DeviceDataManager.swift`, and the Trio tests that
  name Apex types.
- Add `ApexCore.framework` and `ApexKit.framework` to the `TrioTests` framework phase so
  `ApexReservoirTests` can import `ApexCore` and `@testable import ApexKit`.
- Delete `Trio/Sources/APS/Devices/ApexPumpManager+Compatibility.swift`.

The workspace project and product references mirror DanaKit. Xcode's workspace implicit
dependencies should build ApexKit when Trio builds. A clean build must prove this; if it does not,
add the ApexKit targets to the Trio scheme's build action or add explicit target dependencies. That
is a verification fallback, not the first choice.

### Tests and CI

The existing core tests remain in `Tests/ApexCoreTests` and continue to run with `swift test` on
Linux and macOS.

The same tests are also an Xcode unit-test target. The only source adjustment is resource lookup in
`StatisticsTests`: use `Bundle.module` under `#if SWIFT_PACKAGE`, and `Bundle(for:)` in the Xcode
target. The `Resources` folder is added to the Xcode test target as a folder reference so the
`Resources/statistics` subdirectory remains valid.

ApexKit CI keeps the Linux and macOS `swift test` jobs. It adds a macOS `xcodebuild` job that builds
`ApexCore` and runs `ApexCoreTests` from `ApexKit.xcodeproj`; the adapter and plugin are not built in
ApexKit's standalone CI because LoopKit is not present there. Their build is verified from
`Trio.xcworkspace`.

Acceptance tests:

- `swift test` in ApexKit: 453/453.
- `xcodebuild` core test scheme in ApexKit: all tests pass.
- `xcodebuild` `ApexKit` and `ApexKitPlugin` schemes from `Trio.xcworkspace`: both build.
- `xcodebuild` Trio scheme from `Trio.xcworkspace`: app builds and embeds the three Apex frameworks.
- Trio's Apex reservoir and device-catalog tests pass.
- Simulator/device smoke test: Apex pump settings open, the connection header still shows the
  connection state, and the home reservoir still appears. No UI code is intended to change, so this
  is a regression check rather than a new feature test.

### Migration and rollback

The work is split into two commits/repositories:

1. ApexKit: add the project, plugin, public boundary, compatibility move, tests, and CI.
2. Trio: add the workspace project, switch to frameworks, remove the old package/source group, and
   update imports.

The ApexKit branch starts from the current pump-settings branch (`961d39d`). The Trio branch starts
from the current `trio-apex-syai` branch and updates the ApexKit submodule pointer after the ApexKit
commit exists.

The ApexKit branch must be pushed to `1paulpo1/apex-trio-kit` before the Trio submodule pointer is
committed. Trio pins the exact commit; no merge to ApexKit `main` is required for Trio to build, and
`.gitmodules` keeps its existing `branch = main` setting. A clean Trio clone must be able to fetch
the pinned commit, so a local-only ApexKit commit is not an acceptable handoff.

Rollback is a normal branch/submodule-pointer rollback: the old package reference and
`ApexKit/TrioAdapter` group are recoverable from git. No data format, pump protocol, or user settings
change in this work.

## Risks and mitigations

- **Public API audit expands.** `PumpManager` and `PumpManagerUI` have many requirements. Mitigation:
  expose only protocol requirements; keep helpers internal; let the compiler drive the list.
- **Testable import fails from TrioTests.** Mitigation: link the framework into `TrioTests` and build
  Debug with testability; fallback is adding the workspace-only `ApexKitTests` target described above
  and moving the reservoir test there.
- **Workspace does not build ApexKit implicitly.** Mitigation: verify a clean Trio build; fallback is
  explicit scheme entries or target dependencies.
- **Dynamic framework not embedded.** Mitigation: embed `ApexCore`, `ApexBluetooth`, and `ApexKit` in
  Trio and the plugin; verify the app launches, not just links.
- **Resource path differs between SwiftPM and Xcode.** Mitigation: the conditional `Bundle` lookup
  and a folder reference in the test target.
- **Package and Xcode project drift.** Mitigation: both compile the same source folders; no copied
  source. CI runs both paths.
- **Standalone ApexKit project cannot build the adapter.** Mitigation: documented and expected; use
  the Trio workspace for framework/plugin builds, as with DanaKit.

## What is left to the builder

- Generate the `.xcodeproj` (Xcode UI or a checked-in generator) and choose stable object IDs.
- Choose the final bundle-identifier prefix and scheme names.
- Produce the exact public-member list from compiler errors, without widening beyond protocol
  requirements.
- Choose the simulator destination used by the new CI job from the images available on the runner.
- Verify the plugin's embed phase contains `ApexKit`, `ApexCore`, and `ApexBluetooth`.
- Decide whether Trio needs explicit ApexKit build entries in its scheme after a clean-build check.
- Keep the existing dirty Trio submodules and local scheme/localization changes untouched.

## Approval

The approach was chosen in conversation: layered Xcode project with `ApexCore`, `ApexBluetooth`,
`ApexKit`, `ApexKitPlugin`, and `ApexCoreTests`, integrated into Trio as frameworks. Implementation
starts only after this document is approved.
