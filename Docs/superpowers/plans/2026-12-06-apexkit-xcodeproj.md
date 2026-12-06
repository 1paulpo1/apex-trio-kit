# ApexKit Xcode Framework and Plugin Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use `superpowers:subagent-driven-development` (recommended) or `superpowers:executing-plans` to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking. The project-shell task (Task 2) is a human handoff and must be completed before the agent starts Task 3.

**Goal:** Turn ApexKit into a checked-in Xcode project with `ApexCore.framework`, `ApexBluetooth.framework`, `ApexKit.framework`, `ApexKitPlugin.loopplugin`, and `ApexCoreTests`; integrate the three frameworks into Trio while preserving the approved pump settings UI and reservoir feature.

**Architecture:** The existing `ApexCore` and `ApexBluetooth` module boundaries stay intact. `TrioAdapter` becomes the `ApexKit.framework` target. `ApexKitPlugin` is a build-only LoopKit plugin wrapper. Trio links and embeds `ApexCore`, `ApexBluetooth`, and `ApexKit`; Trio does not link the plugin. `Package.swift` remains the secondary core build/test path.

**Tech Stack:** Xcode 27.1, Swift 5.0, iOS 17.6 deployment target, SwiftPM, LoopKit/LoopKitUI, Trio workspace, Ruby `xcodeproj` gem 1.27.0 for project edits.

**Spec:** `Docs/superpowers/specs/2026-12-06-apexkit-xcodeproj-design.md`

---

## Global Constraints

- Do not create or rewrite the Xcode project with XcodeGen. The user creates `ApexKit.xcodeproj` manually in Xcode; the agent configures and verifies it.
- Keep `Package.swift` and the existing `swift test` path. ApexKit standalone CI builds and tests the core only; adapter/plugin builds are verified from `Trio.xcworkspace`.
- Use iOS 17.6 and Swift 5.0 for the Xcode targets. Do not raise the deployment target.
- `ApexPumpManager` and protocol-required members become public. `driver`, `settings`, `store`, and UI implementation types stay internal.
- Move the LoopKit compatibility code from Trio into ApexKit. Delete Trio's copy after the move.
- Localization stays in Trio's `Localizable.xcstrings` for this change. Do not migrate strings into ApexKit.
- `ApexKitPlugin` is build-only. Runtime plugin loading in the Loop app is out of scope.
- Do not merge ApexKit into `main`. Push the ApexKit feature branch before Trio pins its exact commit.
- Do not overwrite or stage unrelated dirty work in Trio: the Trio scheme, `Localizable.xcstrings`, `G7SensorKit`, `LibreLoop`, `LibreTransmitter`, or `LoopKit`.
- Do not run `git submodule update` in Trio after changing the ApexKit pointer; it would reset the pointer.
- `Docs/` is ignored by the ApexKit repository's local exclude file. Use `git add -f` for the design and plan documents.
- The ApexKit project shell must be committed in `ApexKit.xcodeproj`; `xcuserdata` stays untracked.

## Review Focus

These are the five most likely ways this change breaks in normal use. Each one has an explicit check in the tasks below.

1. A clean Trio checkout cannot fetch the ApexKit commit pinned by the gitlink. **Test:** Task 8 shallow Trio clone plus `git submodule update --init ApexKit`.
2. Trio launches with `ApexCore`, `ApexBluetooth`, and `ApexKit` missing from the app bundle. **Test:** Task 7 embedded-framework inspection and simulator smoke test.
3. Trio no longer compiles because an `ApexPumpManager` protocol witness is not public. **Test:** Task 4 `ApexKit` build, then Task 7 Trio build.
4. Core tests cannot find `Tests/ApexCoreTests/Resources/statistics` in the Xcode test bundle. **Test:** Task 6 Xcode test run, plus `swift test`.
5. `TrioTests` loses access to the internal reservoir initializer/settings after the source move. **Test:** Task 7 `ApexReservoirTests` via `@testable import ApexKit`.

## Current Baseline

- ApexKit base commit: `961d39d` on `feat/pump-settings-ui`.
- Existing ApexKit feature worktree: `/Users/paul/.apex-worktrees/2026-12-05-pump-settings-ui/`; do not reuse it.
- Trio branch: `trio-apex-syai` at `46774d264`; pushed.
- `swift test` baseline: 453 tests pass.
- Xcode target deployment: iOS 17.6, Swift 5.0.
- Available simulator for local checks: `iPhone 16 Pro` (iOS 18.6) and `iPhone 17 Pro` (iOS 26.5).
- `xcodeproj` gem 1.27.0 is installed and opens Trio's objectVersion 70 project. It also declares objectVersion 77 support for the new ApexKit project.

## File Map

```text
ApexKit/
  ApexKit.xcodeproj/                         # user-created, checked in
    project.pbxproj
    xcshareddata/xcschemes/
  ApexKitPlugin/
    ApexKitPlugin.swift                      # new
    Info.plist                               # new
  TrioAdapter/
    ApexPumpManager.swift                    # public surface
    ApexPumpManager+Commands.swift           # public protocol witnesses
    ApexPumpManager+UI.swift                 # public protocol witnesses
    ApexPumpManager+Compatibility.swift      # new, moved from Trio
    Assets.xcassets                          # remains ApexKit framework resource
  Tests/ApexCoreTests/
    Statistics/StatisticsTests.swift         # SwiftPM/Xcode bundle lookup
  Package.swift                              # unchanged
  .gitignore                                 # stop ignoring ApexKit.xcodeproj
  .github/workflows/test.yml                 # add macOS xcodebuild core job
  README.md                                  # framework/plugin build notes

Trio/
  Trio.xcworkspace/contents.xcworkspacedata  # add ApexKit project
  Trio.xcodeproj/project.pbxproj             # remove local package; add frameworks
  Trio/Sources/APS/Devices/ApexPumpManager+Compatibility.swift  # delete
  Trio/Sources/APS/Devices/DeviceCatalog.swift                 # import ApexKit
  Trio/Sources/APS/DeviceDataManager.swift                     # import ApexKit
  TrioTests/ApexReservoirTests.swift                            # @testable import ApexKit
  TrioTests/DeviceCatalogTests.swift                            # import ApexKit
```

---

## Task 1: Create the Isolated ApexKit Worktree and Commit the Documents

**Owner:** Agent.

**Files:**
- Create: `/Users/paul/.apex-worktrees/2026-12-06-apexkit-xcodeproj/`
- Copy: `Docs/superpowers/specs/2026-12-06-apexkit-xcodeproj-design.md`
- Copy: `Docs/superpowers/plans/2026-12-06-apexkit-xcodeproj.md`

