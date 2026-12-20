# Skybridge

A native macOS workspace shared by a person and a screen-driven agent. The task is the
workspace and the screen is the interface: evidence, purpose and the last verified step
stay put while apps come and go. "Skybridge" is an internal codename.

The reasoning is in [reports/Skybridge final plan.md](<reports/Skybridge final plan.md>).
The mock-up trials in [mockups/](mockups/) have not been run, so nothing here is evidence
that the design helps. This code covers tiers 1 and 2 of the plan (show and navigate).

## Build

    swift build
    swift test
    swift run Skybridge          # quick run, no bundle
    scripts/make-app.sh          # dist/Skybridge.app, signed

Requires macOS 14 or later and Xcode 26. Screen Recording and Accessibility grants are tied
to the code signature, so use the signed bundle when testing capture or focus evidence.

## Layout

| Target | Owns |
|---|---|
| `SkybridgeCore` | Domain model, callsigns, status states, plan card, privacy policy, command gate, protocols, the shared `WorkspaceStore`. No UI. |
| `SkybridgeMap` | Map view: window discovery, task grouping, thumbnails, Curated and Full Map capture. |
| `SkybridgeLenses` | Compare view: readable excerpts with source, location and capture time. |
| `SkybridgeNavigation` | Work view: callsign activation, status strip, plan card. |
| `Skybridge` | The app shell hosting the three views and the command field. |

Feature targets depend on the core only, never on each other. The shell calls each
feature's `install(into:)` and hosts its views.

## Rules that hold everywhere

1. **Source content never triggers a command.** Window titles, page text and excerpts are
   `UntrustedText`. Every command goes through `CommandGate`, which refuses the
   `.sourceContent` origin, and acting services take an `AuthorizedCommand` that only the
   gate can create.
2. **Skybridge never synthesizes input.** No `CGEvent` posting, no key or pointer events.
   Edits happen in the real app, by the person or the agent.
3. **Callsigns are never renumbered or reused.**
4. **Aliases by default.** Pixels need explicit per-source consent; excluded apps can never
   be opted in; imagery lives in memory only and is purged on stop, lock and sleep.
5. **The status strip has exactly four states** and "active" is reachable only through
   `StatusState.active(target:evidence:now:)`. Unknown is a valid answer.
