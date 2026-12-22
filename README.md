# Apex TruCare III for Trio

Swift driver for the Apex TruCare III insulin pump, built for Trio. This is an independent fork of
[russoturisto2026-create/apex-trio-kit](https://github.com/russoturisto2026-create/apex-trio-kit).

> **NOT CLINICALLY VALIDATED**
> This software controls an insulin pump. **DO NOT USE IT** for diabetes management. It has not
> been reviewed or approved by any regulator and is intended for testing and development only.
> Read [DISCLAIMER.md](DISCLAIMER.md) before building or using anything from this repository.

## Contents

- [What this is](#what-this-is)
- [Why this exists](#why-this-exists)
- [Features on `dev`](#features-on-dev)
- [Screenshots](#screenshots)
- [Architecture](#architecture)
- [Build and test](#build-and-test)
- [Trio integration](#trio-integration)
- [Upstream and credits](#upstream-and-credits)
- [License](#license)

## What this is

The driver targets the Apex TruCare III and protocol versions 4.10 to 4.12 (firmware 1.0.6.25 to
1.1.1.0). The protocol description is at
[apex-trucare-III-protocol](https://github.com/russoturisto2026-create/apex-trucare-III-protocol);
it is an independent reverse-engineering effort, not a manufacturer specification, and may contain
mistakes.

The core is a plain Swift package. The Trio adapter and UI live in this repository; they are not
part of Trio. Branches: `dev` is the integration and default branch, `main` is an older snapshot
that does not track `dev`, and `feat/*` branches are short-lived.

## Why this exists

**TL;DR:** Apex TruCare III is one of the few BLE tube pumps that are both available and
registered in Russia, and it is compatible with Medtronic infusion sets. For many people there,
this makes it a realistic way to start modern open-source AID (such as Trio) at low cost. The
original distributor ships its own proprietary AID with limited CGM support; this project instead
aims to integrate Apex into the mature community ecosystem.

See [DISCLAIMER.md](DISCLAIMER.md) for the origin of this work, its independence from the
manufacturer and distributor, and the limits of what it is.

## Features on `dev`

`dev` is the active integration branch. It is **not a stable release** — see
[Docs/status.md](Docs/status.md) for what has actually been field-tested and
what is still known to be broken.

- **Pairing and setup:** guided onboarding pairs by serial and Bluetooth password, confirms insulin
  type and baseline settings, resumes an unfinished setup, and rolls pairing back on cancel.
- **Daily use:** boluses with Normal or Slow speed, basal, suspend and resume, live pump state,
  active alarms with their required action, and daily statistics.
- **Pump settings:** alarms, low reservoir, display, language, keypad lock, and heartbeat period.
- **Trio integration:** LoopKit pump manager, `ApexKitPlugin`, Keychain-stored secrets, and optional
  trace/deep-BLE logging for bench diagnosis (off by default).

Internals — protocol layer, Bluetooth link, request/response exchange — are
described in [Architecture](#architecture). Field evidence, open gates, and the
run checklist are in [Docs/status.md](Docs/status.md),
[Docs/roadmap.md](Docs/roadmap.md), and [Docs/validation.md](Docs/validation.md).

## Screenshots

Screenshots from SwiftUI previews with demo data:

<p align="center">
  <img src="Docs/screenshots/apex-pump-status.png" width="240" alt="Pump status screen showing delivery, reservoir, battery, and connection">
  <img src="Docs/screenshots/apex-pump-onboarding.png" width="240" alt="Onboarding welcome screen">
  <img src="Docs/screenshots/apex-pump-pairing.png" width="240" alt="Pairing screen with serial number, signal, and Bluetooth password">
</p>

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
| Trio | the maintainer's Trio fork as a bench harness; not a supported release |
| Swift | 5.9+ |
| iOS / macOS (core package) | 15 / 12+ |
| iOS (Xcode project) | 17.6+ |
| Xcode (checked-in project) | 26.2 or newer |

On current `dev`: `swift test` reports 588 passing; `ApexKitTests` in a Trio workspace reports
135 passing.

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
Trio release. Current pins and field-test notes for the latest bench work are recorded in
[Docs/status.md](Docs/status.md); the gates still open before integration are in
[Docs/roadmap.md](Docs/roadmap.md), and the bench checklist is [Docs/validation.md](Docs/validation.md).

This repository does not use GitHub Actions. Run the core tests locally with the commands above;
Trio integration requires a Trio workspace and is not part of this repository's automation.

## Upstream and credits

This fork builds on the work of
[russoturisto2026-create](https://github.com/russoturisto2026-create): the protocol reverse
engineering, the original Apex driver
([aaps-apex-driver](https://github.com/russoturisto2026-create/aaps-apex-driver)), and the original
Swift project
([apex-trio-kit](https://github.com/russoturisto2026-create/apex-trio-kit)). `ApexKit` and
`ApexKitUI` remain derived from that project.

Coordination is welcome through the upstream issue tracker. This fork does not speak for the
original author, Trio, or Nightscout.

## License

This repository is licensed under **AGPL-3.0**; see [LICENSE](LICENSE) for the full
text. Trio has also adopted AGPL-3.0 as its license, which keeps the two projects
compatible.