- [ ] **Step 1: Create the worktree from the approved UI commit.**

```bash
git -C /Users/paul/Trio/ApexKit worktree add \
  -b feat/apexkit-xcodeproj \
  /Users/paul/.apex-worktrees/2026-12-06-apexkit-xcodeproj \
  961d39d
```

- [ ] **Step 2: Copy the approved design and this plan into the worktree.**

```bash
export APEX=/Users/paul/.apex-worktrees/2026-12-06-apexkit-xcodeproj
mkdir -p "$APEX/Docs/superpowers/specs" "$APEX/Docs/superpowers/plans"
cp /Users/paul/Trio/ApexKit/Docs/superpowers/specs/2026-12-06-apexkit-xcodeproj-design.md \
  "$APEX/Docs/superpowers/specs/"
cp /Users/paul/Trio/ApexKit/Docs/superpowers/plans/2026-12-06-apexkit-xcodeproj.md \
  "$APEX/Docs/superpowers/plans/"
```

- [ ] **Step 3: Force-add the ignored docs and commit.**

```bash
git -C "$APEX" add -f \
  Docs/superpowers/specs/2026-12-06-apexkit-xcodeproj-design.md \
  Docs/superpowers/plans/2026-12-06-apexkit-xcodeproj.md
git -C "$APEX" commit -m "docs: add ApexKit Xcode project design and plan"
```

- [ ] **Step 4: Verify the worktree is clean and on the right branch.**

```bash
git -C "$APEX" status --short --branch
git -C "$APEX" log -1 --oneline
```

Expected: branch `feat/apexkit-xcodeproj`, clean worktree, commit containing both documents.

Do not use the existing `/Users/paul/.apex-worktrees/2026-12-05-pump-settings-ui/` worktree for this work. It holds the approved UI branch and must remain untouched.

---

## Task 2: Create the Xcode Project Shell

**Owner:** Human (Paul). The agent waits for confirmation, then verifies the shell.

**Files:**
- Create: `ApexKit/ApexKit.xcodeproj/`
- Create: empty `ApexKit/ApexKitPlugin/` folder
- Add source folders to the targets

**Target table:**

| Target | Product | Type | Sources | Product name |
|---|---|---|---|---|
| `ApexCore` | `ApexCore.framework` | iOS Framework | `Sources/ApexCore` | `ApexCore` |
| `ApexBluetooth` | `ApexBluetooth.framework` | iOS Framework | `Sources/ApexBluetooth` | `ApexBluetooth` |
| `ApexKit` | `ApexKit.framework` | iOS Framework | `TrioAdapter` | `ApexKit` |
| `ApexKitPlugin` | `ApexKitPlugin.loopplugin` | iOS Framework | `ApexKitPlugin` | `ApexKitPlugin` |
| `ApexCoreTests` | `ApexCoreTests.xctest` | iOS Unit Testing Bundle | `Tests/ApexCoreTests` | `ApexCoreTests` |

- [ ] **Step 1: Create the project in the worktree.**

In Xcode 27.1: **File → New → Project → iOS → Framework**. Use:

- Product Name: `ApexKit`
- Team: none or your local team
- Organization Identifier: `com.apex`
- Language: Swift
- Testing System: XCTest
- Location: `/Users/paul/.apex-worktrees/2026-12-06-apexkit-xcodeproj`

This creates `ApexKit.xcodeproj` and the `ApexKit` framework target.

- [ ] **Step 2: Delete Xcode's generated boilerplate.**

Delete the generated `ApexKit` source folder/group and any generated test files. Keep `ApexKit.xcodeproj`. The `ApexKit` target's real source folder is `TrioAdapter`.

- [ ] **Step 3: Add the other four targets.**

Use **File → New → Target**:

- `ApexCore` — iOS Framework
- `ApexBluetooth` — iOS Framework
- `ApexKitPlugin` — iOS Framework
- `ApexCoreTests` — iOS Unit Testing Bundle. When Xcode asks for the target to be tested, choose **None**; this is a standalone core test bundle, not a Trio-hosted test.

Set each target's **Product Name** to the exact name in the target table.

- [ ] **Step 4: Add source folders to the targets.**

Use **File → Add Files to “ApexKit”…** and add these as groups (not folder references), with target membership set as shown:

- `TrioAdapter` → `ApexKit`
- `Sources/ApexCore` → `ApexCore`
- `Sources/ApexBluetooth` → `ApexBluetooth`
- `Tests/ApexCoreTests` → `ApexCoreTests`
- Create an empty `ApexKitPlugin` folder and add it to the `ApexKitPlugin` target.

Important for the tests: also add `Tests/ApexCoreTests/Resources` to the `ApexCoreTests` target as a **folder reference** (blue folder). The test code expects the copied directory structure `Resources/statistics/...`; a normal group would flatten or omit the subdirectory.

- [ ] **Step 5: Set the basic deployment settings.**

For every target, set:

- `IPHONEOS_DEPLOYMENT_TARGET = 17.6`
- `SWIFT_VERSION = 5.0`
- Supported platform: iOS

Do not configure LoopKit links, embed phases, plugin `Info.plist`, or the test resource phase; the agent handles those in Task 3.

- [ ] **Step 6: Share the schemes.**

In **Product → Scheme → Manage Schemes**, ensure these schemes exist and are **Shared**:

- `ApexCore`
- `ApexKit`
- `ApexKitPlugin`
- `ApexCoreTests`

For `ApexCoreTests`, edit the scheme's **Test** action and confirm `ApexCoreTests` is listed. For `ApexKit`, confirm the Build action contains only `ApexCore`, `ApexBluetooth`, and `ApexKit`; the plugin has its own scheme.

- [ ] **Step 7: Verify the shell before handing off.**

```bash
export APEX=/Users/paul/.apex-worktrees/2026-12-06-apexkit-xcodeproj
xcodebuild -list -project "$APEX/ApexKit.xcodeproj"
```

Expected targets: `ApexCore`, `ApexBluetooth`, `ApexKit`, `ApexKitPlugin`, `ApexCoreTests`. Expected shared schemes include `ApexCore`, `ApexKit`, `ApexKitPlugin`, `ApexCoreTests`.

Tell the agent: “Project shell ready.” Do not add the project to Trio's workspace and do not commit; the agent does both.

---

## Task 3: Configure the ApexKit Project and Workspace

**Owner:** Agent.

