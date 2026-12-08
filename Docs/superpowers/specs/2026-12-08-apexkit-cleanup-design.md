# ApexKit repository cleanup design

Date: 2026-12-08
Status: approved

This design covers repository cleanup only. It does not start a Trio pull request, change the Trio
repository, update the Trio submodule pointer, or negotiate licensing.

## Intent

Make ApexKit a clean, publicly understandable, development-ready repository while preserving the
current work. The project is an independent fork that may later become a Trio integration, but the
Trio PR is explicitly out of scope for this pass.

The cleanup has four parts:

- checkpoint the current uncommitted work;
- establish `main` / `dev` / `feat/*`;
- make CI green and useful enough to run the slow Trio integration tests;
- rewrite the README for a public, independent AGPL fork.

## Goals

- Keep `main` as the stable branch.
- Turn the current `refactor/apexkit-layout` branch into `dev`, the integration branch.
- Use short-lived `feat/*` branches from `dev`.
- Preserve the existing Task 3 pairing extraction and the user's `ApexPumpScreen` change as separate
  commits, without mixing them.
- Remove stale remote-tracking branches and retire `feat/apexkit-xcodeproj` after `dev` is green.
- Make CI run core tests and the existing Trio Apex integration tests on GitHub-hosted runners.
- Rewrite `README.md` in English for a public audience, with clear fork status, current capabilities,
  build/test instructions, Trio integration status, CI, attribution and AGPL licensing.
- Leave product behavior, target graph, public API, `Package.swift`, `Sources/ApexCore`,
  `Sources/ApexBluetooth`, `ApexKitPlugin` and `Tests/ApexCoreTests` unchanged.

## Non-goals

- No Trio pull request, Trio branch cleanup or Trio submodule pointer update.
- No license change, relicensing, license negotiation or claim that Trio has accepted the project.
- No change to pump protocol, dosing, alerts, persistence, UI behavior or public API.
- No rewrite of historical `Docs/` plans, analyses or specs.
- No deletion of the old worktree's untracked nested `ApexKit/` directory without separate approval.
- No local integration-test runs. The local machine is not used for the 5–7 minute Trio suite; CI is.

## Current state

- Remote: `1paulpo1/apex-trio-kit`, a public fork of `russoturisto2026-create/apex-trio-kit`.
- Live remote branches: `main` and `feat/apexkit-xcodeproj`.
- `refactor/apexkit-layout` is 39 commits ahead of `main` and 4 ahead of
  `feat/apexkit-xcodeproj`; it has no remote counterpart.
- Eight local `origin/*` refs no longer exist on the remote.
- The old worktree at `/Users/paul/.apex-worktrees/2026-12-06-apexkit-xcodeproj` contains an untracked
  nested `ApexKit/` repository. It is not part of this cleanup.
- The working tree contains Task 3 (`ApexPumpManager+Pairing.swift`, `ApexPumpManager+UI.swift`,
  `ApexKit.xcodeproj/project.pbxproj`) and the user's `ApexPumpScreen.swift` change.
- CI workflow `.github/workflows/test.yml` runs on every push. Core Linux and macOS jobs work; the
  `xcode-core` job fails because it runs on `macos-26` with Xcode 26 while the project uses Xcode 27
  project format (`objectVersion = 110`).
- There is no PR trigger, branch protection, concurrency or Trio integration job.

## Approaches considered

### Branch model

- **A. Rename the current branch to `dev` (chosen).** Keeps the complete integration history and
  matches the requested model with the least churn.
- **B. Create `dev` from `main` and merge or cherry-pick the current work.** Cleaner in theory, but
  duplicates history and creates avoidable conflicts.
- **C. Keep `refactor/apexkit-layout` and add `dev` later.** Rejected: it preserves the confusing
  branch name and does not meet the requested model.

### CI

- **A. Core CI plus a Trio integration job (chosen).** Fixes the existing failure and removes the
  slow integration suite from the local machine.
- **B. Core CI only.** Cheaper, but does not solve the problem that motivated the cleanup.
- **C. Add the integration workflow to the Trio repository.** Rejected for this pass: it changes a
  second repository and is closer to PR work.

### README

- **A. Full public project page (chosen).** The repository is public and intended to support a later
  Trio PR, so the README must explain status, capabilities, build, integration, provenance and
  licensing.
