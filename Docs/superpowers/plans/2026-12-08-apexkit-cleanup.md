# ApexKit Repository Cleanup Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Checkpoint the current ApexKit work, move the repository to `main` / `dev` / `feat/*`, make CI green with Trio integration, and publish an English README for the independent AGPL fork.

**Architecture:** Commit the existing work in isolated commits, then push `dev`; GitHub Actions runs core, Xcode 27, and Trio integration jobs. Branch cleanup, the default-branch switch, and branch protection happen only after CI is green. Product code, target graph, `Package.swift`, and the Trio repository remain unchanged.

**Tech Stack:** Swift 5.9, SwiftPM, Xcode 27 / iOS 27 simulator, GitHub Actions, GitHub CLI, Git.

**Spec:** `Docs/superpowers/specs/2026-12-08-apexkit-cleanup-design.md`

## Global Constraints

- Do not change product behavior, public API, target graph, `Package.swift`, `Sources/ApexCore`, `Sources/ApexBluetooth`, `ApexKitPlugin`, or existing core tests.
- Preserve the pairing extraction (Task 3 of the prior layout plan) and the user's `ApexPumpScreen.swift` change as separate commits.
- Do not change the Trio repository, open a Trio PR, update a Trio submodule pointer, or push `main`.
- Do not change or relicense ApexKit. It remains AGPL-3.0.
- Rewrite `README.md` in English only. No Russian text.
- Do not claim clinical validation, official Trio status, upstream acceptance, or general safety.
- Do not run the 5–7 minute Trio integration suite locally. CI is the only integration runner.
- One-time push approval covers `dev` and `feat/pump-screen-low-reservoir`. The SyaiKit publish in Task 2 is separately approved.
- Use `xcode-27` for Xcode jobs; the checked-in project uses `objectVersion = 110`.
- Keep the old worktree at `/Users/paul/.apex-worktrees/2026-12-06-apexkit-xcodeproj` and its untracked nested `ApexKit/` directory.
- Leave historical `Docs/` plans and specs unchanged.
- Branch model: `main` is stable, `dev` is the integration branch and default, `feat/*` is short-lived.
- Checkbox updates in this plan may be committed as a separate docs-only commit; never mix them with product, CI, or README commits.

## Review Focus

- **Pairing-extraction staging:** a broad `git add` could include `ApexPumpScreen.swift` or the design/plan docs in the pairing-extraction commit. Expected: that commit contains only the three pairing-extraction paths.
- **README feature claims:** the unmerged `feat/pump-screen-low-reservoir` change could be described as shipped. Expected: every advertised feature is present on `dev`.
- **SyaiKit checkout:** the Trio integration job fails if `344752c` is not reachable from a public ref. Expected: `git ls-remote` shows the commit before CI starts.
- **Branch pruning:** the stale tips `7821d1b` and `57cf20a` could be lost when remote-tracking refs are pruned. Expected: backup tags exist before `git fetch --prune`.
- **Branch protection:** protection could accidentally require a PR or status checks and block direct pushes. Expected: only force-push and deletion protection are enabled.

## File Structure

- `.github/workflows/test.yml` — CI triggers, core jobs, Xcode 27 job, Trio integration job.
- `README.md` — public English project page.
- `Docs/superpowers/specs/2026-12-08-apexkit-cleanup-design.md` — approved design.
- `Docs/superpowers/plans/2026-12-08-apexkit-cleanup.md` — this plan.
- No product source files are modified.

---

### Task 1: Checkpoint the pairing extraction and the UI change

**Files:**
- Commit: `ApexKit/ApexPumpManager+Pairing.swift` (new), `ApexKitUI/ApexPumpManager+UI.swift`, `ApexKit.xcodeproj/project.pbxproj`
- Commit separately: `ApexKitUI/ApexPumpScreen.swift`
- Commit docs: `Docs/superpowers/specs/2026-12-08-apexkit-cleanup-design.md`, `Docs/superpowers/plans/2026-12-08-apexkit-cleanup.md`