**Files:**
- Modify: `ApexKit.xcodeproj/project.pbxproj`
- Modify: `Trio/Trio.xcworkspace/contents.xcworkspacedata`
- Modify: `ApexKit/.gitignore`

**Interfaces:**
- Produces framework products `ApexCore.framework`, `ApexBluetooth.framework`, `ApexKit.framework`.
- Produces shared scheme `ApexKit` that builds all three frameworks.
- The project is buildable before the public API changes; the current adapter is still internal.

- [ ] **Step 1: Add the ApexKit project to Trio's workspace.**

Insert this `FileRef` in `/Users/paul/Trio/Trio.xcworkspace/contents.xcworkspacedata`, next to the other project refs:

```xml
   <FileRef
      location = "group:ApexKit/ApexKit.xcodeproj">
   </FileRef>
```

- [ ] **Step 2: Configure target dependencies and links.**

Use Xcode or the `xcodeproj` gem to set:

| Target | Dependencies | Link | Embed |
|---|---|---|---|
| `ApexCore` | none | none | none |
| `ApexBluetooth` | `ApexCore` | `ApexCore.framework`, `CoreBluetooth.framework` | none |
| `ApexKit` | `ApexCore`, `ApexBluetooth` | `ApexCore.framework`, `ApexBluetooth.framework`, `LoopKit.framework`, `LoopKitUI.framework` | none |
| `ApexKitPlugin` | `ApexKit` | `ApexKit.framework`, `LoopKitUI.framework` | `ApexKit.framework`, `ApexCore.framework`, `ApexBluetooth.framework` |
| `ApexCoreTests` | `ApexCore` | `ApexCore.framework` | none |

Use `BUILT_PRODUCTS_DIR` file references for `LoopKit.framework` and `LoopKitUI.framework`; do not add `LoopKit.xcodeproj` as a subproject of ApexKit. Trio's workspace already includes `LoopKit/LoopKit.xcodeproj`.

- [ ] **Step 3: Set framework and test build settings.**

For `ApexCore`, `ApexBluetooth`, `ApexKit`, and `ApexKitPlugin`:

```text
IPHONEOS_DEPLOYMENT_TARGET = 17.6
SWIFT_VERSION = 5.0
DEFINES_MODULE = YES
SKIP_INSTALL = YES
CODE_SIGN_STYLE = Automatic
SUPPORTED_PLATFORMS = iphoneos iphonesimulator
TARGETED_DEVICE_FAMILY = 1
LD_RUNPATH_SEARCH_PATHS = $(inherited) @executable_path/Frameworks @loader_path/Frameworks
```

Set the bundle identifiers explicitly:

```text
ApexCore:       com.apex.ApexCore
ApexBluetooth:  com.apex.ApexBluetooth
ApexKit:        com.apex.ApexKit
ApexKitPlugin:  com.apex.ApexKitPlugin
ApexCoreTests:  com.apex.ApexCoreTests
```

For `ApexKitPlugin` also set:

```text
PRODUCT_NAME = ApexKitPlugin
WRAPPER_EXTENSION = loopplugin
GENERATE_INFOPLIST_FILE = NO
INFOPLIST_FILE = ApexKitPlugin/Info.plist
MARKETING_VERSION = 1.0
CURRENT_PROJECT_VERSION = 1
```

For `ApexCoreTests`:

```text
IPHONEOS_DEPLOYMENT_TARGET = 17.6
SWIFT_VERSION = 5.0
GENERATE_INFOPLIST_FILE = YES
PRODUCT_BUNDLE_IDENTIFIER = com.apex.ApexCoreTests
LD_RUNPATH_SEARCH_PATHS = $(inherited) @executable_path/Frameworks @loader_path/Frameworks
```

Leave `TEST_HOST` and `BUNDLE_LOADER` unset. The core tests are a standalone unit-test bundle.

- [ ] **Step 4: Add the ApexKit resources.**

Ensure `TrioAdapter/Assets.xcassets` is in the `ApexKit` target's **Copy Bundle Resources** phase. The `apex-pump` image must live inside `ApexKit.framework`, because `ApexPumpManager+UI.swift` looks it up with `Bundle(for: ApexPumpManager.self)`.

Ensure `Tests/ApexCoreTests/Resources` is a folder reference in the `ApexCoreTests` target's resources. The expected path inside the test bundle is `Resources/statistics/*.txt`.

- [ ] **Step 5: Stop ignoring the checked-in project.**

Edit `ApexKit/.gitignore`:

```diff
-.build/
-.swiftpm/
-*.xcodeproj/
-DerivedData/
-.DS_Store
+.build/
+.swiftpm/
+DerivedData/
+.DS_Store
+*.xcodeproj/xcuserdata/
+*.xcworkspace/xcuserdata/
+*.xcuserstate
```

Keep the existing `docs/superpowers/...` ignore lines.

- [ ] **Step 6: Build the three framework targets from Trio's workspace.**

```bash
export APEX=/Users/paul/.apex-worktrees/2026-12-06-apexkit-xcodeproj
export TRIO=/Users/paul/Trio
xcodebuild \
  -workspace "$TRIO/Trio.xcworkspace" \
  -scheme ApexKit \
  -destination 'generic/platform=iOS Simulator' \
  build
```

Expected: `ApexCore`, `ApexBluetooth`, and `ApexKit` build. The plugin target is not built yet; it has no source or `Info.plist` until Task 5. If the build fails only because the plugin target is in the scheme, remove the plugin target from the `ApexKit` scheme's Build action; the plugin has its own scheme.

- [ ] **Step 7: Commit the project and ignore change.**

```bash
git -C "$APEX" add ApexKit.xcodeproj .gitignore
git -C "$APEX" commit -m "build: add ApexKit framework project"
```

Do not commit the Trio workspace change yet; it belongs with the Trio integration commit in Task 8.

---

## Task 4: Make the ApexKit Public Surface and Move Compatibility Code

**Owner:** Agent.

**Files:**
- Create: `TrioAdapter/ApexPumpManager+Compatibility.swift`
- Modify: `TrioAdapter/ApexPumpManager.swift`
- Modify: `TrioAdapter/ApexPumpManager+Commands.swift`
- Modify: `TrioAdapter/ApexPumpManager+UI.swift`

**Interfaces:**
- `ApexPumpManager` is a public `DeviceManager` and `PumpManagerUI`.
- Public members are exactly the protocol witnesses plus `currentReservoir`; `currentReservoir` is the only non-protocol Trio-facing addition.
- `driver`, `settings`, `store`, `rows`, `link`, `pumpDelegate`, `statusObservers`, `BolusPhase`, and all UI implementation types remain internal.
- The compatibility file is the only home for the `decisionId` overloads, `inSignalLoss`, `isInoperable`, and the `DoseEntry` compatibility initializer.