- **B. Minimal developer notes.** Rejected: insufficient for a public fork.
- **C. Keep English and Russian sections.** Rejected: the requested README is English-only.

### Branch cleanup

- **A. Conservative cleanup (chosen).** Prune refs that no longer exist remotely, keep backup tags,
  retire the old feature branch after `dev` is green, and leave the old worktree until its untracked
  directory is explicitly cleared.
- **B. Delete everything not named `main`, `dev` or `feat/*` immediately.** Rejected: risks losing
  the only copy of old work.
- **C. No cleanup.** Rejected: leaves the repository confusing.

## Chosen design

### 1. Checkpoint the current work

1. Commit Task 3 on the current branch with the existing intended message
   `refactor: extract Apex pairing from UI`. The code was already built locally; integration tests
   have not run and will be verified by CI.
2. Rename `refactor/apexkit-layout` to `dev` locally.
3. Create `feat/pump-screen-low-reservoir` from `dev` and commit the user's `ApexPumpScreen.swift`
   change separately. Do not merge it into `dev` in this pass; it is a reviewable feature branch.
4. The one-time push approval covers `dev` and `feat/pump-screen-low-reservoir`; no `main` or Trio
   push is part of this pass. The SyaiKit publish is separately approved in the resolved decisions.

### 2. Branch model and cleanup

- `main`: stable; not changed in this pass.
- `dev`: integration branch; receives cleanup, CI and completed feature branches.
- `feat/*`: short-lived branches from `dev`; merge into `dev` after CI.
- Before pruning, create backup tags for the two stale tips not covered by the existing backup tags:
  `backup/bolus-pairing-7821d1b` and `backup/feat-pump-image-57cf20a`.
- Run `git fetch --prune origin` to remove the eight stale remote-tracking refs and refresh
  `origin/feat/apexkit-xcodeproj`.
- After `dev` is green, delete the remote `feat/apexkit-xcodeproj` branch. Keep the local worktree and
  local branch until the untracked nested `ApexKit/` directory is explicitly cleared.
- Keep the `backup/build-trio-all-20b993c` and `backup/feat-suspend-42f13bf` tags until the new branch
  model has been verified; deleting them is a later decision.

### 3. CI

Replace the current workflow behavior with:

- Triggers: `push` to `dev` and `main`, `pull_request` to `dev` and `main`, and `workflow_dispatch`.
- Concurrency: one run per workflow/ref, cancel superseded runs.
- Permissions: `contents: read`.
- `core-linux`: `ubuntu-latest`, `swift build --build-tests`, `swift test`, upload logs.
- `core-macos`: `macos-26`, `swift test`, upload logs.
- `xcode-core`: `xcode-27`, select Xcode 27.0, build and test the `ApexCore`/`ApexCoreTests` schemes
  on an available iOS 27 simulator.
- `trio-integration`: `xcode-27`, checkout `1paulpo1/Trio` at the development branch
  `trio-apex-xcodeproj`, overlay the current ApexKit checkout into `Trio/ApexKit`, and run:
  - `TrioTests/ApexReservoirTests`
  - `TrioTests/ApexPumpAlarmTests`

  This is a development check, not a PR check. The Trio branch is only a test harness; it is not
  changed or cleaned in this pass.
- Add timeouts and keep failure logs as artifacts.
- Do not run the integration job on every `feat/*` push; it runs on `dev`/`main` pushes, PRs and
  manual dispatch.

The first CI run may need adjustment for simulator names, package resolution or Trio submodule
state. That adjustment is part of the CI work, not a product change.

The published Trio branch pins `SyaiKit` at `344752c`, which is absent from the public
`1paulpo1/SyaiKit` remote. The cleanup will publish that existing commit to `1paulpo1/SyaiKit`
(fast-forward `ru-backend` if possible, otherwise a dedicated ref) without changing SyaiKit code, so
the integration job can run. This is the only action outside ApexKit.

### 4. README

Rewrite `README.md` in English only, with this structure:

1. Title and one-line description.
2. Status and safety callout: experimental independent fork; maintainer self-tested; not clinically
   validated; not a recommendation for general use; link to
   https://github.com/russoturisto2026-create/apex-trio-kit/issues/4.
