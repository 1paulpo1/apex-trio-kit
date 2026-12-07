# ApexKit Directory Layout Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Move ApexKit's Trio adapter sources into `ApexKit/` and `ApexKitUI/` without changing targets, products, public API, SwiftPM layout, or behavior.

**Architecture:** Keep the existing `ApexKit` framework target and compile both new top-level folders into it. Keep explicit Xcode groups. Extract only the pairing method from the UI file into a non-UI adapter file. `ApexCore`, `ApexBluetooth`, `ApexCoreTests`, `Package.swift`, and `ApexKitPlugin` stay untouched.

**Tech Stack:** Swift, Xcode project, the `xcodeproj` Ruby gem (1.27.0), SwiftPM, Trio workspace.

**Spec:** `Docs/superpowers/specs/2026-12-07-apexkit-directory-layout-design.md`

## Global Constraints

- No target, scheme, product, bundle-identifier, or wrapper-extension changes.
- No public/internal access-control changes.
- No runtime behavior changes. The `pair` method body is moved verbatim.
- Keep `Sources/ApexCore/`, `Sources/ApexBluetooth/`, `Tests/ApexCoreTests/`, `Package.swift`, and `ApexKitPlugin/` unchanged.
- Keep explicit `PBXGroup` entries; do not introduce synchronized groups.
- Use `git mv` for every moved file so history follows it.
- Update only current documentation and comments. Historical files under `Docs/` stay unchanged.
- Do not push, open a PR, or merge. Commits are local unless the user asks otherwise.
- Build with `CI=true` and DerivedData outside the repository.

## File Structure

```text
ApexKit/
  ApexKit/                          # non-UI adapter code (new)
    ApexAlerts.swift
    ApexHostRows.swift
    ApexPumpManager.swift
    ApexPumpManager+Commands.swift
    ApexPumpManager+Compatibility.swift
    ApexPumpManager+Pairing.swift   # new file, extracted from +UI
    ApexPumpManagerState.swift
  ApexKitUI/                        # UI (new)
    ApexPumpManager+UI.swift
    ApexPairingView.swift
    ApexPumpScreen.swift
    Assets.xcassets
  Sources/ApexCore/                 # unchanged
  Sources/ApexBluetooth/            # unchanged
  ApexKitPlugin/                    # unchanged
  Tests/ApexCoreTests/              # unchanged
```

## Review Focus

- An Xcode group path that no longer matches the on-disk path: the moved file is silently left out of the build. Task 1 and Task 2 build checks catch this.
- A resource catalog left behind during the UI move: `apex-pump` disappears from `ApexKit.framework`. Task 2 checks the built `Assets.car`.
- A changed or duplicated `pair` body: pairing behavior drifts without a compiler error. Task 3 copies the block verbatim and runs the Apex tests.
- SwiftPM accidentally treating the new top-level folders as package sources: `swift test` stops working. Task 3 runs the package tests.
- A target or product rename leaking into Trio: Trio integration changes. The plan changes no target names; Task 3 builds the existing `ApexKit` scheme and runs Trio tests.

---

### Task 1: Move non-UI adapter sources into `ApexKit/`

**Files:**
- Create: `ApexKit/` directory (via `git mv`)
- Move: `TrioAdapter/ApexAlerts.swift` → `ApexKit/ApexAlerts.swift`
- Move: `TrioAdapter/ApexHostRows.swift` → `ApexKit/ApexHostRows.swift`
- Move: `TrioAdapter/ApexPumpManager.swift` → `ApexKit/ApexPumpManager.swift`
- Move: `TrioAdapter/ApexPumpManager+Commands.swift` → `ApexKit/ApexPumpManager+Commands.swift`
- Move: `TrioAdapter/ApexPumpManager+Compatibility.swift` → `ApexKit/ApexPumpManager+Compatibility.swift`
- Move: `TrioAdapter/ApexPumpManagerState.swift` → `ApexKit/ApexPumpManagerState.swift`
- Modify: `ApexKit.xcodeproj/project.pbxproj`
- Test: `ApexKit` scheme build from `Trio.xcworkspace`

**Interfaces:**
- Consumes: the existing `ApexKit` framework target and the existing file references in its Sources phase.
- Produces: an `ApexKit` Xcode group containing the six non-UI file references. No declaration or signature changes.

- [ ] **Step 1: Confirm the branch and working tree.**