- [ ] **Step 1: Add the compatibility file in ApexKit.**

Create `TrioAdapter/ApexPumpManager+Compatibility.swift` with the contents of Trio's current `ApexPumpManager+Compatibility.swift`, with these access changes:

```swift
import Foundation
import LoopKit

extension ApexPumpManager {
    public var inSignalLoss: Bool {
        guard let lastSync else { return false }
        return Date().timeIntervalSince(lastSync) > 12 * 60
    }

    public var isInoperable: Bool {
        driver.pumpState.unsupported
    }

    public func enactBolus(
        decisionId _: UUID?,
        units: Double,
        activationType: BolusActivationType,
        completion: @escaping (PumpManagerError?) -> Void
    ) {
        enactBolus(units: units, activationType: activationType, completion: completion)
    }

    public func enactTempBasal(
        decisionId _: UUID?,
        unitsPerHour: Double,
        for duration: TimeInterval,
        completion: @escaping (PumpManagerError?) -> Void
    ) {
        enactTempBasal(unitsPerHour: unitsPerHour, for: duration, completion: completion)
    }
}

extension DoseEntry {
    init(
        type: DoseType,
        startDate: Date,
        endDate: Date? = nil,
        value: Double,
        unit: DoseUnit,
        deliveredUnits: Double? = nil,
        description: String? = nil,
        syncIdentifier: String? = nil,
        scheduledBasalRate: LoopQuantity? = nil,
        insulinType: InsulinType? = nil,
        automatic: Bool? = nil,
        manuallyEntered: Bool = false,
        isMutable: Bool = false,
        wasProgrammedByPumpUI: Bool = false
    ) {
        self.init(
            type: type,
            startDate: startDate,
            endDate: endDate,
            value: value,
            unit: unit,
            decisionId: nil,
            deliveredUnits: deliveredUnits,
            description: description,
            syncIdentifier: syncIdentifier,
            scheduledBasalRate: scheduledBasalRate,
            insulinType: insulinType,
            automatic: automatic,
            manuallyEntered: manuallyEntered,
            isMutable: isMutable,
            wasProgrammedByPumpUI: wasProgrammedByPumpUI
        )
    }
}
```

The `DoseEntry` initializer stays internal. Do not add a public `decisionId` initializer.

- [ ] **Step 2: Make the manager class and its direct protocol members public.**

In `TrioAdapter/ApexPumpManager.swift`:

```swift
public final class ApexPumpManager: DeviceManager {
    public static let pluginIdentifier = "ApexTruCare"
    public var pluginIdentifier: String { Self.pluginIdentifier }
    public let localizedTitle = "Apex TruCare III"

    public convenience init?(rawState: RawStateValue) { ... }
    public var rawState: RawStateValue { ... }
    public var isOnboarded: Bool { ... }
    public var debugDescription: String { ... }
    public var currentReservoir: Decimal? { ... }
    public var lastSync: Date? { ... }
    public var status: PumpManagerStatus { ... }
    public func acknowledgeAlert(alertIdentifier: LoopKit.Alert.AlertIdentifier) async throws { ... }
    public func getSoundBaseURL() -> URL? { nil }
    public func getSounds() -> [LoopKit.Alert.Sound] { [] }
}
```

Keep `init(state:)`, `settings`, `driver`, `store`, `link`, `rows`, `pumpDelegate`, `statusObservers`, `BolusPhase`, `lock`, `bolusPhase`, `bolusStarted`, `bolusProgress`, `mustProvideBLEHeartbeat`, `startDriver()`, `forgetPump()`, `notifyDelegateOfDeactivation(completion:)`, `delegateWasSet()`, `refreshStatus()`, `look()`, `ready`, and `insulinType` internal.

- [ ] **Step 3: Make the `PumpManager` witnesses public.**

In `TrioAdapter/ApexPumpManager+Commands.swift`, mark these existing declarations `public`; do not change their bodies:

- `static var onboardingMaximumBasalScheduleEntryCount`
- `static var onboardingSupportedBasalRates`
- `static var onboardingSupportedBolusVolumes`
- `static var onboardingSupportedMaximumBolusVolumes`
- `var supportedBasalRates`
- `var supportedBolusVolumes`
- `var supportedMaximumBolusVolumes`
- `var maximumBasalScheduleEntryCount`
- `var minimumBasalScheduleEntryDuration`
- `var pumpRecordsBasalProfileStartEvents`
- `var pumpReservoirCapacity`
- `func roundToSupportedBolusVolume(units:)`
- `func roundToSupportedBasalRate(unitsPerHour:)`
- `var delegateQueue`
- `var pumpManagerDelegate`
- `func addStatusObserver(_:queue:)`
- `func removeStatusObserver(_:)`
- `func ensureCurrentPumpData(completion:)`
- `func setMustProvideBLEHeartbeat(_:)`
- `func estimatedDuration(toBolus:)`
- `func createBolusProgressReporter(reportingOn:)`
- `func cancelBolus(completion:)`
- `func suspendDelivery(completion:)`
- `func resumeDelivery(completion:)`
- `func syncBasalRateSchedule(items:completion:)`
- `func syncDeliveryLimits(limits:completion:)`

Leave `enactBolus(units:activationType:completion:)`, `enactTempBasal(unitsPerHour:for:completion:)`, `bolusAccepted()`, `progress(_:of:)`, `bolusEnded(_:)`, `tempBasalAnswered(_:_:)`, `closedForInsulin()`, `deliveryError(_:)`, and `error(_:otherwise:)` internal or private. The public `decisionId` overloads live in the compatibility file.

- [ ] **Step 4: Make the `PumpManagerUI` witnesses public.**

In `TrioAdapter/ApexPumpManager+UI.swift`, mark these declarations `public`; do not change their bodies:

- `static func setupViewController(initialSettings:bluetoothProvider:colorPalette:allowDebugFeatures:prefersToSkipUserInteraction:allowedInsulinTypes:)`
- `func settingsViewController(bluetoothProvider:colorPalette:allowDebugFeatures:allowedInsulinTypes:)`
- `func deliveryUncertaintyRecoveryViewController(colorPalette:allowDebugFeatures:)`
- `func hudProvider(bluetoothProvider:colorPalette:allowedInsulinTypes:)`
- `static func createHUDView(rawValue:)`
- `static var onboardingImage`
- `var smallImage`
- `var pumpStatusHighlight`
- `var pumpLifecycleProgress`
- `var pumpStatusBadge`

