# Verification pass: load-bearing claims (checked 2026-12-19)

How to read this. **RAW** = I downloaded the page (or Apple/GitHub JSON) and read the text myself. **SUMMARISED** = the page only came back through a fetch-and-summarise tool, so wording is as relayed and should be spot-checked. Apple Developer Forums pages served a human-verification page to a direct download, so every forum thread below is SUMMARISED. Quoting constraint: I am limited to one verbatim prose quotation in this file (it is in A3). Everywhere else I give a close paraphrase plus where the text sits; UI labels, API symbols, titles and numbers are exact as read.

## A. Skydive identity and lineage

**A1. OpenAI product, ChatGPT desktop app, macOS 2026-12-14, Windows 2026-12-18, macOS 26+ — CONFIRMED (RAW)**
- Launch post "Meet Skydive", dated December 14, 2026, with an "Update on December 18, 2026" line announcing Windows availability. The body text still says macOS only with Windows "soon". https://openai.com/index/meet-skydive/
- Help article states macOS 26 or later is required on a Mac. It is a living page (showed "Updated: 3 minutes ago" at fetch) and its slug has changed to `using-skydive-on-mac-and-windows`. https://help.openai.com/en/articles/20001745-using-skydive-on-mac-and-windows
- Docs page (the notes' URL now redirects here) gives macOS 26+ and Windows 10 version 2004 (build 19041)+. https://learn.chatgpt.com/docs/features/skydive
- Speak-or-type operation and model (GPT-6.1 Terra) are in the launch post.

**A2. Lineage conflict — NEITHER WORDING IS SUPPORTED AS WRITTEN**
- OpenAI's three Skydive pages (launch post, help article, docs page; all RAW) never mention Sky, Software Applications Incorporated or the acquisition. A text search of the system-card appendix (RAW, https://deploymentsafety.openai.com/gpt-6-1-terra/skydive) also found no such mention.
- OpenAI's acquisition post (RAW, October 23, 2025) says it acquired the maker of Sky, would bring Sky's macOS integration and product craft into ChatGPT, and that the whole team would join. It promises later updates and names no product. https://openai.com/index/openai-acquires-software-applications-incorporated/
- TechCrunch (RAW, 2025-10-23) confirms Sky had not been released publicly. https://techcrunch.com/2025/10/23/openai-buys-sky-an-ai-interface-for-mac/
- VentureBeat (SUMMARISED; Carl Franzen, 2026-12-14) reports that Sky co-founder Ari Weinstein leads the Skydive project and frames Skydive as bringing Sky's desktop vision into ChatGPT. It does not say Skydive is a rebrand of Sky or built on its code. https://venturebeat.com/orchestration/openai-unveils-skydive-a-persistent-audio-visual-agent-that-controls-your-entire-computer-by-voice-in-near-realtime
- Verdict: "unrelated" is CONTRADICTED by press. "Successor to / built on Sky" is PARTLY CONFIRMED only as a team-and-vision link reported by one outlet; OpenAI has not stated a product lineage. Two searches for a second outlet making the link found none.

**A3. What Skydive sees and does — PARTLY CONFIRMED**
- Confirmed (RAW, launch post): "Skydive instead sends a live video feed of the entire desktop". Voice enters the model as audio tokens. Text, drawings and annotations appear on a screen overlay.
- Confirmed (RAW): actions are click, type and navigate (launch post), clicking, typing or scrolling (docs page), with its own cursor (help article).
- NOT in any OpenAI page: "all connected displays". The help article says only that it sees what the user can see on screen at a given moment. The multi-monitor statement and the "no blackout zones" statement both come from VentureBeat's reporting of OpenAI's answers (SUMMARISED).
- The docs page describes live video specifically for voice mode; it does not describe capture in typed-only use.
- Preemption is qualified. Launch post: user input always takes priority and moving the mouse takes control. Help article: moving the mouse or typing can pause it, some actions may continue, and it may retake the pointer when the mouse stops.
- Review pause is narrower than claimed. Launch post: it asks for review and pauses for a few seconds before certain actions, with sending a message and permanently deleting files given as examples. No full list, and nothing says it waits indefinitely for approval.

**A4. Integration surface and settings — CONFIRMED (absence), with details**
- No API, SDK, MCP, plugin, connector or App Intents surface for Skydive appears in the launch post, help article or Skydive docs section (all RAW; keyword search of the Skydive docs section returned zero hits). A web search found only third-party blogs, no OpenAI developer documentation.
- Host MCP support CONFIRMED (RAW): the MCP docs page says the ChatGPT desktop app, Codex CLI and IDE extension support MCP servers and share configuration for the same Codex host, with STDIO and Streamable HTTP servers and `~/.codex/config.toml`. Skydive appears there only as a navigation label. https://learn.chatgpt.com/docs/extend/mcp
- Issue openai/codex #38162 CONFIRMED (RAW via GitHub API): open, created 2026-08-12, 35 comments, last 2026-12-13, labels bug / windows-os / mcp / app. Reproductions through Desktop 26.1209.x. The only non-user comment is an automated duplicate-detection bot. It concerns Chat sessions on Windows and never mentions Skydive. https://github.com/openai/codex/issues/38162
- Documented settings, docs page (Settings → Integrations → Skydive): Open Skydive shortcut (Mac shows ⌃Space; Windows default Ctrl+Shift+Space); Custom instructions; Model speed (applies after the next stop; Default or Fastest); Mouse speed; Keep focus in Skydive (type to it while it controls apps; value shown: Automatic); Memory (reset).
- Documented settings, help article: default Mac shortcut Control+Space; Command+D switches Voice and Typing; Esc twice within 1 second stops a task; Return resumes a paused task; Custom instructions (example: use Apple Mail); Action speed Deliberate / Balanced (default) / Fast; Model speed Default / Fastest (Pro 500 only).
- Two inconsistencies between OpenAI's own pages: the help article puts the shortcut under Settings → Keyboard shortcuts; and "Mouse speed" (docs, launch post) versus "Action speed" (help) may or may not be the same control.

**A5. Speed figures — CONFIRMED (RAW), vendor-reported**
- Launch post: response time 17x (Default) and 26x (Fastest) faster than the same model, GPT-6.1 Terra on the Fast tier, in existing ChatGPT computer use; measured as how quickly it sees new information and clicks on it.
- OSWorld 2.1: about 2 minutes versus 11 minutes per task at "similar" accuracy; median human time 1.6 hours. No accuracy number and no millisecond latency published.
- Limitation is real but the notes' quotation is a paraphrase. Actual text says Skydive still has to wait for apps and websites to respond as a person does, and some apps may limit how fast users can operate them.

## B. macOS platform state

**B1. macOS 27 "Golden Gate", September 2026; 27.3 on 2026-12-14 — CONFIRMED (RAW)**
- Apple developer releases page lists macOS 27.0 (26A428) September 14, 2026 and macOS 27.3 (26C62) December 14, 2026; RC was 26C60 on December 7. https://developer.apple.com/news/releases/
- Release notes are titled "macOS 27.3 Golden Gate Release Notes". https://developer.apple.com/documentation/macos-release-notes/macos-27_3-release-notes

**B2. Permission split in 27.3 — PARTLY CONFIRMED; attribution needs fixing**
- Release notes (RAW) confirm: Device Control and Data Access split into System & App Protection Override and Accessibility; granting by selecting the requesting app from a list; guidance to grant only specific apps; an option to make apps ask every time; a transparency indicator while one app controls another; previously granted permissions remain. The notes still word this as introduced in "27.3 beta 2". Same text in Apple's news item of November 16, 2026. https://developer.apple.com/news/?id=oqng0zjk
- "Ask First" / "At Any Time" and "Bypass System Protections" are NOT in the release notes. They are in Apple Support 149699 (RAW, published November 16, 2026), which also says a full grant lets the app see every window including background ones and capture every keystroke, and requires a password. https://support.apple.com/en-us/149699
- Apple Support 148830 (RAW, published December 14, 2026): Accessibility is renamed System & App Protection Override for apps without an assistive-technology entitlement; a persistent Live Activity indicator shows for apps actively using it, including MDM-granted ones; PPPC-granted access is locked in System Settings. https://support.apple.com/en-us/148830
- Which API falls under which setting: NO Apple documentation enumerates this. What exists:
  - Release notes resolved issue 192728601 (RAW): apps posting input events through CoreGraphics might not show the live activity properly; apps using the Accessibility API or listening event taps were not affected by that bug. This implies posting and AX use both drive the indicator.
  - DTS forum reply (SUMMARISED, thread 857997): Input Monitoring covers listen-only taps; posting and modifying taps use a separate PostEvent service that was always shown under Accessibility; in 27.3 non-assistive products using these facilities are listed under the Override setting. https://developer.apple.com/forums/thread/857997
  - AXUIElement reads and AX actions under the Override setting: stated by a third-party blog (Recall.ai) that I did not re-fetch, and consistent with the PR in B3. Not an Apple statement.
- Entitlement: release notes and news item say developers providing assistive technologies can request entitlements, that known apps are unaffected for now, and that details will come later. DTS (SUMMARISED, thread 858570, November 2026) calls it a managed capability, says products using AX for other purposes will not be eligible, and says the request process is not yet available. No identifier, form or criteria found. https://developer.apple.com/forums/thread/858570
- Side finding: OpenAI's help article still tells Mac users to open "Accessibility or Device Control and Data Access" and never mentions the 27.3 name. How Skydive is classified on 27.3 is undocumented.

**B3. Scoped grants and synthetic input — CONFIRMED for beta 2 only; no release-build report found**
- Source found and read (RAW via GitHub API): makecindy/cindy PR #12506, merged 2026-11-24, written in Chinese (the notes' quotations are translations). Tested on 27.3 beta 2 (26C5047e) with a separately signed test app allowed two targets. https://github.com/makecindy/cindy/pull/12506
- Its table reports: `CGPreflightPostEventAccess()` false; system-level (HID) keyboard and mouse events all dropped, even toward a selected frontmost app; `postToPid` delivers keys and text; scroll wheel dropped; clicks reach the app but do not act on controls; AX read of an unselected app returns -25211; `AXIsProcessTrusted()` is true under any partial grant.
- It is one third-party test. The follow-up issue #12510 was closed 2026-12-09 and still cites beta 2.
- Nearest later data (SUMMARISED, RC only): thread 863041 on 27.3 RC1 reports that with a single-app grant a session tap is created but receives nothing, while a per-PID tap for the granted app does receive events; thread 857997's poster saw no change in the RC. https://developer.apple.com/forums/thread/863041
- Nothing found for the shipped build 26C62 (differs from RC 26C60). Thread 860768 (SUMMARISED, beta 3) reports a consuming tap worked only with the full bypass grant. https://developer.apple.com/forums/thread/860768

**B4. Recurring screen-recording prompt in macOS 26 / 27; entitlement — entitlement CONFIRMED; persistence COULD NOT VERIFY**
- Entitlement (RAW, Apple docs JSON): `com.apple.developer.persistent-content-capture`, macOS 14.4+, defined for VNC apps needing persistent screen capture, obtainable only by request form and Apple approval. https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.persistent-content-capture
- Sequoia monthly prompt: seen only in search-result snippets this pass (MacRumors 2024-08-15, 9to5Mac 2024-08-14); not re-read.
- macOS 26 and 27: no Apple source found. The macOS 27 release notes (RAW) and the macOS 27 user-guide page for screen recording (RAW) say nothing about a recurring prompt. Indirect only: Apple's MDM restrictions doc (RAW) still lists `forceBypassScreenCaptureAlert`, macOS 15.1+, with no deprecation note. A MacRumors forum thread titled about Tahoe repeatedly asking to bypass the window picker exists but returned HTTP 403.

**B5. ScreenCaptureKit single-window capture — CONFIRMED (RAW transcript)**
- WWDC22 session 10155, "Take ScreenCaptureKit to the next level": for an occluded or partly occluded window the stream always includes the full content; the same holds when the window is fully off-screen or moved to another display; for a minimized window output pauses and resumes on un-minimize. Recap calls the single-window filter display and space independent. https://developer.apple.com/videos/play/wwdc2022/10155/
- Caveats: "another Space" rests on that recap phrase rather than an explicit sentence; this is a 2022 statement; pop-up and child windows are excluded.

**B6. No public Spaces API; no public virtual-display API — CONFIRMED (SUMMARISED), with scope caveats**
- Spaces: thread 830748 (June 2026). DTS, asked about saving and restoring window Space assignments, said that as far as they know no API achieves that, and that the app had relied on implementation details that can change without replacement. Enhancement request FB23070247 was the poster's. The statement is hedged and scoped to that goal, not a formal list of missing APIs. https://developer.apple.com/forums/thread/830748
- Virtual displays: thread 842949 (August 2026). DTS (Kevin Elliott) said there is no public API, only a widely known SPI several apps build on. It does not name `CGVirtualDisplay`. Thread 858788 (about November–December 2026) has DTS saying the macOS SDK does not declare `CGVirtualDisplay`. https://developer.apple.com/forums/thread/842949 and https://developer.apple.com/forums/thread/858788

## C. Naming

**C1. "Skybridge" collisions — Alpic CONFIRMED (RAW); MIME type PARTLY CONFIRMED (legacy)**
- Repo: https://github.com/alpic-ai/skybridge. GitHub description: a full-stack TypeScript framework for MCP Apps and ChatGPT Apps. MIT, created 2025-10-07, last push 2026-12-16, about 2,200 stars. Docs: https://docs.skybridge.tech (page description: build MCP Apps that run in ChatGPT and Claude). npm package name is `skybridge`.
- MIME type: OpenAI's current docs do NOT use `text/html+skybridge`. The notes' URL redirects to https://developers.openai.com/plugins/build/mcp-server, and that page, the reference page and the UI page (all RAW markdown) contain no "skybridge" string and use `text/html;profile=mcp-app`.
- The legacy type survives in OpenAI's official examples repo: `pizzaz_server_node/src/server.ts` sets `mimeType: "text/html+skybridge"` (RAW; file last committed 2025-12-12). https://github.com/openai/openai-apps-sdk-examples
- Whether ChatGPT still accepts the legacy type was not tested.

## D. Research figures

**D1. arXiv 2604.04918 — CONFIRMED (RAW), but the two numbers are in the body, not the abstract**
- Title: "Comparing Human Oversight Strategies for Computer-Use Agents". Authors: Chaoran Chen, Zhiping Zhang, Zeya Chen, Eryue Xu, Yinuo Yang, Ibrahim Khalilov, Simret A Gebreegziabher, Yanfang Ye, Ziang Xiao, Yaxing Yao, Tianshi Li, Toby Jia-Jun Li. v1 6 Apr 2026, v2 12 Sep 2026. https://arxiv.org/abs/2604.04918
- Abstract gives 48 participants and 192 live web sessions only.
- Body (v2 HTML): users blocked 29 of 138 problematic actions that reached execution (21%), no reliable difference across strategies. Plan-based strategies cut the odds of a problematic action occurring by 76% versus non-plan-based (OR 0.24, 95% CI 0.14–0.42, p < .001). https://arxiv.org/html/2604.04918v2
- Caveat: that is an odds reduction. Problematic actions still occurred in 56.2% and 60.4% of sessions under the two plan-based strategies, versus 83.3% and 87.5%.

**D2. ScreenSpot-Pro — CONFIRMED (RAW)**
- "ScreenSpot-Pro: GUI Grounding for Professional High-Resolution Computer Use", Kaixin Li, Ziyang Meng, Hongzhan Lin, Ziyang Luo, Yuchen Tian, Jing Ma, Zhiyong Huang, Tat-Seng Chua, submitted 4 Apr 2025. https://arxiv.org/abs/2504.07981
- 18.9% is OS-Atlas-7B, the best of the grounding models tested (abstract and results text). GPT-4o scored 0.9%.
- 48.1% is ScreenSeekeR using OS-Atlas-7B as grounder plus GPT-4o as planner, with no extra training. It is not a single-model result.
- Text 28.1% versus icon 4.0% is the OS-Atlas-7B row (Table 4; same values in Table 2). A target counts as icon only when it has no text hint. ReGround reached 40.2%. https://arxiv.org/html/2504.07981v1

## Corrections the report must make

1. Lineage (A2): do not say Skydive is "the successor to" or "built on" Sky, and do not say they are unrelated. Say: OpenAI acquired Sky's maker in October 2025 and said it would bring that work into ChatGPT; one outlet reports Sky's co-founder leads Skydive; OpenAI's Skydive pages state no lineage.
2. Multi-display and blackout zones (A3): attribute both to VentureBeat's reporting, not to OpenAI documentation. OpenAI's own wording is "entire desktop" and "what you can see on your screen".
3. Preemption and review pause (A3): add the help article's caveats (some actions may continue; it may retake the pointer) and describe the pause as a few seconds before certain actions, with two examples given.
4. Limitation sentence (A5): the notes' quoted wording is not on the page; use a paraphrase.
5. Settings (A4): record the two OpenAI-internal inconsistencies (shortcut location; Mouse speed versus Action speed) rather than merging them.
6. Issue #38162 (A4): describe it as a Windows-labelled bug about Chat sessions with no OpenAI staff reply; it is not evidence about Skydive.
7. 27.3 permission UI (B2): cite the release notes for the split, ask-every-time and indicator; cite Apple Support 149699 for "Ask First" / "At Any Time" / "Bypass System Protections"; cite Support 148830 and DTS for the assistive-technology reservation.
8. API-to-setting mapping (B2): state plainly that Apple publishes no such mapping; what is known is one release-note bug entry, DTS forum remarks and developer tests.
9. Entitlement (B2): call it a managed capability whose request process, identifier and criteria were unpublished at the time of the sources.
10. Scoped-grant input behaviour (B3): label it as one third-party test on beta 2, translated from Chinese, with clicks "arriving but not acting"; not established for the shipped build.
11. DTS on Spaces (B6): present it as a hedged answer to a save/restore question, not a formal Apple declaration.
12. MIME type (C1): call `text/html+skybridge` the legacy Apps SDK type, superseded in current OpenAI docs by `text/html;profile=mcp-app`. The Alpic collision stands.
13. D1: cite the paper body for 21% and 76%, write "odds", and give 29 of 138.
14. D2: say 48.1% needs a GPT-4o planner on top of OS-Atlas-7B.

## Still unverified

- Whether the recurring screen-recording prompt exists, and at what cadence, on macOS 26 and 27 (B4).
- `CGEventPost` / `postToPid` / AX behaviour under per-app grants on the shipped 27.3 build 26C62 (B3). Needs first-hand testing.
- Whether Skydive captures all displays, hidden windows or other Spaces, and its frame rate and resolution (A3). Only press reporting exists.
- Whether Skydive sessions can reach MCP servers, plugins or connectors (A4). Undocumented either way.
- How Skydive itself is classified and granted on macOS 27.3 (B2 side finding).
- A second reputable outlet for the Weinstein / Sky link (A2); VentureBeat was read only through a summarising fetch (direct download returned HTTP 429).
- Recall.ai's claim that all AX calls sit under the Override grant (B2); not re-fetched.
- Exact dates of Apple forum posts (pages show relative ages) and the exact wording of every forum statement (all SUMMARISED).
- Whether ChatGPT still accepts `text/html+skybridge` (C1).