**Interfaces:**
- Consumes: the working tree from `refactor/apexkit-layout` at `5d0d166`.
- Produces: local `dev` at the pairing-extraction commit plus the docs commit; local `feat/pump-screen-low-reservoir` with only the UI commit.

- [ ] **Step 1: Inspect the working tree**

Run:

```bash
git status --short
git branch --show-current
git log --oneline --decorate -3
```

Expected: current branch `refactor/apexkit-layout`; four working-tree entries:
`M ApexKit.xcodeproj/project.pbxproj`, `M ApexKitUI/ApexPumpManager+UI.swift`,
`M ApexKitUI/ApexPumpScreen.swift`, `?? ApexKit/ApexPumpManager+Pairing.swift`. The new design doc is
ignored by `.git/info/exclude`.

- [ ] **Step 2: Stage only the pairing-extraction files**

Run:

```bash
git add ApexKit/ApexPumpManager+Pairing.swift \
  ApexKitUI/ApexPumpManager+UI.swift \
  ApexKit.xcodeproj/project.pbxproj
git diff --cached --stat
git diff --cached --check
```

Expected: exactly those three paths; no whitespace errors.

- [ ] **Step 3: Commit the pairing extraction**

Run:

```bash
git commit -m "refactor: extract Apex pairing from UI"
```

- [ ] **Step 4: Commit the approved design and this plan**

Confirm the design starts with `Status: approved`. Then run:

```bash
git add -f Docs/superpowers/specs/2026-12-08-apexkit-cleanup-design.md \
  Docs/superpowers/plans/2026-12-08-apexkit-cleanup.md
git diff --cached --check
git commit -m "docs: add repository cleanup design and plan"
```

Expected: the docs commit contains only the two `Docs/` files.

- [ ] **Step 5: Rename the integration branch**

Run:

```bash
git branch -m dev
git branch --show-current
```

Expected: `dev`.

- [ ] **Step 6: Checkpoint the UI change on its own branch**

Run:

```bash
git switch -c feat/pump-screen-low-reservoir
git add ApexKitUI/ApexPumpScreen.swift
git diff --cached --stat
git diff --cached --check
git commit -m "style: refine low reservoir row"
git switch dev
```

Expected: the UI commit contains only `ApexKitUI/ApexPumpScreen.swift`; `dev` does not contain it.

- [ ] **Step 7: Verify the commits and clean state**

Run:

```bash
git status --short
git log --oneline --decorate -5
git show --stat --oneline HEAD~1
git show --stat --oneline feat/pump-screen-low-reservoir
```

Expected: clean working tree; `dev` has the pairing-extraction commit and the docs commit; the UI
branch has one UI-only commit. Do not push yet.

---

### Task 2: Publish the existing SyaiKit commit

**Files:**
- No ApexKit files.
- Public ref: `1paulpo1/SyaiKit` `refs/heads/ru-backend`.

**Interfaces:**
- Consumes: local `/Users/paul/Trio/SyaiKit` at `344752c`; public `fork/ru-backend` at `532e7f3`.
- Produces: public `ru-backend` containing `344752c`, so the Trio submodule checkout can resolve the pin.

- [ ] **Step 1: Confirm the local commit and the public remote**

Run:

```bash
cd /Users/paul/Trio/SyaiKit
git status --short
git remote -v
git log --oneline --decorate -3
git fetch fork
git merge-base --is-ancestor fork/ru-backend 344752c
```

Expected: clean working tree; `fork` points to `1paulpo1/SyaiKit`; `344752c` is the local
`ru-backend` tip; the ancestor check exits 0 (fast-forward is possible).

- [ ] **Step 2: Publish the fast-forward**

Run:

```bash
git push fork 344752c:refs/heads/ru-backend
```

Expected: a fast-forward update of public `ru-backend`. Do not use `--force`.

If the push is rejected because it is not a fast-forward, stop and report. Do not rewrite public
history. The approved fallback is a dedicated public ref:

```bash
git push fork 344752c:refs/heads/trio-apex-pin-344752c
```

- [ ] **Step 3: Verify the public commit**

