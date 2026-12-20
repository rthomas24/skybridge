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

## Try the comparison workflow

Build the app and the separate [fictional fixtures](probes/Fixtures.swift) on macOS.
The fixture script checks that four windows can be created off screen. Launching
the fixtures opens two changing references and two disposable drafts. No trial
data is collected or uploaded by the fixtures.

    scripts/make-app.sh
    scripts/make-fixtures.sh
    open dist/SkybridgeFixtures.app
    open dist/Skybridge.app

1. In **Map**, create a Launch task. Use **Pick a window** for Signed plan and
   Budget revision 3. Assign them and Launch — Internal to the task. Give each
   a distinct alias after checking which window it is. Leave External unchanged.
2. Press ⌘K and enter `compare LP LR`, substituting the actual source callsigns.
   Capture the relevant regions and label them with page and row. Pause one
   counter and check that a saved lens keeps its original capture time.
3. Open the task by its callsign. Set Internal as the intended target. Add steps
   for comparison, replacement and readback. Choose **Float Work** and bring the
   draft forward. Position the panel so the draft and references are visible.
   The panel cannot take keyboard focus. Skybridge never types into the draft.
4. Check that 216 is 24 fewer than 240, a 10% decrease. Test interruption by
   focusing Find or opening the blocking sheet. A stale or uncertain target
   must never be treated as safe to edit. Recheck the exact draft and selection
   before manually replacing the number. Read back the result and record what
   you actually observed. Fixture edits are disposable.
5. Use ⌘⇧H to hide pictures, or ⌘⇧. to stop Skybridge capture and purge them.
   Neither stops another screen share. Reopening the app requires fresh pixel
   consent. The workspace JSON retains aliases, plan text, locator labels and
   title comparison hashes. Treat it as private. Hashes can reveal guessable
   titles. They never authorize capture.

## Validation status

The automated tests cover simulated platform failures and a cross-feature
workflow. The local app build uses an available signing identity. Check the
signature before distribution. The build script does not notarize the app.

Run [the still-image trials](mockups/README.md) and the
[platform matrix](<research_notes/Skybridge macOS agent workspace research/Trials.md>)
separately. Record results privately for each OS and grant configuration. Include
failures, setup time, time to verified completion, focus errors and disclosures.
The 20% improvement target remains unmeasured. Layout takeover, delegated
control and Windows remain outside this macOS pilot pending the plan's gates.
