# Disclaimer

ApexKit is an independent, unofficial driver for the Apex TruCare III insulin pump. It exists for one reason: people who use this pump with an open-source automated insulin delivery system need a driver, and none was available from a source they control.

**It is not clinically validated. Do not use it for diabetes management.** It has not been reviewed or approved by any regulator and is intended for testing and development only. Read this file in full before building or using anything from this repository.

## Why this driver exists

**The pump.** Apex TruCare III is made by Wuxi Apex Medical (China). It is registered as a medical device in Russia (registration РЗН 2023/21066, 15 September 2023) and is one of the pumps patients there can actually receive through regional diabetes programmes or buy together with a supply of consumables. That status matters: a registered pump is the only kind a doctor may include in an official treatment plan, and the only kind whose consumables are reliably available.

**The gap.** The TruCare III is a modern pump with Bluetooth. It uses infusion sets shared with the Medtronic ecosystem — the manufacturer's Fast Set instructions list compatibility with the TruCare series and with the MiniMed Paradigm MMT-712, MMT-715, MMT-722 and MMT-754 — so those supplies are not a lock-in to one brand. What it lacked was an open integration. The manufacturer's own app and its closed-loop programme are a separate, proprietary path with their own regulatory process and their own list of supported sensors. For a person who wants to run an open-source loop (Trio, AndroidAPS and similar) on the pump they were issued, the choices were: use a different pump, use a pump that is not registered, or have no loop at all.

**This repository.** It is the third option made real: a driver built in the open and documented honestly about what has been tested and what has not, so that a TruCare III owner can use it with a community loop if they choose to. It began as a fork of [apex-trio-kit](https://github.com/russoturisto2026-create/apex-trio-kit); the protocol research and the first driver were done by [russoturisto2026-create](https://github.com/russoturisto2026-create). This fork fixes what broke in the field, reorganises the repository, and writes down the evidence.

**The history.** The path here was not smooth, and it is worth saying so plainly. The protocol was reconstructed independently, from Bluetooth traffic and public research, because no manufacturer specification is available to independent developers. Earlier work on an Apex driver in AndroidAPS (PR #3896) was closed after the manufacturer's distributor raised objections about the provenance of the protocol information and the risk to the device's registration. This project takes a different position on what follows from them: the pump is already in people's hands, the information is already public, and the choice is between a closed door and a driver whose limits are written down. **That does not make the driver safe; it makes it auditable.**

## What this software is

- An independent Swift implementation of the driver: a plain Swift package core, a CoreBluetooth link, a LoopKit pump manager, and its own SwiftUI onboarding and pump screens.
- Built and tested locally; field-tested on one pump and one phone only, on the protocol and firmware versions named in `Docs/status.md`. Everything else is implemented and unit-tested, not field-tested.
- Licensed under AGPL-3.0; see `LICENSE`.

## What this software is not

- **Not a medical device**, and not a replacement for the pump's own alarms, the manufacturer's app, or the pump's built-in safety limits.
- **Not a manufacturer specification.** The protocol description this driver builds on comes from independent observation of the pump's Bluetooth traffic and publicly published community research. It is neither a specification from the manufacturer nor the result of any agreement with it. Firmware changes can make observed behaviour misleading, and a driver built on it can misinterpret a response from a firmware version it was never tested against.
- **Not affiliated with, endorsed by, or supported by** Wuxi Apex Medical, Erwin LLC (the distributor in Russia), the manufacturer's app or closed-loop programme, Trio, Nightscout, or the maintainers of the upstream project. The pump's name and model are used only to identify the device this code is meant to talk to.

## Risks you accept by using it

1. **"As is".** The code is provided without warranty of any kind, express or implied, including but not limited to warranties of operability, safety, accuracy, fitness for a particular purpose and freedom from defects.
2. **Closed-loop risk.** Automated insulin delivery can cause severe hypoglycaemia or diabetic ketoacidosis if it misbehaves. Do not rely on this software as the only means of insulin delivery.
3. **Own work.** The driver was developed from the authors' own observations and from information obtained legitimately from open sources; the protocol description is published at https://github.com/russoturisto2026-create/apex-trucare-III-protocol. Its algorithms were developed independently and not copied from manufacturer software or specifications. The fork builds on the upstream open-source code and protocol research credited in [README.md](README.md).
4. **Limitation of liability.** To the maximum extent permitted by applicable law, the authors and contributors shall not be liable for any damage, direct or indirect, including harm to health or life, arising from the use of, or the inability to use, this code.
5. **Independence.** Nothing here is a statement on behalf of the manufacturer or the distributor, and nothing here speaks for Trio, Nightscout or the upstream project.
6. **Your responsibility.** You are responsible for complying with the laws and regulations that apply to you and with the terms under which your pump was supplied. Nothing in this repository asks anyone to break them or to act against the manufacturer's or distributor's instructions. No warranty of legality, availability, or fitness for a particular use is given.

## Where to look next

- [README.md](README.md) — what is built and how to build it.
- [Docs/status.md](Docs/status.md) — field evidence, current pins, open gates and known issues.
- [Docs/roadmap.md](Docs/roadmap.md) — what has to be proven before integration.
- [Docs/validation.md](Docs/validation.md) — the bench checklist and the run records.
