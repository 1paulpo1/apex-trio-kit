# Roadmap

Work is organized as gates. A gate closes when the evidence is recorded in `Docs/validation.md`
or `Docs/status.md`, not when the code lands.

| Gate | State | Closes when |
| --- | --- | --- |
| G0. License | Done | Trio adopted AGPL-3.0 ([nightscout/Trio#1840](https://github.com/nightscout/Trio/pull/1840)), so the fork and Trio share a compatible license for this integration. |
| G1. Documentation baseline | Done | README, status, validation, and this file describe the same tested state, pins, and open gates. |
| G2. Device capture | Open | The readable APXT trace check passed on 2026-12-16. Deep BLE logging passes the capture checks in `Docs/validation.md` §2 on a device build from the recorded pin set, including an untruncated full-size frame and byte-exact TX hex. |
| G3. Regression proof | Open | The 2.025 U bolus-pairing case is exercised on a pump with the accounting outcome recorded. An on-pump bolus-speed change between heartbeats no longer ends live progress early. The CodeFault self-heal is either field-proven by a real occurrence or explicitly accepted in the PR description as replay-tested only. |
| G4. Current-build soak | Open | One continuous closed-loop run on a single named ApexKit/Trio pin set completes with the pass conditions in `Docs/validation.md` §4. |
| G5. Protocol coverage | Open | Firmware/protocol 4.10 and 4.11 have bench evidence, or the documented support claim narrows to the field-tested 4.12 until they do. |
| G6. Trio PR package | Not started | Clean submodule pin in a Trio integration branch, both test suites green, known limitations and open gates stated in the PR description. |

G2, G3, and G4 can share one bench period. G5 decides what the README is allowed to claim. G6
starts only after G2–G5 have recorded outcomes, including outcomes that say "accepted risk".