Run:

```bash
git ls-remote fork refs/heads/ru-backend
git cat-file -t 344752c
```

Expected: `refs/heads/ru-backend` resolves to `344752cd52c07ebb73aa54c59fc1817e8b3319e8`; the
commit object exists locally. No SyaiKit code is changed.

---

### Task 3: Replace the CI workflow

**Files:**
- Modify: `.github/workflows/test.yml`

**Interfaces:**
- Consumes: `ApexCore` / `ApexCoreTests` schemes; the Trio harness branch `trio-apex-xcodeproj`; the public SyaiKit ref from Task 2.
- Produces: workflow `test` with jobs `core-linux`, `core-macos`, `xcode-core`, `trio-integration`.

- [ ] **Step 1: Write the workflow**

Replace `.github/workflows/test.yml` with:

```yaml
name: test

on:
  push:
    branches: [dev, main]
  pull_request:
    branches: [dev, main]
  workflow_dispatch:

permissions:
  contents: read

concurrency:
  group: ${{ github.workflow }}-${{ github.ref }}
  cancel-in-progress: true

jobs:
  core-linux:
    runs-on: ubuntu-latest
    timeout-minutes: 20
    steps:
      - uses: actions/checkout@v4
      - name: Swift version
        run: swift --version
      - name: Build
        run: set -o pipefail; swift build --build-tests 2>&1 | tee build.log
      - name: Test
        run: set -o pipefail; swift test 2>&1 | tee test.log
      - name: Keep the logs
        if: always()
        uses: actions/upload-artifact@v4
        with:
          name: logs-linux
          path: |
            build.log
            test.log

  core-macos:
    runs-on: macos-26
    timeout-minutes: 20
    steps:
      - uses: actions/checkout@v4
      - name: Swift version
        run: swift --version
      - name: Test
        run: set -o pipefail; swift test 2>&1 | tee test.log
      - name: Keep the logs
        if: always()
        uses: actions/upload-artifact@v4
        with:
          name: logs-macos
          path: test.log

  xcode-core:
    runs-on: xcode-27
    timeout-minutes: 20
    steps:
      - name: Select Xcode version
        run: sudo xcode-select -s /Applications/Xcode_27.0.app/Contents/Developer
      - uses: actions/checkout@v4
      - name: Xcode version
        run: xcodebuild -version
      - name: Build core framework
        run: set -o pipefail; xcodebuild -project ApexKit.xcodeproj -scheme ApexCore -destination 'platform=iOS Simulator,name=iPhone 17,OS=27.0' build 2>&1 | tee xcodebuild-build.log
      - name: Test core
        run: set -o pipefail; xcodebuild -project ApexKit.xcodeproj -scheme ApexCoreTests -destination 'platform=iOS Simulator,name=iPhone 17,OS=27.0' test 2>&1 | tee xcodebuild-test.log
      - name: Keep the logs
        if: always()
        uses: actions/upload-artifact@v4
        with:
          name: logs-xcode
          path: |
            xcodebuild-build.log
            xcodebuild-test.log

  trio-integration:
    runs-on: xcode-27
    timeout-minutes: 45
    steps:
      - name: Select Xcode version
        run: sudo xcode-select -s /Applications/Xcode_27.0.app/Contents/Developer
      - name: Checkout ApexKit
        uses: actions/checkout@v4
        with:
          path: apexkit
          fetch-depth: 1
      - name: Checkout Trio harness
        uses: actions/checkout@v4
        with:
          repository: 1paulpo1/Trio
          ref: trio-apex-xcodeproj
          path: trio
          submodules: recursive
          fetch-depth: 1
      - name: Overlay current ApexKit
        run: |
          rm -rf trio/ApexKit
          rsync -a --exclude .git --exclude .build apexkit/ trio/ApexKit/
      - name: Resolve Swift packages
        run: |
          set -o pipefail
          xcodebuild -resolvePackageDependencies \
            -workspace trio/Trio.xcworkspace \
            -scheme "Trio Tests" \
            -onlyUsePackageVersionsFromResolvedFile
      - name: Run Apex integration tests
        run: |
          set -o pipefail
          xcodebuild test \
            -workspace trio/Trio.xcworkspace \
            -scheme "Trio Tests" \
            -destination 'platform=iOS Simulator,name=iPhone 17,OS=27.0' \
            -only-testing:TrioTests/ApexReservoirTests \
            -only-testing:TrioTests/ApexPumpAlarmTests \
            -parallel-testing-enabled NO \
            -skipPackagePluginValidation \
            -skipMacroValidation \
            -onlyUsePackageVersionsFromResolvedFile \
            -disableAutomaticPackageResolution \
            CODE_SIGN_IDENTITY="-" \
            CODE_SIGN_STYLE=Manual \
            DEVELOPMENT_TEAM="" \
            PROVISIONING_PROFILE_SPECIFIER="" \
            COMPILER_INDEX_STORE_ENABLE=NO \
            2>&1 | tee trio-test.log
      - name: Keep the logs
        if: always()
        uses: actions/upload-artifact@v4
        with:
          name: logs-trio
          path: trio-test.log
```