Keep `pumpImage`, `signalLossSeconds`, `pair(address:serial:password:insulin:done:)`, and `ApexUICoordinator` internal/private. `ApexUICoordinator` stays internal because it is only returned through protocol-typed public methods.

- [ ] **Step 5: Build ApexKit and resolve only access-level errors.**

```bash
export APEX=/Users/paul/.apex-worktrees/2026-12-06-apexkit-xcodeproj
export TRIO=/Users/paul/Trio
xcodebuild \
  -workspace "$TRIO/Trio.xcworkspace" \
  -scheme ApexKit \
  -destination 'generic/platform=iOS Simulator' \
  build
```

Expected: build succeeds. If the compiler reports a protocol witness not public, add `public` to that witness only. Do not make helper methods public to silence a warning.

- [ ] **Step 6: Commit the public surface and compatibility move.**

```bash
git -C "$APEX" add \
  TrioAdapter/ApexPumpManager.swift \
  TrioAdapter/ApexPumpManager+Commands.swift \
  TrioAdapter/ApexPumpManager+UI.swift \
  TrioAdapter/ApexPumpManager+Compatibility.swift
git -C "$APEX" commit -m "feat: expose ApexPumpManager as a framework API"
```

---

## Task 5: Add the ApexKitPlugin Target Product

**Owner:** Agent.

**Files:**
- Create: `ApexKitPlugin/ApexKitPlugin.swift`
- Create: `ApexKitPlugin/Info.plist`
- Modify: `ApexKit.xcodeproj/project.pbxproj`

**Interfaces:**
- Produces `ApexKitPlugin.loopplugin` with principal class `ApexKitPlugin.ApexKitPlugin`.
- The plugin exposes `ApexPumpManager.self` as its `PumpManagerUI` type and no CGM manager.
- The plugin embeds `ApexKit.framework`, `ApexCore.framework`, and `ApexBluetooth.framework`.

- [ ] **Step 1: Write the plugin class.**

Create `ApexKitPlugin/ApexKitPlugin.swift`:

```swift
import ApexKit
import Foundation
import LoopKitUI

public final class ApexKitPlugin: NSObject, PumpManagerUIPlugin {
    public var pumpManagerType: PumpManagerUI.Type? { ApexPumpManager.self }
    public var cgmManagerType: CGMManagerUI.Type? { nil }

    public override init() {
        super.init()
    }
}
```

- [ ] **Step 2: Write the plugin `Info.plist`.**

Create `ApexKitPlugin/Info.plist`:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>$(DEVELOPMENT_LANGUAGE)</string>
	<key>CFBundleExecutable</key>
	<string>$(EXECUTABLE_NAME)</string>
	<key>CFBundleIdentifier</key>
	<string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>$(PRODUCT_NAME)</string>
	<key>CFBundlePackageType</key>
	<string>$(PRODUCT_BUNDLE_PACKAGE_TYPE)</string>
	<key>CFBundleShortVersionString</key>
	<string>$(MARKETING_VERSION)</string>
	<key>CFBundleVersion</key>
	<string>$(CURRENT_PROJECT_VERSION)</string>
	<key>com.loopkit.Loop.PumpManagerDisplayName</key>
	<string>Apex TruCare III</string>
	<key>com.loopkit.Loop.PumpManagerIdentifier</key>
	<string>ApexTruCare</string>
	<key>NSHumanReadableCopyright</key>
	<string>Copyright © 2026 ApexKit contributors. All rights reserved.</string>
	<key>NSPrincipalClass</key>
	<string>ApexKitPlugin.ApexKitPlugin</string>
</dict>
</plist>
```

- [ ] **Step 3: Add the source and `Info.plist` to the plugin target.**

In Xcode, add `ApexKitPlugin/ApexKitPlugin.swift` to the `ApexKitPlugin` target's **Compile Sources** phase and `ApexKitPlugin/Info.plist` to the project. Confirm the target's build settings from Task 3:

```text
WRAPPER_EXTENSION = loopplugin
GENERATE_INFOPLIST_FILE = NO
INFOPLIST_FILE = ApexKitPlugin/Info.plist
PRODUCT_NAME = ApexKitPlugin
SKIP_INSTALL = YES
```

Ensure the plugin target's **Embed Frameworks** phase contains `ApexKit.framework`, `ApexCore.framework`, and `ApexBluetooth.framework`, all with **Code Sign On Copy**.

- [ ] **Step 4: Lint the plist and build the plugin from the workspace.**

```bash
export APEX=/Users/paul/.apex-worktrees/2026-12-06-apexkit-xcodeproj
export TRIO=/Users/paul/Trio
plutil -lint "$APEX/ApexKitPlugin/Info.plist"
xcodebuild \
  -workspace "$TRIO/Trio.xcworkspace" \
  -scheme ApexKitPlugin \
  -destination 'generic/platform=iOS Simulator' \
  build
```

Expected: `plutil` says `OK`; the plugin builds. If the build fails because the plugin scheme cannot find `ApexKit`, build the `ApexKit` scheme first, then rerun.

- [ ] **Step 5: Verify the product metadata and embedded frameworks.**

```bash
PRODUCT=$(find ~/Library/Developer/Xcode/DerivedData \
  -path '*ApexKitPlugin.loopplugin/Info.plist' -print -quit)
test -n "$PRODUCT"
plutil -p "$PRODUCT"
PLUGIN_DIR=$(dirname "$PRODUCT")
test -f "$PLUGIN_DIR/Frameworks/ApexKit.framework/ApexKit"
test -f "$PLUGIN_DIR/Frameworks/ApexCore.framework/ApexCore"
test -f "$PLUGIN_DIR/Frameworks/ApexBluetooth.framework/ApexBluetooth"
```

Expected: `NSPrincipalClass` is `ApexKitPlugin.ApexKitPlugin`; `com.loopkit.Loop.PumpManagerIdentifier` is `ApexTruCare`; all three embedded framework binaries exist.

- [ ] **Step 6: Commit the plugin.**

```bash
git -C "$APEX" add ApexKitPlugin ApexKit.xcodeproj
git -C "$APEX" commit -m "feat: add ApexKit plugin bundle"
```

---

## Task 6: Core Tests in Xcode, CI, and Build Documentation

**Owner:** Agent.

**Files:**
- Modify: `Tests/ApexCoreTests/Statistics/StatisticsTests.swift`
- Modify: `.github/workflows/test.yml`
- Modify: `README.md`

**Interfaces:**
- `swift test` continues to find resources through `Bundle.module`.
- The Xcode test bundle finds resources through `Bundle(for: StatisticsCasesTests.self)`.
- CI keeps Linux/macOS `swift test` and adds a macOS `xcodebuild` core-only job.

- [ ] **Step 1: Make the statistics resource lookup work in both build systems.**

In `Tests/ApexCoreTests/Statistics/StatisticsTests.swift`, replace the `Bundle.module` lookup in `StatisticsCasesTests.kept(_:digits:)` with:

```swift
#if SWIFT_PACKAGE
        let bundle = Bundle.module