```bash
cd /Users/paul/Trio/ApexKit
git status --short --branch
```

Expected: branch `refactor/apexkit-layout`; no modified files.

- [ ] **Step 2: Move the six non-UI files with `git mv`.**

```bash
mkdir -p ApexKit
git mv TrioAdapter/ApexAlerts.swift ApexKit/ApexAlerts.swift
git mv TrioAdapter/ApexHostRows.swift ApexKit/ApexHostRows.swift
git mv TrioAdapter/ApexPumpManager.swift ApexKit/ApexPumpManager.swift
git mv TrioAdapter/ApexPumpManager+Commands.swift ApexKit/ApexPumpManager+Commands.swift
git mv TrioAdapter/ApexPumpManager+Compatibility.swift ApexKit/ApexPumpManager+Compatibility.swift
git mv TrioAdapter/ApexPumpManagerState.swift ApexKit/ApexPumpManagerState.swift
```

Expected: `TrioAdapter/` still contains the three UI files and `Assets.xcassets`.

- [ ] **Step 3: Add the `ApexKit` group and move the file references.**

```bash
ruby - <<'RUBY'
require 'xcodeproj'

project = Xcodeproj::Project.open('ApexKit.xcodeproj')
main = project.main_group
adapter = main.groups.find { |group| group.path == 'TrioAdapter' }
abort('TrioAdapter group not found') unless adapter
kit = main.groups.find { |group| group.path == 'ApexKit' } || main.new_group('ApexKit', 'ApexKit')

%w[
  ApexAlerts.swift
  ApexHostRows.swift
  ApexPumpManager.swift
  ApexPumpManager+Commands.swift
  ApexPumpManager+Compatibility.swift
  ApexPumpManagerState.swift
].each do |path|
  reference = adapter.files.find { |file| file.path == path }
  abort("Missing file reference: #{path}") unless reference
  reference.move(kit)
end

project.save
RUBY
```

Expected: the project has an `ApexKit` group containing those six references. The `TrioAdapter` group still contains `ApexPairingView.swift`, `ApexPumpManager+UI.swift`, `ApexPumpScreen.swift`, and `Assets.xcassets`.

The gem prints `Xcode project version (110) is higher than the latest supported by xcodeproj (77)`. That warning is expected for this project; opening and saving it without edits produces no diff (verified with 1.27.0).

- [ ] **Step 4: Verify the group contents.**

```bash
ruby - <<'RUBY'
require 'xcodeproj'

project = Xcodeproj::Project.open('ApexKit.xcodeproj')
main = project.main_group
kit = main.groups.find { |group| group.path == 'ApexKit' }
adapter = main.groups.find { |group| group.path == 'TrioAdapter' }
abort('ApexKit group missing') unless kit
abort('TrioAdapter group missing') unless adapter
puts "ApexKit: #{kit.files.map(&:path).sort.join(', ')}"
puts "TrioAdapter: #{adapter.files.map(&:path).sort.join(', ')}"
RUBY
```

Expected: `ApexKit` lists the six moved files; `TrioAdapter` lists the three UI files plus `Assets.xcassets`.

- [ ] **Step 5: Build the existing `ApexKit` scheme from the Trio workspace.**

```bash
DERIVED_DATA="$HOME/Library/Developer/Xcode/DerivedData/ApexKit-layout"
rm -rf "$DERIVED_DATA"

CI=true xcodebuild \
  -workspace /Users/paul/Trio/Trio.xcworkspace \
  -scheme ApexKit \
  -configuration Debug \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$DERIVED_DATA" \
  -skipPackagePluginValidation \
  -skipMacroValidation \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  DEVELOPMENT_TEAM="" \
  build
```

Expected: `** BUILD SUCCEEDED **`. The target still compiles even though its sources now live in two directories.

- [ ] **Step 6: Commit.**

```bash
git add -A
git diff --cached --stat
git commit -m "refactor: move ApexKit adapter sources into ApexKit"
```

Expected staged paths: the six moved files, the deletion of their old paths, and
`ApexKit.xcodeproj/project.pbxproj`.

---

### Task 2: Move UI sources and assets into `ApexKitUI/`