- [ ] **Step 2: Check the workflow syntax**

Run:

```bash
ruby -e 'require "yaml"; YAML.load_file(".github/workflows/test.yml")'
```

Expected: no exception. This is a YAML check only; GitHub Actions is the real validator.

- [ ] **Step 3: Check the intended contract**

Run:

```bash
grep -nE 'branches: \[dev, main\]|runs-on: xcode-27|iPhone 17,OS=27.0|trio-apex-xcodeproj|only-testing:TrioTests' .github/workflows/test.yml
```

Expected: both branch filters, both Xcode 27 jobs, the simulator destination, the Trio harness branch,
and both `only-testing` selectors are present. The integration job is not triggered by `feat/*`
pushes because the push filter lists only `dev` and `main`.

- [ ] **Step 4: Commit the CI change**

Run:

```bash
git add .github/workflows/test.yml
git diff --cached --check
git commit -m "ci: run core, Xcode 27, and Trio integration"
```

---

### Task 4: Rewrite the README

**Files:**
- Modify: `README.md`

**Interfaces:**
- Consumes: the feature set present on `dev`; the public issue #4 field report; the CI workflow name `test`.
- Produces: an English-only public project page with honest status, build instructions, Trio integration status, attribution, and AGPL licensing.

- [ ] **Step 1: Replace the README**

Use this structure and exact status block:

```markdown
# Apex TruCare III for Trio

An independent, experimental Swift driver for the Apex TruCare III insulin pump, built for Trio.

> **Experimental. Not clinically validated. Not a recommendation for general use.**
>
> This is not an official Trio or upstream release. The maintainer self-tested a development build
> for 37 h 12 min on a personal pump; the field report is
> [issue #4](https://github.com/russoturisto2026-create/apex-trio-kit/issues/4). It is a single
> self-experiment, not a clinical study, and it does not prove the system safe. The original
> upstream warning still applies.
```

Then include these sections:

1. **What this is** — independent Swift port of the Apex driver; Apex TruCare III protocol
   4.10–4.12; the core is a plain Swift package; Trio integration is experimental.
2. **Features present on `dev`** — core protocol, Bluetooth link, pump manager, pairing, pump screen,
   bolus/basal, suspend/resume, alarms, low reservoir, settings, pump image. Verify each item against
   `dev`; remove any item that is not present. Do not advertise the unmerged
   `feat/pump-screen-low-reservoir` change as shipped.
3. **Architecture** — `Sources/ApexCore` (protocol, accounting, host protocols),
   `Sources/ApexBluetooth` (CoreBluetooth link), `ApexKit` (LoopKit pump manager, store, alerts),
   `ApexKitUI` (pairing and pump screens), `ApexKitPlugin` (Loop plugin wrapper).
4. **Requirements** — Swift 5.9+; iOS 15+/macOS 12+ for the core package; Xcode 27 for the checked-in
   project; Trio for integration.