#else
        let bundle = Bundle(for: StatisticsCasesTests.self)
#endif
        let url = try XCTUnwrap(bundle.url(forResource: name, withExtension: "txt", subdirectory: "Resources/statistics"))
```

Keep the rest of the method unchanged. `StatisticsCasesTests` is the class in that file; using it as the bundle anchor is deliberate.

- [ ] **Step 2: Add the macOS Xcode core job.**

Append this job to `.github/workflows/test.yml` after `core-macos`:

```yaml
  # The checked-in Xcode project is the second path for the core: framework + tests only.
  xcode-core:
    runs-on: macos-26
    steps:
      - uses: actions/checkout@v4
      - name: Xcode version
        run: xcodebuild -version
      - name: Build core framework
        run: set -o pipefail; xcodebuild -project ApexKit.xcodeproj -scheme ApexCore -destination 'platform=iOS Simulator,name=iPhone 16' build 2>&1 | tee xcodebuild-build.log
      - name: Test core
        run: set -o pipefail; xcodebuild -project ApexKit.xcodeproj -scheme ApexCoreTests -destination 'platform=iOS Simulator,name=iPhone 16' test 2>&1 | tee xcodebuild-test.log
      - name: Keep the logs
        if: always()
        uses: actions/upload-artifact@v4
        with:
          name: logs-xcode
          path: |
            xcodebuild-build.log
            xcodebuild-test.log
```

If the macOS runner does not have `iPhone 16`, replace it with the runner's available simulator; do not change the scheme names. The adapter/plugin are intentionally not built here because LoopKit is not available in the ApexKit repository.

- [ ] **Step 3: Update the README build notes.**

In the English section, replace the bullet that says the Trio side is built inside a fork of Trio with:

```markdown
- Written, not tried: the Trio side in `TrioAdapter` (the LoopKit `PumpManager`, the store on
  disk, the pairing screen and the pump screen). It is built by `ApexKit.xcodeproj` as the
  `ApexKit` framework; `ApexKitPlugin` packages it for the Loop plugin loader. The `ApexKit`
  and `ApexKitPlugin` targets are built from Trio's workspace, because they need LoopKit.
```

Add this after the existing `swift test` block:

````markdown
The core framework and its tests also build from the checked-in Xcode project:

```bash
xcodebuild -project ApexKit.xcodeproj -scheme ApexCoreTests \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' test
```
````

Mirror the same wording in the Russian section. Do not move or edit the Trio localization catalog.

- [ ] **Step 4: Run both core test paths.**

```bash
export APEX=/Users/paul/.apex-worktrees/2026-12-06-apexkit-xcodeproj
cd "$APEX"
swift test
xcodebuild \
  -project ApexKit.xcodeproj \
  -scheme ApexCoreTests \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' \
  test
```

Expected: `swift test` reports 453 tests passing; the Xcode test run also reports 453 tests passing. If the Xcode test bundle cannot find `Resources/statistics`, verify the folder reference in Task 3 Step 4 before changing the test code.

- [ ] **Step 5: Commit tests, CI, and README.**

```bash
git -C "$APEX" add \
  Tests/ApexCoreTests/Statistics/StatisticsTests.swift \
  .github/workflows/test.yml \
  README.md
git -C "$APEX" commit -m "test: run ApexCore tests from Xcode and CI"
```

---

## Task 7: Integrate the Frameworks into Trio

**Owner:** Agent.

**Files:**
- Modify: `Trio/Trio.xcworkspace/contents.xcworkspacedata` (already edited in Task 3)
- Modify: `Trio/Trio.xcodeproj/project.pbxproj`
- Modify: `Trio/Trio/Sources/APS/Devices/DeviceCatalog.swift`
- Modify: `Trio/Trio/Sources/APS/DeviceDataManager.swift`
- Delete: `Trio/Trio/Sources/APS/Devices/ApexPumpManager+Compatibility.swift`
- Modify: `Trio/TrioTests/ApexReservoirTests.swift`
- Modify: `Trio/TrioTests/DeviceCatalogTests.swift`

**Interfaces:**
- Trio imports `ApexKit` for `ApexPumpManager`.
- Trio links and embeds `ApexCore.framework`, `ApexBluetooth.framework`, and `ApexKit.framework`.
- `TrioTests` links `ApexCore.framework` and `ApexKit.framework`; `ApexReservoirTests` uses `@testable import ApexKit`.
- Trio no longer has a local Swift package reference for `ApexKit`, no `ApexCore`/`ApexBluetooth` package products, and no synchronized `ApexKit/TrioAdapter` group.

- [ ] **Step 1: Create the Trio branch from the current pushed branch.**

```bash
git -C /Users/paul/Trio switch -c trio-apex-xcodeproj
git -C /Users/paul/Trio status --short
```

Local changes to the Trio scheme, `Localizable.xcstrings`, and dirty submodules must remain untouched and must not be staged.

- [ ] **Step 2: Point Trio's ApexKit submodule at the local ApexKit feature commit.**

The commit exists locally in the shared ApexKit object database, so this works before the push:

```bash
export APEX=/Users/paul/.apex-worktrees/2026-12-06-apexkit-xcodeproj
git -C /Users/paul/Trio/ApexKit checkout --detach "$(git -C "$APEX" rev-parse HEAD)"
git -C /Users/paul/Trio/ApexKit status --short --branch
```

Expected: detached HEAD at the ApexKit branch commit; the parent ApexKit worktree has no tracked changes. Do not run `git submodule update` afterward.

- [ ] **Step 3: Remove the local package and synchronized source group from Trio's project.**

Use the installed `xcodeproj` gem 1.27.0. Run this from `/Users/paul/Trio`:

```ruby
require 'xcodeproj'

project = Xcodeproj::Project.open('Trio.xcodeproj')
trio = project.targets.find { |t| t.name == 'Trio' } or abort 'Trio target missing'
tests = project.targets.find { |t| t.name == 'TrioTests' } or abort 'TrioTests target missing'