**Files:**
- Create: `ApexKitUI/` directory (via `git mv`)
- Move: `TrioAdapter/ApexPumpManager+UI.swift` → `ApexKitUI/ApexPumpManager+UI.swift`
- Move: `TrioAdapter/ApexPairingView.swift` → `ApexKitUI/ApexPairingView.swift`
- Move: `TrioAdapter/ApexPumpScreen.swift` → `ApexKitUI/ApexPumpScreen.swift`
- Move: `TrioAdapter/Assets.xcassets` → `ApexKitUI/Assets.xcassets`
- Modify: `ApexKit.xcodeproj/project.pbxproj`
- Modify: `README.md`
- Modify: `ApexKitUI/ApexPumpManager+UI.swift` (stale asset-location comment)
- Test: `ApexKit` scheme build and built-framework asset check

**Interfaces:**
- Consumes: the remaining `TrioAdapter` group and its file references.
- Produces: an `ApexKitUI` group containing the UI files and asset catalog. The `ApexKit` target's Sources and Resources phases keep the same file references.

- [ ] **Step 1: Move the UI files and assets with `git mv`.**

```bash
mkdir -p ApexKitUI
git mv TrioAdapter/ApexPumpManager+UI.swift ApexKitUI/ApexPumpManager+UI.swift
git mv TrioAdapter/ApexPairingView.swift ApexKitUI/ApexPairingView.swift
git mv TrioAdapter/ApexPumpScreen.swift ApexKitUI/ApexPumpScreen.swift
git mv TrioAdapter/Assets.xcassets ApexKitUI/Assets.xcassets
rmdir TrioAdapter
```

Expected: `TrioAdapter/` no longer exists. If macOS left a `.DS_Store`, remove that file and retry `rmdir`.

- [ ] **Step 2: Rename the remaining group in the Xcode project.**

```bash
ruby - <<'RUBY'
require 'xcodeproj'

project = Xcodeproj::Project.open('ApexKit.xcodeproj')
main = project.main_group
ui = main.groups.find { |group| group.path == 'TrioAdapter' }
abort('TrioAdapter group not found') unless ui
ui.name = 'ApexKitUI'
ui.path = 'ApexKitUI'
project.save
RUBY
```

Expected: the group formerly named `TrioAdapter` is now `ApexKitUI`, and its four file references still point at the moved files.

- [ ] **Step 3: Update the current README references.**

In `README.md`, replace the English paragraph:

```markdown
- Written, not tried: the Trio side in `TrioAdapter` (the LoopKit `PumpManager`, the store on
  disk, the pairing screen and the pump screen). It is built by `ApexKit.xcodeproj` as the
  `ApexKit` framework; `ApexKitPlugin` packages it for the Loop plugin loader. The `ApexKit`
  and `ApexKitPlugin` targets are built from Trio's workspace, because they need LoopKit.
```

with:

```markdown
- Written, not tried: the Trio side in `ApexKit/` and `ApexKitUI/` (the LoopKit `PumpManager`,
  the store on disk, the pairing screen and the pump screen). It is built by `ApexKit.xcodeproj`
  as the `ApexKit` framework; `ApexKitPlugin` packages it for the Loop plugin loader. The
  `ApexKit` and `ApexKitPlugin` targets are built from Trio's workspace, because they need LoopKit.
```

Replace the Russian paragraph:

```markdown
- Написано, не проверено: сторона Trio в `TrioAdapter` (`PumpManager` для LoopKit, хранилище на
  диске, экран подключения и экран помпы). Собирается проектом `ApexKit.xcodeproj` как фреймворк
  `ApexKit`; `ApexKitPlugin` упаковывает его для загрузчика плагинов Loop. Цели `ApexKit` и
  `ApexKitPlugin` собираются из workspace Trio, потому что им нужен LoopKit.
```

with:

```markdown
- Написано, не проверено: сторона Trio в `ApexKit/` и `ApexKitUI/` (`PumpManager` для LoopKit,
  хранилище на диске, экран подключения и экран помпы). Собирается проектом `ApexKit.xcodeproj`
  как фреймворк `ApexKit`; `ApexKitPlugin` упаковывает его для загрузчика плагинов Loop. Цели
  `ApexKit` и `ApexKitPlugin` собираются из workspace Trio, потому что им нужен LoopKit.
```

- [ ] **Step 4: Update the stale asset-location comment.**

In `ApexKitUI/ApexPumpManager+UI.swift`, replace:

```swift
    /// The product photo lives in `TrioAdapter/Assets.xcassets`, which the Trio app target compiles into
    /// its bundle. `Bundle(for:)` keeps this working if the adapter is ever moved into a framework.
```

with:

```swift
    /// The product photo lives in `ApexKitUI/Assets.xcassets`, which the ApexKit target compiles into
    /// the framework bundle. `Bundle(for:)` finds it there.
```

- [ ] **Step 5: Build again.**

```bash
DERIVED_DATA="$HOME/Library/Developer/Xcode/DerivedData/ApexKit-layout"
rm -rf "$DERIVED_DATA"

CI=true xcodebuild \
  -workspace /Users/paul/Trio/Trio.xcworkspace \
  -scheme ApexKit \
  -configuration Debug \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$DERIVED_DATA" \
  -skipPackagePluginValidation \
  -skipMacroValidation \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  DEVELOPMENT_TEAM="" \
  build
```

Expected: `** BUILD SUCCEEDED **`.

- [ ] **Step 6: Verify the asset catalog is still in the framework.**

```bash
FRAMEWORK="$HOME/Library/Developer/Xcode/DerivedData/ApexKit-layout/Build/Products/Debug-iphoneos/ApexKit.framework"
test -f "$FRAMEWORK/Assets.car"
xcrun --sdk iphoneos assetutil --info "$FRAMEWORK/Assets.car" | grep -q 'apex-pump'
```

Expected: `test` exits 0, and `grep` finds `apex-pump`.

- [ ] **Step 7: Commit.**

```bash
git add -A
git diff --cached --stat
git commit -m "refactor: move ApexKit UI into ApexKitUI"
```

Expected staged paths: the four moved UI paths, the deletion of `TrioAdapter/`, the group/path
change in `ApexKit.xcodeproj/project.pbxproj`, and the README and comment updates.

---

### Task 3: Extract pairing from the UI file and run the final checks

**Files:**
- Create: `ApexKit/ApexPumpManager+Pairing.swift`
- Modify: `ApexKitUI/ApexPumpManager+UI.swift`
- Modify: `ApexKit.xcodeproj/project.pbxproj`
- Test: `ApexKit` scheme build, Trio Apex tests, SwiftPM tests

**Interfaces:**
- Consumes: `ApexPumpManager` and its existing internal properties (`settings`, `driver`, `link`, `startDriver`).
- Produces: `ApexPumpManager.pair(address: String, serial: String, password: String, insulin: InsulinType?, done: @escaping (String?) -> Void)` in `ApexKit/ApexPumpManager+Pairing.swift`, with the same signature and body.

- [ ] **Step 1: Cut the pairing block out of the UI extension.**

In `ApexKitUI/ApexPumpManager+UI.swift`, cut the block that starts at the `// Pairing` line and ends at the closing brace of `pair`. The next line after the cut block is the closing brace of the `PumpManagerUI` extension; leave that extension brace in place. Do not include `signalLossSeconds` or any earlier declaration.

The method signature must remain exactly:

`func pair(address: String, serial: String, password: String, insulin: InsulinType?, done: @escaping (String?) -> Void)`

Do not edit the body while cutting. After the cut, the `PumpManagerUI` extension ends immediately after `private static let signalLossSeconds = 12.0 * 60.0`, and the `ApexUICoordinator` declaration follows.

- [ ] **Step 2: Create the non-UI pairing file.**

Create `ApexKit/ApexPumpManager+Pairing.swift` with `import Foundation`, `import LoopKit`, an `extension ApexPumpManager {` opening line, the cut block unchanged, and a closing `}`. Do not add an access modifier.

The body and doc comment must be exactly the block removed from `ApexPumpManager+UI.swift`.

- [ ] **Step 3: Add the new file to the `ApexKit` target.**

```bash
ruby - <<'RUBY'
require 'xcodeproj'

project = Xcodeproj::Project.open('ApexKit.xcodeproj')
main = project.main_group
kit = main.groups.find { |group| group.path == 'ApexKit' }
abort('ApexKit group not found') unless kit
target = project.targets.find { |candidate| candidate.name == 'ApexKit' }
abort('ApexKit target not found') unless target

reference = kit.files.find { |file| file.path == 'ApexPumpManager+Pairing.swift' } ||
  kit.new_reference('ApexPumpManager+Pairing.swift')
phase = target.source_build_phase
phase.add_file_reference(reference) unless phase.files_references.include?(reference)
project.save
RUBY
```