5. **Build and test** — include:
   ```bash
   swift build
   swift test
   ```
   and:
   ```bash
   xcodebuild -project ApexKit.xcodeproj -scheme ApexCoreTests \
     -destination 'platform=iOS Simulator,name=iPhone 17,OS=27.0' test
   ```
6. **Trio integration status** — experimental, not merged, no promise of upstream acceptance. The
   development harness is the maintainer's Trio fork branch `trio-apex-xcodeproj`; it is not a clean
   PR branch. CI runs `ApexReservoirTests` and `ApexPumpAlarmTests` against that harness.
7. **CI** — badge:
   `https://github.com/1paulpo1/apex-trio-kit/actions/workflows/test.yml/badge.svg?branch=dev`;
   describe core Linux, core macOS, Xcode 27 core, and Trio integration.
8. **Upstream and maintainership** — link the original repository
   `https://github.com/russoturisto2026-create/apex-trio-kit`, the protocol repository
   `https://github.com/russoturisto2026-create/apex-trucare-III-protocol`, and issue #4. State that
   upstream PRs #1–#3 were closed without merge; this fork is independent; coordination is welcome
   through the upstream issue tracker.
9. **Credits** — explicit thanks to `russoturisto2026-create` for the reverse engineering and the
   original codebase.
10. **License** — AGPL-3.0; link `LICENSE`; link `DISCLAIMER.md`. State that Trio is MIT and that a
    future Trio integration must resolve the license question with the Trio maintainers. Do not
    imply that Trio has accepted this fork.

Do not include the old Russian section. Do not claim clinical validation, official Trio status,
upstream approval, or general safety. Do not say "not tested on a pump".

- [ ] **Step 2: Check for Russian text and banned claims**

Run:

```bash
rg -n '\p{Cyrillic}' README.md || true
rg -n 'not tested on a pump|is an official Trio|approved by Trio|safe for general use' README.md || true
rg -n 'feat/pump-screen-low-reservoir' README.md || true
```

Expected: no Cyrillic matches; no banned phrases; no unmerged feature branch named as shipped. The
honest phrase "Not clinically validated" is allowed. Compare the feature list against the code on
`dev`; remove any item that is not present.

- [ ] **Step 3: Check the required links**

Run:

```bash
rg -n 'issue/4|apex-trucare-III-protocol|russoturisto2026-create|actions/workflows/test.yml|LICENSE|DISCLAIMER' README.md
```

Expected: all required links are present.

- [ ] **Step 4: Stop for README review**

Show the user `README.md` and the diff. Do not push. Wait for explicit approval. If the user requests
changes, revise the README, rerun Steps 2–3, and show it again.

- [ ] **Step 5: Commit the approved README**

Only after approval, run:

```bash
git add README.md
git diff --cached --check
git commit -m "docs: rewrite README for the independent fork"
```

---

### Task 5: Push and make CI green

**Files:**
- No file changes unless CI exposes a defect.

**Interfaces:**
- Consumes: local `dev` and `feat/pump-screen-low-reservoir`; public SyaiKit ref from Task 2.
- Produces: pushed `dev` and `feat/pump-screen-low-reservoir`; a green `test` workflow on `dev`.

- [ ] **Step 1: Preflight the local state**

Run:

```bash
git status --short
git branch -vv
git log --oneline --decorate -8
```

Expected: clean tree; current branch `dev`; `feat/pump-screen-low-reservoir` exists; the README is
approved and committed; no `main` commit is being prepared.

- [ ] **Step 2: Push the approved branches**

Run:

```bash
git push -u origin dev
git push -u origin feat/pump-screen-low-reservoir
```

Expected: remote `dev` and remote `feat/pump-screen-low-reservoir`. The `dev` push triggers CI. The
feature-branch push does not trigger the workflow because the push filter is `dev` and `main` only.
Do not push `main` or Trio.

- [ ] **Step 3: Watch the workflow**

Run:

```bash
gh run list --repo 1paulpo1/apex-trio-kit --workflow test.yml --branch dev --limit 3
sleep 10
RUN_ID=$(gh run list --repo 1paulpo1/apex-trio-kit --workflow test.yml --branch dev --limit 1 --json databaseId --jq '.[0].databaseId // empty')
test -n "$RUN_ID"
gh run watch "$RUN_ID" --repo 1paulpo1/apex-trio-kit --exit-status
```

Expected: all four jobs pass. Record the run URL for the final report.

- [ ] **Step 4: Handle a failure**

If a core or Xcode job fails, inspect the failed log:

```bash
gh run view "$RUN_ID" --repo 1paulpo1/apex-trio-kit --log-failed
```

Fix only the CI or configuration cause, commit with a focused message, and push `dev` again. Do not
change product behavior to make a CI job pass.

If `trio-integration` fails, determine whether the failure is in ApexKit, SyaiKit, or the Trio
harness. Fix ApexKit failures. Do not edit the Trio repository or disable the integration job
silently. If the harness cannot run without Trio changes, stop and report the exact failure. If the
user approves the design's fallback, make `trio-integration` manual-only, document the limitation in
the README, and rerun the core/Xcode jobs; do not change Trio.

- [ ] **Step 5: Confirm the final dev run**

Run:

```bash
gh run list --repo 1paulpo1/apex-trio-kit --workflow test.yml --branch dev --limit 1
```

Expected: the latest `dev` run is green. Do not merge the UI branch and do not open a PR.

---

### Task 6: Prune branches, switch the default, and protect the branches

**Files:**
- No file changes.
- Git refs and GitHub repository settings.

**Interfaces:**
- Consumes: green `dev` CI; public remote branches; stale local `origin/*` refs.
- Produces: `dev` as default; `main` and `dev` protected from force pushes and deletions; stale refs removed; backup tags preserved.

- [ ] **Step 1: Preserve the two stale tips**

Run:

```bash
git tag backup/bolus-pairing-7821d1b 7821d1b
git tag backup/feat-pump-image-57cf20a 57cf20a
git show-ref --tags | rg 'backup/(bolus-pairing|feat-pump-image)'
```

Expected: both tags point at the intended commits.

- [ ] **Step 2: Prune stale remote-tracking refs**

Run:

```bash
git fetch --prune origin
git branch -r
```

Expected: `origin/main`, `origin/dev`, `origin/feat/pump-screen-low-reservoir`, and (until Step 3)
`origin/feat/apexkit-xcodeproj`; the eight stale refs are gone.

- [ ] **Step 3: Delete the retired remote feature branch**

Run:

```bash
git push origin --delete feat/apexkit-xcodeproj
git fetch --prune origin
git branch -r
```

Expected: the remote branch and its remote-tracking ref are gone. Keep the local worktree and local
`feat/apexkit-xcodeproj` branch until the untracked nested `ApexKit/` directory is explicitly
cleared. Do not remove the worktree in this pass.

- [ ] **Step 4: Set `dev` as the default branch**

Run:

```bash
gh repo edit 1paulpo1/apex-trio-kit --default-branch dev
gh repo view 1paulpo1/apex-trio-kit --json defaultBranchRef --jq '.defaultBranchRef.name'
```

Expected: `dev`.

- [ ] **Step 5: Protect `main` and `dev` without requiring a PR**

Run once for `main`, then once for `dev`:

```bash
gh api --method PUT repos/1paulpo1/apex-trio-kit/branches/main/protection --input - <<'JSON'
{
  "required_status_checks": null,
  "enforce_admins": true,
  "required_pull_request_reviews": null,
  "restrictions": null,
  "allow_force_pushes": false,
  "allow_deletions": false
}
JSON
```

```bash
gh api --method PUT repos/1paulpo1/apex-trio-kit/branches/dev/protection --input - <<'JSON'
{
  "required_status_checks": null,
  "enforce_admins": true,
  "required_pull_request_reviews": null,
  "restrictions": null,
  "allow_force_pushes": false,
  "allow_deletions": false
}
JSON
```

Expected: both branches reject force pushes and deletions; direct pushes remain allowed; no PR or
required-check gate is added.