# Remove the local ApexKit package products from the Trio target.
trio.package_product_dependencies
    .select { |d| %w[ApexCore ApexBluetooth].include?(d.product_name) }
    .each do |dep|
      trio.frameworks_build_phase.files
          .select { |f| f.product_ref == dep }
          .each(&:remove_from_project)
      dep.remove_from_project
    end

# Remove the ApexKit package reference itself.
project.root_object.package_references
       .select { |ref| ref.display_name == 'ApexKit' }
       .each(&:remove_from_project)

# Remove the synchronized TrioAdapter source group; ApexKit now owns those files.
group = trio.file_system_synchronized_groups.find { |g| g.path == 'ApexKit/TrioAdapter' }
if group
  trio.file_system_synchronized_groups.delete(group)
  group.remove_from_project
end

# Add framework references from the workspace's built products.
frameworks = project.frameworks_group
refs = %w[ApexCore ApexBluetooth ApexKit].to_h do |name|
  ref = frameworks.files.find do |f|
    f.path == "#{name}.framework" && f.source_tree == 'BUILT_PRODUCTS_DIR'
  end
  ref ||= frameworks.new_file("#{name}.framework", :built_products)
  [name, ref]
end

# Link all three into Trio.
refs.each_value do |ref|
  next if trio.frameworks_build_phase.files.any? { |f| f.file_ref == ref }
  trio.frameworks_build_phase.add_file_reference(ref, true)
end

# Embed all three in Trio.app/Frameworks.
embed = trio.copy_files_build_phases.find { |phase| phase.name == 'Embed Frameworks' }
abort 'Embed Frameworks phase missing' unless embed
refs.each_value do |ref|
  next if embed.files.any? { |f| f.file_ref == ref }
  build_file = embed.add_file_reference(ref, true)
  build_file.settings = { 'ATTRIBUTES' => ['CodeSignOnCopy', 'RemoveHeadersOnCopy'] }
end

# TrioTests needs the public ApexKit API and the ApexCore types used by ApexReservoirTests.
%w[ApexCore ApexKit].each do |name|
  ref = refs.fetch(name)
  next if tests.frameworks_build_phase.files.any? { |f| f.file_ref == ref }
  tests.frameworks_build_phase.add_file_reference(ref, true)
end

project.save
```

Do not run this script twice without checking the idempotent guards; it is written to skip existing framework refs/build files.

- [ ] **Step 4: Add the imports and remove Trio's compatibility copy.**

In `Trio/Sources/APS/Devices/DeviceCatalog.swift`, add:

```swift
import ApexKit
```

In `Trio/Sources/APS/DeviceDataManager.swift`, add:

```swift
import ApexKit
```

In `TrioTests/DeviceCatalogTests.swift`, add:

```swift
import ApexKit
```

In `TrioTests/ApexReservoirTests.swift`, add:

```swift
@testable import ApexKit
```

Delete Trio's compatibility file:

```bash
git -C /Users/paul/Trio rm Trio/Sources/APS/Devices/ApexPumpManager+Compatibility.swift
```

Do not delete the ApexKit copy created in Task 4.

- [ ] **Step 5: Verify the project no longer contains the local package or source group.**

```bash
cd /Users/paul/Trio
grep -n "5E12FE112EBC0000000000C" Trio.xcodeproj/project.pbxproj || true
grep -n "ApexKit/TrioAdapter\|ApexCore in Frameworks\|ApexBluetooth in Frameworks" Trio.xcodeproj/project.pbxproj || true
grep -n "ApexKit.framework\|ApexCore.framework\|ApexBluetooth.framework" Trio.xcodeproj/project.pbxproj | head -20
```

Expected: the first two greps return no matches; the third shows the new framework references. If the first grep still finds package IDs, remove the remaining build file/package objects before continuing.

- [ ] **Step 6: Build the frameworks and plugin from the workspace, then build Trio.**

```bash
export TRIO=/Users/paul/Trio
xcodebuild -workspace "$TRIO/Trio.xcworkspace" -scheme ApexKit -destination 'generic/platform=iOS Simulator' build
xcodebuild -workspace "$TRIO/Trio.xcworkspace" -scheme ApexKitPlugin -destination 'generic/platform=iOS Simulator' build
xcodebuild -workspace "$TRIO/Trio.xcworkspace" -scheme Trio -destination 'platform=iOS Simulator,name=iPhone 16 Pro' clean build
```

The Trio build is deliberately `clean build`: it must prove that the workspace's implicit dependencies build `ApexKit` from a clean state, not just reuse an earlier product.

Expected: all three builds succeed. If Trio cannot find the frameworks, confirm the workspace contains `group:ApexKit/ApexKit.xcodeproj` and that the file refs use `BUILT_PRODUCTS_DIR`. If a clean Trio build does not build ApexKit implicitly, add the ApexKit targets to the Trio scheme's Build action or add explicit target dependencies; that is the documented fallback, not the first choice.

- [ ] **Step 7: Run the Apex-related Trio tests.**

```bash
xcodebuild \
  -workspace /Users/paul/Trio/Trio.xcworkspace \
  -scheme Trio \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' \
  test \
  -only-testing:TrioTests/ApexReservoirTests \
  -only-testing:TrioTests/DeviceCatalogTests
```

Expected: both suites pass. `ApexReservoirTests` must compile with `@testable import ApexKit` and still use `ApexPumpManager(state:)` and `settings`. If `@testable` fails, set `ENABLE_TESTABILITY = YES` for the ApexKit Debug configuration and rebuild; do not move the test unless the fallback below is needed.

Fallback only if the framework testability path cannot work: add a workspace-only `ApexKitTests` target and move the reservoir test there. Do not add a second copy of the test to Trio.

- [ ] **Step 8: Inspect the app bundle for embedded frameworks.**

```bash
APP=$(find ~/Library/Developer/Xcode/DerivedData \
  -path '*Trio.app' -type d -print -quit)
test -n "$APP"
for framework in ApexCore ApexBluetooth ApexKit; do
  test -f "$APP/Frameworks/$framework.framework/$framework"
