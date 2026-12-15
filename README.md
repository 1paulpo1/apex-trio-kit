# Apex TruCare III for Trio

Swift driver for the Apex TruCare III insulin pump, built for Trio. This is an independent fork of
[russoturisto2026-create/apex-trio-kit](https://github.com/russoturisto2026-create/apex-trio-kit).

> **Not clinically validated. Not a recommendation for general use.**
>
> A single self-test is documented in
> [issue #4](https://github.com/russoturisto2026-create/apex-trio-kit/issues/4). It is a field report,
> not a clinical study. Current commit pins, field-test metrics, and known failure modes are in
> [Docs/status.md](Docs/status.md), which is updated as the project changes.

Current state (2026-12-15): `dev` is the integration and GitHub default branch; local `dev` is
ahead of `origin/dev` and has not been pushed as a release. Field evidence, current pins, and
open verification gates are summarized in status.md.

## What this is

This repository is an independent Swift port of the Apex pump driver from
[aaps-apex-driver](https://github.com/russoturisto2026-create/aaps-apex-driver). It targets the Apex
TruCare III and protocol versions 4.10 to 4.12 (firmware 1.0.6.25 to 1.1.1.0). The pump protocol is
documented at
[apex-trucare-III-protocol](https://github.com/russoturisto2026-create/apex-trucare-III-protocol).

The core is a plain Swift package. The Trio adapter and UI live in this repository; they are not part
of Trio. Branches: `dev` is the integration and default branch, `main` is an older snapshot that
does not track `dev`, and `feat/*` branches are short-lived.

## Features on `dev`

- the `ApexCore` protocol implementation, bolus and basal accounting, daily statistics, pump clock,
  heartbeat reconciliation, request/response exchange, and commands;
- the `ApexBluetooth` link on CoreBluetooth;
- the LoopKit pump manager, on-disk state, host rows, and pump alarm alerts;
- the pairing flow with serial number, password, and insulin type;
- the pump screen with delivery, reservoir, battery, connection, and active-alarm status;
- bolus and basal handling, including suspend and resume;
- pump settings for notifications, low reservoir, display, language, and heartbeat;
- the pump setup flow and the `ApexKitPlugin` wrapper for the Loop plugin loader.

The core has 580 SwiftPM tests; run them locally with `swift test`. The Trio adapter and pump-screen
model have 90 ApexKitTests in a Trio workspace (see below). On-device behavior of the Bluetooth link
and driver is covered by the field logs summarized in Docs/status.md.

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
checked out at `ApexKit/`. From the Trio checkout root, the adapter/UI model tests run with:

```bash
CI=true xcodebuild test -workspace Trio.xcworkspace -scheme ApexKit \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro,OS=18.6' \
  -skipPackagePluginValidation -skipMacroValidation -only-testing:ApexKitTests
```

## Trio integration

The driver integration is not merged into Trio yet, and no integration pull request is open. Bench
builds use the maintainer's Trio fork as a test harness, not as a supported Trio release; the pins
used for the latest bench build and the field-test notes are in [Docs/status.md](Docs/status.md).

This repository does not use GitHub Actions. Run the core tests locally with the commands above;
Trio integration requires a Trio workspace and is not part of this repository's automation.

## Upstream and credits

The original project is
[russoturisto2026-create/apex-trio-kit](https://github.com/russoturisto2026-create/apex-trio-kit).
The upstream pull requests #1 to #3 were closed without merge. The field report is
[issue #4](https://github.com/russoturisto2026-create/apex-trio-kit/issues/4).

The reverse engineering and the original Apex driver codebase are by
[russoturisto2026-create](https://github.com/russoturisto2026-create). This fork builds on that work.
The repository cleanup, README, and UI changes are in this fork; `ApexKit` and `ApexKitUI` remain
derived from the original project.

Coordination is welcome through the upstream issue tracker. This fork does not speak for the
original author, Trio, or Nightscout.

## License

This repository is AGPL-3.0; see [LICENSE](LICENSE). Trio is MIT. Trio has accepted AGPL-3.0 for
this integration ([nightscout/Trio#1840](https://github.com/nightscout/Trio/pull/1840)).
