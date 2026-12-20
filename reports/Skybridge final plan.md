# Skybridge: the final plan

**19 December 2026 · macOS first · research and planning only, nothing built**

This is the single plan to review with Sky. It merges two independent research passes: mine ([full evidence report](<Skybridge macOS agent workspace research.md>), with a [fact-check](<../research_notes/Skybridge macOS agent workspace research/verification_pass.md>)) and Astra's ([design review](Skybridge.md), [platform evidence](<../research_notes/Skybridge macOS agent workspace research/Evidence.md>), [trials](<../research_notes/Skybridge macOS agent workspace research/Trials.md>)). Facts are cited; everything in sections 2 to 6 is a proposal until tested.

## 1. What both research passes established

These five facts were found independently by both passes and they fix the shape of the product.

1. **Sky's only documented interface is the screen.** OpenAI documents live video and audio in, pointer and keyboard out, and no API, SDK, MCP hook or session channel for Skydive ([launch post](https://openai.com/index/meet-skydive/), [docs](https://learn.chatgpt.com/docs/features/skydive), [help](https://help.openai.com/en/articles/20001745-using-skydive-on-mac-and-windows)). Whatever Skybridge wants Sky to know must be drawn on screen; whatever it wants Sky to do must be clickable or typeable.
2. **macOS can put hidden windows on screen.** A ScreenCaptureKit single-window stream keeps delivering full content while the window is covered, off-screen or on another display or Space; it pauses when minimized ([WWDC22 10155](https://developer.apple.com/videos/play/wwdc2022/10155/)). Apple's own demo runs one small stream per window at 5 fps.
3. **Spaces are closed.** There is no public API to enumerate Spaces, find a window's Space or move windows between them, and the private routes have been closing since macOS 14.5. Task grouping must be Skybridge's own concept.
4. **Control is getting harder, by design.** macOS 27.3 (14 December 2026) made control of other apps a per-app, indicator-backed privilege ([release notes](https://developer.apple.com/documentation/macos-release-notes/macos-27_3-release-notes), [Apple Support](https://support.apple.com/en-us/149699)). Apple publishes no API-to-setting mapping. Your Mac runs 26.5.1, so none of this can be tested on it.
5. **Showing is disclosing.** Anything Skybridge renders while Sky is watching goes to OpenAI's service. A window that was private on another Space stops being private the moment it appears in an overview.

Three findings came from my pass only and change the plan:

- **Approval is weak oversight; plans are strong.** In a 48-person study of computer-use agents, users blocked 29 of 138 problematic actions that reached execution (21%), while plan-first oversight cut the odds of a problem occurring by 76% ([arXiv 2604.04918](https://arxiv.org/html/2604.04918v2)).
- **Synthetic input may not survive 27.3's scoped grants.** One third-party beta-2 test found system-level events dropped entirely ([PR](https://github.com/makecindy/cindy/pull/12506)). Unconfirmed on the shipped build.
- **The name collides.** Alpic's open-source "Skybridge" is a framework for ChatGPT and MCP apps ([repo](https://github.com/alpic-ai/skybridge)), in the same ecosystem as Skydive.

## 2. The idea

**The task is the workspace, and the screen is the API.**

Today the app stays in front and the evidence disappears when you switch. Skybridge inverts that: the evidence, the purpose and the last verified step stay put while apps come and go. Both partners read the same surface and address it with the same words.

The governing rule, from Sky's own critique via Astra: **maximize what Sky can see, minimize ambiguity about where it can act.**

## 3. The product

Three views and three shared conventions.

| Piece | What it is | Why |
|---|---|---|
| **Map** | A spatially stable overview of every discoverable window, grouped into tasks you confirm. Names first, live thumbnails where you allow. Positions never reshuffle. | Sky sees only on-screen pixels; stable layouts beat recency-ordered ones for re-finding. |
| **Compare** | Readable excerpts ("lenses") from several sources at reading size, each with source, location and capture time. | A 4×4 wall shrinks 16-pt type to about 4 pt. Find on the map, read in a lens. |
| **Work** | One real app window, with its lenses beside it and a status strip above it. Edits happen in the real app, by you or Sky. | One unambiguous place to act. |
| **Callsigns** | A short, stable, pronounceable token on every task and source. Click it, type it or say it. Never renumbered. | A shared vocabulary for voice, keyboard and pointer. |
| **Status strip** | Plain text stating one of four states: *intended target, focus unknown* · *active edit target* (with what was checked) · *needs recheck* · *check result*. | Focus is where agents go wrong, and a picture can lag. "Unknown" is a valid answer. |
| **Plan card** | A short editable step list plus the last verified result, re-read on resume. | Plans prevent problems; dialogs mostly don't catch them. |

Two rules hold throughout. Any detected change of focus, selection, display or Space flips the strip to *needs recheck*. And nothing displayed inside a source can ever trigger a command, because window titles and page content are attacker-controllable.

## 4. Where the two passes disagreed, and my call

| Question | Astra | My research | Decision |
|---|---|---|---|
| **How ambitious is the overview?** | Navigation aid that folds away; lead with compare-and-correct. | A persistent place, the centre of the product. | **Map is first-class.** Your stated goal is seeing everything at once. Persistent on a second display, one keystroke away on a laptop. The first trial decides whether it earns that. |
| **Capture scope** | Picker-only, one selection per source. | Broad Screen Recording for a complete map. | **Two modes.** *Curated* (picker, default) and *Full Map* (broad grant, opt-in). Picker-only cannot deliver "everything", so test both and let friction and privacy decide. |
| **Oversight** | Checkpoints and review; first releases end at a draft. | Add an explicit shared plan card. | **Both.** Keep Astra's stop-at-draft rule and add the plan card, then test whether it reduces problems beyond Sky's own review pause. |
| **Distribution** | Prefer a sandboxed viewer. | Developer ID from day one. | **Developer ID.** A sandboxed app cannot use Accessibility, and permission grants reset on unsigned rebuilds. A sandboxed viewer can follow. |
| **Telling Sky's input from yours** | Not reliably possible. | Possibly, via event source fields. | **Open.** One cheap experiment settles it; assume not until then. |

Everything else agrees, including the most important restraint: **Skybridge does not become a second input controller.** Sky already clicks and types. A second controller adds contention, needs the privilege 27.3 is restricting, and blurs who did what.

A caveat on independence: my report's writer had access to Astra's evidence and trial notes, so the status-strip vocabulary and trial design are shared work, not separate confirmation. The five facts in section 1 are independently sourced.

## 5. The ladder of ambition

Each tier ships only if the one before it measurably helps.

1. **Show** (read-only). Map, lenses, callsigns. Public APIs, capture permission only.
2. **Navigate.** Click or type a callsign to bring that window forward; status strip and plan card. Needs Accessibility or per-app override. A clicked Skybridge tile is legitimately frontmost, so it can hand activation to the target.
3. **Own the layout.** Keep managed windows on one Space, AeroSpace-style, so capture and focus evidence reach all of them and tasks replace Spaces. This is what makes "everything" literally complete. It takes over window positions, so it must be earned.
4. **Give Sky a seat.** A separate display or machine for delegated work. Needs private API or gives up your live logins. Research only.

Excluded at every tier: disabling SIP, Dock injection, required private APIs, Apple-granted entitlements, and any dependence on OpenAI cooperation.

## 6. What to do, in order

| Phase | Artifact | Go on if | Stop if |
|---|---|---|---|
| **0. Review** | This plan walked through with you and Sky. The four decisions below. A macOS 27.3 test target arranged. | Scope and "verified" are agreed. | — |
| **1. Still-image probes with Sky** | Fictional mock-ups of three layouts: your native arrangement, a wall of windows, the task workspace. Sky answers questions; no edits. About an hour of Sky time, no code. | Sky reads the text, tells source from target, refuses stale cases. | Sky can't read the sizes or misidentifies targets. |
| **2. Platform probes** | Throwaway test apps on 26.5.1 and 27.3: cross-Space capture, stream load, picker scope, scoped-grant behaviour, tile activation, event attribution. | Capture and activation behave as documented on both. | Cross-Space capture or activation fails on 27.3. |
| **3. Read-only pilot** | Tier 1 on one real workflow. | ≥20% lower median time to verified completion, setup included, with no excluded-content exposure. | Your native arrangement wins. |
| **4. Navigation and focus** | Tier 2. No generated text input. | The strip never shows a false *active* state in the fault suite. | Focus evidence is unavailable under realistic 27.3 grants. |
| **5. Oversight study** | Plan card against Sky's built-in pause, seeded problems. | Fewer problems occur or more are caught. | No effect. |
| **6. Extensions** | Own-the-layout experiment; optional MCP/CLI/Shortcuts adapters; one bounded reversible action only if a measured bottleneck demands it. | Same privacy and failure tests pass. | Any wrong write. |
| **7. Windows spike** | Read-only feasibility trial. | The model ports unchanged. | — |

Hard stop on any path: a wrong write, an excluded-content exposure, a false *verified* state, or input left held. The 20% target is a proposed threshold, not a finding. Full experiment designs are in [Trials](<../research_notes/Skybridge macOS agent workspace research/Trials.md>) and the roadmap section of the [evidence report](<Skybridge macOS agent workspace research.md>).

**Windows later.** The model, vocabulary, evidence states and tests carry over; every adapter is replaced. Windows offers live compositor thumbnails without capture (cheaper map), has no per-capability consent (the trust story becomes ours), and flags injected input explicitly (cleaner takeover detection).

## 7. Open questions that matter most

- **Does Sky actually work faster with organized pixels?** Nothing published tests a video-native agent on a workspace built for it. Phase 1 answers this.
- **What does shipped macOS 27.3 permit under per-app grants?** Only beta-era data exists.
- **Does the recurring screen-recording prompt still exist on 26 and 27?** Unverified by any source.
- **Will Sky use a typed command line when told via custom instructions?** That setting is the only documented steering lever, and it is untested for this.
- **Can Sky read a status token on the display its pointer is not on?** Decides where status must sit.
- **Only OpenAI can say:** frame rate and resolution, full action vocabulary, whether any developer surface or exclusion zones are planned.

## 8. Four decisions for you

1. **The name.** Keep "Skybridge" as an internal codename, rename before anything public, or accept the collision. I'd keep it as a codename for now.
2. **First workflow.** I recommend compare-two-sources-and-correct-one-draft, because it exercises Map, lenses and strip together. If your real pain is watching many changing things, lead with the Map and freshness tests instead.
3. **Privacy boundary.** I recommend aliases by default, explicit selection for pixels, no retained imagery, sensitive apps excluded. The price is setup friction.
4. **Permission ceiling.** Picker-only or broad Screen Recording; whether to grant Accessibility for focus evidence; and confirmation that Skybridge stays out of input synthesis until a measured gap justifies it.

The next step costs almost nothing: an hour of still images in front of Sky tells us whether the central bet holds.