done
otool -L "$APP/Trio" | grep -E 'Apex(Core|Bluetooth|Kit)'
```

Expected: all three framework binaries exist in `Trio.app/Frameworks`, and the Trio binary links `ApexKit.framework` (and the framework dependency chain resolves).

- [ ] **Step 9: Smoke-test the UI on the simulator.**

Boot `iPhone 16 Pro` or use the already booted `iPhone 17 Pro`, install the built Trio app, and verify:

- The app launches without a dyld/framework error.
- The Apex pump settings screen opens and the reservoir value appears on the home screen.
- With a paired pump, the connection header still shows `Connection: Connected` and the pump screen behaves as before.

The device smoke test is required before merging; a simulator launch is enough for the framework-embedding check. Do not attempt to load `ApexKitPlugin` in the Loop app; it is build-only in this change.

Do not commit yet. The Trio commit and ApexKit pointer must wait for Task 8's push order.

---

## Task 8: Publish ApexKit, Pin Trio, and Verify a Clean Checkout

**Owner:** Agent.

**Files:**
- Modify: `Trio/ApexKit` gitlink
- Commit: Trio workspace, project, imports, tests, deleted compatibility file

**Interfaces:**
- ApexKit remote branch `feat/apexkit-xcodeproj` exists before Trio pins it.
- Trio branch `trio-apex-xcodeproj` contains the new gitlink and all integration changes.

- [ ] **Step 1: Re-run the ApexKit checks and push the branch.**

```bash
export APEX=/Users/paul/.apex-worktrees/2026-12-06-apexkit-xcodeproj
cd "$APEX"
swift test
git status --short --branch
git push -u origin feat/apexkit-xcodeproj
```

Expected: 453 tests pass; the worktree is clean; the push succeeds. Do not merge into `main`.

- [ ] **Step 2: Verify the remote has the exact commit.**

```bash
REMOTE_SHA=$(git -C "$APEX" ls-remote origin refs/heads/feat/apexkit-xcodeproj | awk '{print $1}')
test "$REMOTE_SHA" = "$(git -C "$APEX" rev-parse HEAD)"
echo "$REMOTE_SHA"
```

- [ ] **Step 3: Pin the Trio submodule to the pushed commit.**

```bash
export TRIO=/Users/paul/Trio
git -C "$TRIO/ApexKit" fetch origin feat/apexkit-xcodeproj
git -C "$TRIO/ApexKit" checkout --detach "$(git -C "$APEX" rev-parse HEAD)"
git -C "$TRIO" add ApexKit
git -C "$TRIO" status --short
```

Expected: `ApexKit` shows as a modified gitlink; unrelated dirty files/submodules remain unstaged. Do not edit `.gitmodules`; leave its existing `branch = main` setting unchanged.

- [ ] **Step 4: Stage only the integration files and commit Trio.**

```bash
git -C "$TRIO" add \
  Trio.xcworkspace/contents.xcworkspacedata \
  Trio.xcodeproj/project.pbxproj \
  Trio/Sources/APS/Devices/DeviceCatalog.swift \
  Trio/Sources/APS/DeviceDataManager.swift \
  TrioTests/ApexReservoirTests.swift \
  TrioTests/DeviceCatalogTests.swift
git -C "$TRIO" add -u Trio/Sources/APS/Devices/ApexPumpManager+Compatibility.swift
git -C "$TRIO" commit -m "build: use ApexKit frameworks from ApexKit.xcodeproj"
```

Do not stage the Trio scheme, `Localizable.xcstrings`, or any submodule other than `ApexKit`.

- [ ] **Step 5: Push Trio and verify the clean checkout can fetch ApexKit.**

```bash
git -C "$TRIO" push -u origin trio-apex-xcodeproj

TMP=$(mktemp -d)
git clone --depth 1 --branch trio-apex-xcodeproj \
  https://github.com/1paulpo1/Trio.git "$TMP/Trio"
git -C "$TMP/Trio" submodule update --init --depth 1 ApexKit
test -f "$TMP/Trio/ApexKit/ApexKit.xcodeproj/project.pbxproj"
git -C "$TMP/Trio" submodule status ApexKit
rm -rf "$TMP"
```

Expected: the shallow Trio clone fetches the pinned ApexKit commit and contains `ApexKit.xcodeproj/project.pbxproj`. If this fails, the ApexKit commit was not pushed or the gitlink is wrong; fix the pointer before declaring the work complete.

- [ ] **Step 6: Run the final verification set.**

```bash
export APEX=/Users/paul/.apex-worktrees/2026-12-06-apexkit-xcodeproj
export TRIO=/Users/paul/Trio
swift test --package-path "$APEX"
xcodebuild -project "$APEX/ApexKit.xcodeproj" -scheme ApexCoreTests -destination 'platform=iOS Simulator,name=iPhone 16 Pro' test
xcodebuild -workspace "$TRIO/Trio.xcworkspace" -scheme ApexKit -destination 'generic/platform=iOS Simulator' build
xcodebuild -workspace "$TRIO/Trio.xcworkspace" -scheme ApexKitPlugin -destination 'generic/platform=iOS Simulator' build
xcodebuild -workspace "$TRIO/Trio.xcworkspace" -scheme Trio -destination 'platform=iOS Simulator,name=iPhone 16 Pro' build
xcodebuild -workspace "$TRIO/Trio.xcworkspace" -scheme Trio -destination 'platform=iOS Simulator,name=iPhone 16 Pro' test -only-testing:TrioTests/ApexReservoirTests -only-testing:TrioTests/DeviceCatalogTests
```

Expected: all commands succeed; core tests remain 453; Trio's Apex tests pass.

- [ ] **Step 7: Report the final state.**

Record:

- ApexKit branch and commit SHA.
- Trio branch and commit SHA.
- Test/build results.
- Simulator/device smoke result.
- Any fallback used (for example, workspace-only `ApexKitTests`).
- Confirmation that no unrelated dirty files or submodules were committed.

---

## Self-Review Checklist

- [ ] Spec coverage: layered project, framework boundaries, plugin, Trio links/embeds, compatibility move, public API, tests, CI, publishing order, localization, plugin scope, and `lastSync` all have a task.
- [ ] No placeholder values in build settings, target names, scheme names, or file paths.
- [ ] `ApexPumpManager` public members are exactly the protocol witnesses plus `currentReservoir` (the only non-protocol Trio-facing addition); helper methods stay internal.
- [ ] The compatibility file exists only in ApexKit after Task 7.
- [ ] `swift test` and the Xcode core test run both cover the resource lookup.
- [ ] Trio's local scheme, localization, and dirty submodules are never staged.
- [ ] The ApexKit push happens before the Trio pointer commit, and the clean-clone check uses the pushed branch.
- [ ] The plugin is built but not loaded at runtime.

## Out of Scope

- Runtime loading of `ApexKitPlugin` by the Loop app.
- Merging ApexKit into `main`.
- Migrating localization strings out of Trio's `Localizable.xcstrings`.
- New pump features or changes to the approved settings/reservoir UI.
- A full Trio test-suite rewrite or unrelated submodule updates.