- [ ] **Step 6: Verify the protection settings**

Run:

```bash
gh api repos/1paulpo1/apex-trio-kit/branches/main/protection --jq '{force_push: .allow_force_pushes.enabled, deletions: .allow_deletions.enabled, pr_reviews: .required_pull_request_reviews}'
gh api repos/1paulpo1/apex-trio-kit/branches/dev/protection --jq '{force_push: .allow_force_pushes.enabled, deletions: .allow_deletions.enabled, pr_reviews: .required_pull_request_reviews}'
```

Expected: `force_push: false`, `deletions: false`, `pr_reviews: null` for both.

- [ ] **Step 7: Re-run CI after deleting the old remote feature branch**

Run:

```bash
gh workflow run test.yml --ref dev
sleep 10
RUN_ID=$(gh run list --repo 1paulpo1/apex-trio-kit --workflow test.yml --branch dev --limit 1 --json databaseId --jq '.[0].databaseId // empty')
test -n "$RUN_ID"
gh run watch "$RUN_ID" --repo 1paulpo1/apex-trio-kit --exit-status
```

Expected: green. This proves the Trio harness can still resolve the ApexKit submodule pin
`90d956f` after the old remote feature branch is deleted.

If the Trio checkout fails because `90d956f` is no longer reachable, create a public backup tag and
rerun:

```bash
git tag backup/apexkit-submodule-90d956f 90d956f
git push origin backup/apexkit-submodule-90d956f
gh workflow run test.yml --ref dev
```

Document the extra tag in the final report.

---

### Task 7: Final verification

**Files:**
- No changes.

**Interfaces:**
- Consumes: all prior tasks.
- Produces: a clean local repository and a verified public state.

- [ ] **Step 1: Commit plan tracking updates, if any**

If the plan file has checkbox edits, commit them as a docs-only commit:

```bash
git add -f Docs/superpowers/plans/2026-12-08-apexkit-cleanup.md
git commit -m "docs: update cleanup plan"
```

- [ ] **Step 2: Verify the local repository**

Run:

```bash
git status --short
git branch -vv
git branch -r
git tag --list 'backup/*'
git log --oneline --decorate -8
```

Expected: clean tree; `dev` current; `main`, `dev`, and `feat/pump-screen-low-reservoir` present;
stale remote refs gone; backup tags present; old worktree untouched.

- [ ] **Step 3: Verify the public repository**

Run:

```bash
gh repo view 1paulpo1/apex-trio-kit --json defaultBranchRef,url
gh run list --repo 1paulpo1/apex-trio-kit --workflow test.yml --branch dev --limit 1
```

Expected: default branch `dev`; latest CI run green; no Trio PR and no `main` push.

- [ ] **Step 4: Verify the README**

Run:

```bash
rg -n '\p{Cyrillic}' README.md || true
rg -n 'not tested on a pump|is an official Trio|approved by Trio|safe for general use' README.md || true
rg -n 'feat/pump-screen-low-reservoir' README.md || true
rg -n 'issue/4|LICENSE|DISCLAIMER|actions/workflows/test.yml' README.md
```

Expected: no Cyrillic, no banned claims, no unmerged feature branch named as shipped, all required
links present.

- [ ] **Step 5: Verify the checkpoint commits**

Run:

```bash
PAIRING=$(git log --format=%H --all --grep='^refactor: extract Apex pairing from UI$' -1)
git show --stat --oneline "$PAIRING"
git show --stat --oneline feat/pump-screen-low-reservoir
```

Expected: the pairing-extraction commit contains exactly the three pairing paths; the UI commit
contains exactly `ApexPumpScreen.swift`.

- [ ] **Step 6: Report the result**

Report:

- Pairing-extraction commit hash and UI commit hash;
- pushed `dev` and feature-branch commits;
- latest CI run URL and job conclusions;
- default branch;
- backup tags;
- confirmation that `main` was not pushed, no Trio PR was opened, and the old worktree remains;
- any CI limitation or fallback tag.