Expected: `ApexPumpManager+Pairing.swift` is a child of the `ApexKit` group and a member of the `ApexKit` target's Sources phase.

- [ ] **Step 4: Build the framework.**

```bash
DERIVED_DATA="$HOME/Library/Developer/Xcode/DerivedData/ApexKit-layout"
rm -rf "$DERIVED_DATA"

CI=true xcodebuild \
  -workspace /Users/paul/Trio/Trio.xcworkspace \
  -scheme ApexKit \
  -configuration Debug \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$DERIVED_DATA" \
  -skipPackagePluginValidation \
  -skipMacroValidation \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  DEVELOPMENT_TEAM="" \
  build
```

Expected: `** BUILD SUCCEEDED **`.

- [ ] **Step 5: Run the Apex Trio tests.**

```bash
DERIVED_DATA_TESTS="$HOME/Library/Developer/Xcode/DerivedData/ApexKit-layout-tests"
rm -rf "$DERIVED_DATA_TESTS"

CI=true xcodebuild \
  -workspace /Users/paul/Trio/Trio.xcworkspace \
  -scheme "Trio Tests" \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro,OS=18.6' \
  -derivedDataPath "$DERIVED_DATA_TESTS" \
  -skipPackagePluginValidation \
  -skipMacroValidation \
  test \
  -only-testing:TrioTests/ApexReservoirTests \
  -only-testing:TrioTests/ApexPumpAlarmTests
```

Expected: both test suites pass. If `iPhone 16 Pro` is unavailable, list simulators with `xcrun simctl list devices available` and use an available iPhone simulator name.

- [ ] **Step 6: Run the SwiftPM tests.**

```bash
swift test
```

Expected: all `ApexCoreTests` pass. The new top-level directories are outside `Sources/` and must not affect the package.

- [ ] **Step 7: Check for active stale paths and target membership.**

```bash
if grep -RIn 'TrioAdapter' . \
  --exclude-dir=.git \
  --exclude-dir=.build \
  --exclude-dir=Docs \
  --exclude-dir=DerivedData; then
  echo 'unexpected TrioAdapter reference' >&2
  exit 1
fi

ruby - <<'RUBY'
require 'xcodeproj'

project = Xcodeproj::Project.open('ApexKit.xcodeproj')
target = project.targets.find { |candidate| candidate.name == 'ApexKit' }
abort('ApexKit target not found') unless target
paths = target.source_build_phase.files_references.map(&:path).sort
abort("Expected 10 ApexKit sources, got #{paths.length}") unless paths.length == 10
abort('Pairing file missing from Sources') unless paths.include?('ApexPumpManager+Pairing.swift')
puts paths
RUBY
```

Expected: no `TrioAdapter` output from `grep`; the target has 10 source files including `ApexPumpManager+Pairing.swift`.

- [ ] **Step 8: Commit.**

```bash
git add -A
git diff --cached --stat
git commit -m "refactor: extract Apex pairing from UI"
```

Expected staged paths: the new `ApexKit/ApexPumpManager+Pairing.swift`, the edited
`ApexKitUI/ApexPumpManager+UI.swift`, and `ApexKit.xcodeproj/project.pbxproj`.

---

## Follow-up outside this ApexKit branch

`TrioTests/DeviceCatalogTests.swift` contains a comment that still says the asset is in
`TrioAdapter`. That comment belongs to the Trio repository, not ApexKit. Update it in a separate
Trio commit after this ApexKit branch is integrated, replacing the final sentence with:

```swift
// Apex is no longer here; it now ships "apex-pump" in the ApexKit framework's asset catalog.
```

That follow-up commit should also update Trio's `ApexKit` submodule pointer. It is deliberately not
part of this ApexKit-only plan.

## Completion Check

Before declaring the work complete:

- [ ] `git status --short --branch` shows only the intended ApexKit commits.
- [ ] `ApexKit` scheme build passes.
- [ ] `ApexReservoirTests` and `ApexPumpAlarmTests` pass.
- [ ] `swift test` passes.
- [ ] `apex-pump` is present in `ApexKit.framework/Assets.car`.
- [ ] No active `TrioAdapter` path remains under `ApexKit/`, `ApexKitUI/`, `README.md`, or the
  Xcode project.
- [ ] Historical files under `Docs/` are untouched.
