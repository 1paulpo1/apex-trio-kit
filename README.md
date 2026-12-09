# Apex TruCare III for Trio

Swift driver for the Apex TruCare III insulin pump, built for Trio. This is an independent fork of
[russoturisto2026-create/apex-trio-kit](https://github.com/russoturisto2026-create/apex-trio-kit).

> **Not clinically validated. Not a recommendation for general use.**
>
> A single self-test is documented in
> [issue #4](https://github.com/russoturisto2026-create/apex-trio-kit/issues/4). It is a field report,
> not a clinical study. Current commit pins, CI pins, field-test metrics, and known failure modes are
> in [Docs/status.md](Docs/status.md), which is updated as the project changes.

## What this is

This repository is an independent Swift port of the Apex pump driver from
[aaps-apex-driver](https://github.com/russoturisto2026-create/aaps-apex-driver). It targets the Apex
TruCare III and protocol versions 4.10 to 4.12 (firmware 1.0.6.25 to 1.1.1.0). The pump protocol is
documented at
[apex-trucare-III-protocol](https://github.com/russoturisto2026-create/apex-trucare-III-protocol).

The core is a plain Swift package. The Trio adapter and UI live in this repository; they are not part
of Trio. Branches: `main` stable, `dev` integration, `feat/*` short-lived.

## Features on `dev`

- the `ApexCore` protocol implementation, bolus and basal accounting, daily statistics, pump clock,
  heartbeat reconciliation, request/response exchange, and commands;
- the `ApexBluetooth` link on CoreBluetooth;
- the LoopKit pump manager, on-disk state, host rows, and pump alarm alerts;
- the pairing flow with serial number, password, and insulin type;
- the pump screen with delivery, reservoir, battery, and connection status;
- bolus and basal handling, including suspend and resume;
- pump settings for notifications, low reservoir, display, language, and heartbeat;
- the pump setup flow and the `ApexKitPlugin` wrapper for the Loop plugin loader.

The core has unit tests; CI runs them. The Bluetooth link, Trio adapter, and UI are covered by the
single field report above.

## Architecture

| Path | Responsibility |
| --- | --- |
| `Sources/ApexCore` | Protocol, accounting, statistics, clock, exchange, commands, host protocols |
| `Sources/ApexBluetooth` | CoreBluetooth link to the pump |
| `ApexKit` | LoopKit pump manager, on-disk state, host rows, alarms |
| `ApexKitUI` | Pairing screen and pump screen |
| `ApexKitPlugin` | Loop plugin wrapper |
| `ApexKit.xcodeproj` | Xcode targets and the core test scheme |

The app-facing side is separated by protocols in `Sources/ApexCore/Host`: the link (`ApexLink`), the
store (`ApexStore`), settings, alerts, and the host's history.

`ApexKit` and `ApexKitPlugin` need LoopKit, so they are built from Trio's workspace. The checked-in
Xcode project also builds the core framework and its tests without Trio.

## Build and test

Requirements:

- Swift 5.9 or newer for the Swift package.
- The core package supports iOS 15 and macOS 12 or newer.
- Xcode 26.2 or newer for the checked-in Xcode project; its app targets use an iOS 17.6 deployment target.

Build and test the core package:

```bash
swift build
swift test
```

Build and test the core from the Xcode project:

```bash
xcodebuild -project ApexKit.xcodeproj -scheme ApexCoreTests \
  -destination 'platform=iOS Simulator,name=iPhone 17' test
```

The Trio adapter is not a standalone app. Build it from a Trio workspace with the ApexKit project
checked out at `ApexKit/`.

## Trio integration and CI

The Trio integration is not merged. This fork has no Trio pull request open. The development harness
is the maintainer's Trio fork branch `trio-apex-xcodeproj`; it is a test harness, not a clean PR
branch and not a supported Trio release. CI runs the Trio Apex tests against that harness. Commit
pins and CI pins are in [Docs/status.md](Docs/status.md).

[![test](https://github.com/1paulpo1/apex-trio-kit/actions/workflows/test.yml/badge.svg?branch=dev)](https://github.com/1paulpo1/apex-trio-kit/actions/workflows/test.yml?query=branch%3Adev)

The `test` workflow runs core Linux, core macOS, Xcode 26 core, and Trio integration on pushes to
`dev` and `main`, pull requests to those branches, and manual dispatch. Logs are kept as workflow
artifacts.

## Upstream and credits

The original project is
[russoturisto2026-create/apex-trio-kit](https://github.com/russoturisto2026-create/apex-trio-kit).
The upstream pull requests #1 to #3 were closed without merge. The field report is
[issue #4](https://github.com/russoturisto2026-create/apex-trio-kit/issues/4).

The reverse engineering and the original Apex driver codebase are by
[russoturisto2026-create](https://github.com/russoturisto2026-create). This fork builds on that work.
The repository cleanup, CI, README, and the UI branch are changes in this fork; `ApexKit` and
`ApexKitUI` remain derived from the original project.

Coordination is welcome through the upstream issue tracker. This fork does not speak for the
original author, Trio, or Nightscout.

## License

This repository is AGPL-3.0; see [LICENSE](LICENSE). Trio is MIT. This fork is not merged into Trio,
and the license difference has not been resolved with the Trio maintainers.
