# Apex TruCare III for Trio

Swift driver for the Apex TruCare III insulin pump, built for Trio. This is an independent fork of
[russoturisto2026-create/apex-trio-kit](https://github.com/russoturisto2026-create/apex-trio-kit).

> **NOT CLINICALLY VALIDATED**
> This software controls an insulin pump. **DO NOT USE IT** for diabetes management. It has not been reviewed by any regulator and is intended for testing and development only.
> Read [DISCLAIMER.md](DISCLAIMER.md) before building or using anything from this repository.


## What this is

This repository is an independent Swift port of the Apex pump driver from
[aaps-apex-driver](https://github.com/russoturisto2026-create/aaps-apex-driver). It targets the Apex TruCare III and protocol versions 4.10 to 4.12 (firmware 1.0.6.25 to 1.1.1.0). The pump protocol is documented at
[apex-trucare-III-protocol](https://github.com/russoturisto2026-create/apex-trucare-III-protocol).

The core is a plain Swift package. The Trio adapter and UI live in this repository; they are not part of Trio. Branches: `dev` is the integration and default branch, `main` is an older snapshot that does not track `dev`, and `feat/*` branches are short-lived.

## Why this exists

**TL;DR:** Apex TruCare III is the only BLE tube pump that is both available and
officially approved in Russia, and it is compatible with Medtronic infusion sets.
For many people in Russia this makes it the only realistic option for starting
modern open-source AID (such as Trio) with minimal financial investment. The
original distributor ships its own proprietary AID with limited CGM support;
this project instead aims to integrate Apex into the mature community ecosystem.

See [DISCLAIMER.md](DISCLAIMER.md) for the origin of this work, its independence from the
manufacturer and distributor, and the limits of what it is.

## Features on `dev`

`dev` is the active integration branch. It is **not a stable release** — see
[Docs/status.md](Docs/status.md) for what has actually been field-tested and
what is still known to be broken.

**Pairing and setup**
- Three-step onboarding: an introduction, a pairing screen that finds the pump by its serial
  before asking for the Bluetooth password (showing the advertisement's signal), and a mandatory
  setup screen.
- Setup step: insulin type (required when the host offers types), heartbeat period, and a
  `Set pump` write that applies the driver's baseline settings.
- The setup step is persisted: a pump paired but not set up stays flagged, the home screen shows
  `Pump setup incomplete`, and the next opening resumes at that step.
- Cancel on any step rolls the whole onboarding back, including forgetting a paired pump.

**Daily use**
- Deliver boluses and manage basal rates, including suspend and resume; the bolus speed can be
  switched between Normal and Slow.
- Speed and blockers (lock, suspend, alarm) are refreshed from the pump right before a bolus, and
  live progress follows the pump to completion.
- See live pump state at a glance: current delivery, reservoir level, battery, connection status,
  and the active alarms with the action each requires.
- Daily statistics and bolus/basal accounting.

**Pump configuration**
- Adjust notifications (alarm signal and duration, low reservoir), display (brightness, screen
  off 15/30/60/180 s, auto power off), language, keypad lock, and heartbeat period.
- Active alarms are listed as they are active and cleared on the pump.

**Data and privacy**
- Serial number and pump password are stored in the iOS Keychain.

**Trio integration**
- LoopKit pump manager with on-disk state persistence.
- `ApexKitPlugin` wrapper for the Loop plugin loader.
- Optional readable trace and deep BLE logging for bench diagnosis, off by default.

**Not yet supported**
- Full pump lock from the app (the pump screen says so).
- Non-alkaline battery gauges: the percent is an alkaline estimate from voltage or bars.
- Extended boluses are written off by the driver's setup on purpose; the pump cannot run a
  standard bolus while one is active.

Internals — protocol layer, Bluetooth link, request/response exchange — are
described in [Architecture](#architecture). Field evidence, open gates, and the
run checklist are in [Docs/status.md](Docs/status.md),
[Docs/roadmap.md](Docs/roadmap.md), and [Docs/validation.md](Docs/validation.md).

## Architecture

| Path | Responsibility |
| --- | --- |
| `Sources/ApexCore` | Protocol, accounting, statistics, clock, exchange, commands, host protocols |
| `Sources/ApexBluetooth` | CoreBluetooth link to the pump |
| `ApexKit` | LoopKit pump manager, on-disk state, host rows, alarms |
| `ApexKitUI` | Onboarding, pump screen and settings |
| `ApexKitPlugin` | Loop plugin wrapper |
| `ApexKit.xcodeproj` | Xcode targets and the core test scheme |

The app-facing side is separated by protocols in `Sources/ApexCore/Host`: the link (`ApexLink`),
the store (`ApexStore`), settings, alerts, and the host's history.

`ApexKit` and `ApexKitPlugin` need LoopKit, so they are built from Trio's workspace. The checked-in
Xcode project also builds the core framework and its tests without Trio.

## Build and test

| Component | Version |
| --- | --- |
| Apex TruCare III firmware | 1.0.6.25 – 1.1.1.0 |
| Pump protocol | 4.10 – 4.12 |
| Trio | the maintainer's Trio fork as a bench harness; pins in [Docs/status.md](Docs/status.md) |
| Swift | 5.9+ |
| iOS / macOS (core package) | 15 / 12+ |
| iOS (Xcode project) | 17.6+ |
| Xcode (checked-in project) | 26.2 or newer |

At `dev` `6f5a069`: `swift test` 588 passing; ApexKitTests 130 passing in a Trio workspace.

Build and test the core package:

```bash
swift build
swift test
```

Build and test the core from the Xcode project:

```bash
xcodebuild -project ApexKit.xcodeproj -scheme ApexCoreTests \
  -destination 'platform=iOS Simulator,name=<iPhone>' test
```

The Trio adapter is not a standalone app. Build it from a Trio workspace with the ApexKit project
checked out at `ApexKit/`. From the Trio checkout root, the adapter/UI model tests run with:

```bash
CI=true xcodebuild test -workspace Trio.xcworkspace -scheme ApexKit \
  -destination 'platform=iOS Simulator,name=<iPhone>,OS=<OS>' \
  -skipPackagePluginValidation -skipMacroValidation -only-testing:ApexKitTests
```

Fill in `<iPhone>` and `<OS>` with your simulator options.

## Trio integration

The driver is **not merged into Trio yet**, and no integration pull request is currently open.
Bench builds run against the maintainer's Trio fork as a test harness — it is not a supported
Trio release. The exact Trio commits, plugin pins, and field-test notes used for the latest bench
build are recorded in [Docs/status.md](Docs/status.md); the gates still open before integration
are in [Docs/roadmap.md](Docs/roadmap.md), and the bench checklist is
[Docs/validation.md](Docs/validation.md).

This repository does not use GitHub Actions. Run the core tests locally with the commands above;
Trio integration requires a Trio workspace and is not part of this repository's automation.

## Upstream and credits

The original project is
[russoturisto2026-create/apex-trio-kit](https://github.com/russoturisto2026-create/apex-trio-kit).

Reverse engineering and the original Apex driver codebase were done by
[russoturisto2026-create](https://github.com/russoturisto2026-create). This fork builds on
that work; `ApexKit` and `ApexKitUI` remain derived from the original project.

Coordination is welcome through the upstream issue tracker. This fork does not speak for the
original author, Trio, or Nightscout.
## License

This repository is licensed under **AGPL-3.0**; see [LICENSE](LICENSE) for the full
text. Trio has also adopted AGPL-3.0 as its license, which keeps the two projects
compatible.