3. What the project is: Apex TruCare III protocol 4.10–4.12, Swift core, Trio integration.
4. Features present on `dev`: core protocol, Bluetooth link, pump manager, pairing, pump screen,
   bolus/basal, suspend/resume, alarms, low reservoir, reservoir on the home screen, settings, pump
   image. Verify each item against `dev`; do not advertise the unmerged
   `feat/pump-screen-low-reservoir` change as shipped.
5. Architecture: `ApexCore`, `ApexBluetooth`, `ApexKit`, `ApexKitUI`, `ApexKitPlugin`.
6. Requirements and build/test commands.
7. Trio integration status: experimental, not merged, no promise of upstream acceptance.
8. CI: badge and what each job covers.
9. Upstream and maintainership: independent fork; original author; original repository; protocol
   repository; issue/PR history; invitation to coordinate if the original author wants to.
10. Credits: explicit thanks to `russoturisto2026-create` for reverse engineering and the original
    codebase.
11. License: AGPL-3.0 and `DISCLAIMER.md`.

Do not claim the project is official, approved by Trio, or safe for general use.

### 5. Repository settings

After the workflow is green:

- Protect `main` and `dev` from force pushes and deletions.
- Do not require a pull request or required status checks in this pass: the maintainer works solo and
  `dev` receives direct pushes. Revisit when there is a second maintainer.
- Treat `trio-integration` as advisory until it is stable; do not make it a required check.
- Set `dev` as the default branch for now. `main` remains stable and keeps its current history; after
  a later release, `main` can become the default again.
- Do not change issues, projects or repository description in this pass unless separately requested.

## Resolved decisions

1. **Trio integration harness.** Publish the existing SyaiKit commit `344752c` to
   `1paulpo1/SyaiKit` without changing code. Use a fast-forward of `ru-backend` if possible;
   otherwise publish a dedicated ref that contains the commit. This makes the Trio integration job
   possible and is the only action outside ApexKit.
2. **Public front page.** Make `dev` the default branch for now. `main` stays stable and unchanged;
   the public front page shows the new README and CI from `dev`.
3. **Push approval.** One-time approval is granted for cleanup pushes to `dev` and
   `feat/pump-screen-low-reservoir` during this pass. No PR, merge, `main` push or Trio push is
   implied. The SyaiKit publish in decision 1 is separately approved.

## Verification

- `git diff --check` and clean `git status` after each checkpoint.
- Task 3 commit contains only the pairing extraction and its project-file update.
- The UI commit contains only `ApexPumpScreen.swift`.
- CI is green for core Linux, core macOS, Xcode core and Trio integration on `dev`.
- The README contains no Russian text, no unsupported safety claims and no claim of Trio acceptance.
- `dev` is the default branch and `main` still points at the stable history.
- The pinned SyaiKit commit is reachable from a public ref.
- `git branch -vv` and `git branch -r` show the intended `main` / `dev` / `feat/*` model; stale
  remote-tracking refs are gone.
- The old worktree and its untracked directory remain untouched.
- No local integration tests are run.

## Risks

- The AGPL/MIT question is unresolved for a future Trio PR. The README must describe the fork and
  license honestly and must not imply that Trio has accepted it.
- The `xcode-27` runner label may behave differently from the local Xcode 27 installation; the first
  CI run may need simulator or package-resolution fixes.
- The Trio integration overlay may fail because the development branch is mixed with Syai/SiBionics
  and is behind upstream. The job is a development harness; if it cannot be made reliable without
  changing Trio, fall back to core CI and document the limitation rather than changing the Trio repo.
- Publishing SyaiKit `344752c` changes a public ref in a fourth repository. Prefer a fast-forward or
  a dedicated ref; do not force-push or rewrite SyaiKit history.
- Renaming the current branch, pushing `dev`, and switching the default branch change the remote
  layout; do it only after the local checkpoint and with the approved one-time push.
- The old worktree contains untracked work. Do not remove it as part of branch pruning.

## Out of scope

- Trio PR preparation, clean Trio PR branch, submodule pointer update and license negotiation.
- Upstream author contact or maintainership agreement.
- Source refactors, new features, behavior changes or test changes beyond the existing Task 3 and UI
  checkpoint.
- Historical `Docs/` edits.
- SyaiKit code changes; only the existing `344752c` commit is published.
- Pushing `main` or merging `dev` into `main`.
- Deleting backup tags or the old worktree's untracked nested repository.
