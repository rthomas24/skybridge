# Skybridge
## A shared workspace for you and Sky

**Design review · 19 December 2026 · macOS first · Research only**

[Platform evidence and source notes](../research_notes/Skybridge%20macOS%20agent%20workspace%20research/Evidence.md) · [Proposed experiments and failure cases](../research_notes/Skybridge%20macOS%20agent%20workspace%20research/Trials.md)

**Recommendation.** Give every task a place you can return to. Zoom out to find any available window. Zoom in to put the exact passages, numbers or images you need beside one real application. You and Sky should be able to say “compare A and B, put the difference here” without reconstructing a trail through tabs, Spaces and monitors.

The big change is what stays put. Today the app stays and the evidence disappears as you switch. In Skybridge, the evidence, purpose and last verified step stay in place while the active app changes. **Seeing many things and having one place to type are compatible.**

### What changed after Sky's critique

Sky's feedback, relayed through you, favors named excerpts and one real target while keeping a zoomable overview. I would make the overview a first-class navigation surface and keep it out of the edit path. Sky also asked for an unmistakable **ACTIVE EDIT TARGET** naming the app, document and known field or selection, a **NEEDS RECHECK** state after interruption, and verification after typing. The design below adopts those recommendations. The difficult part is knowing when the evidence has expired. A timestamp cannot establish keyboard focus.

Three boundaries determine what we can promise.

- **Documented.** An authorized independent window stream can show a covered window and continue across Spaces. Apple describes pausing when minimized. That gives us a way to bring distant evidence into the current picture. [Apple's independent-window demonstration](https://developer.apple.com/videos/play/wwdc2022/10155/)
- **Documented product behavior plus a bounded search finding.** Sky can use the visible desktop, receive typed or spoken instructions and annotate or operate apps. I found no documented channel for injecting an offscreen feed into the running session, querying its focus, or cancelling its queued input. The first integration is shared visible UI. [Skydive guide](https://learn.chatgpt.com/docs/features/skydive) · [Product help](https://help.openai.com/en/articles/20001745-using-skydive-on-mac-and-windows)
- **Hypothesis to test.** Showing fewer, larger, well-identified pieces of evidence at the moment of action will cut navigation and rechecks enough to beat a wall of windows, including the time to set it up. No comparative performance is established yet.

## 1 · A minute in the proposed workspace

Imagine reconciling a launch brief. A signed plan says **240 seats**. A later revision says **216**. The draft needs the change, its source and a review. All content below is fictional.

**Find.** Open the overview. “Launch” has a stable position. It contains the plan on another display, the revision behind the browser and two drafts with similar names. Windows can belong to multiple tasks without being moved. Unassigned candidates form a searchable index. Unavailable items show why, when known. You can browse by app or display without learning the Mac's current window order.

**Compare.** Select the plan and revision. Pin the relevant paragraph and table row. Choose the internal draft. The overview folds away. On a laptop, lay out a narrow reference panel beside the original editor. The following is a paper sketch of that arrangement.

```text
 LAUNCH   /   Seat change                 Overview    Back    Hide sources
 ┌─ REFERENCES · READ ONLY ───────┐  ┌─ ACTIVE EDIT TARGET ─────────────────┐
 │ A   Signed plan                │  │ TextEdit  /  Launch — Internal       │
 │ PDF · p. 6 · §4                │  │ Body · “240 seats” selected          │
 │ “240 seats”                    │  │ Focus checked · selection matched    │
 │ Snapshot · 09:14    View A     │  └──────────────────────────────────────┘
 │                                │   ┌─ Actual TextEdit window ────────────┐
 │ B   Approved revision          │   │                                     │
 │ Budget · row 18 · Seats        │   │ Capacity                            │
 │ “216 seats”                    │   │ The plan provides for [240 seats].  │
 │ Snapshot · 09:16    View B     │   │                                     │
 └────────────────────────────────┘   └─────────────────────────────────────┘
 Checked   Both sources located     Next   Revise sentence, then review
```

The panel and heading belong to Skybridge. The editor is a separate native window. The field description is illustrative and conditional on actual evidence. Without reliable access the heading reads **INTENDED TARGET · Launch — Internal · FOCUS UNKNOWN**. No border, color or source-card button implies a write is safe.

**Act.** You say to Sky, “Show me the difference first.” Sky can highlight the figures or explain a drop of 24 seats, or 10%. The marks are temporary. “Update the internal draft only” is a new instruction. Reveal the real document and verify the selection before any replacement. Check that the expected sentence is present afterward and adjacent text is intact. If the only proof is what someone saw, label it “visually reviewed” with the reviewer, when known. Do not claim the file was saved or delivered.

**Interrupt.** You click a search field to check a detail. On detected focus change the heading becomes **NEEDS RECHECK · Intended draft unchanged · Search now focused**. Skybridge invalidates its own pending work. On returning, show the previous verified step, what may have changed and an explicit **Recheck target** control. If the update already appeared, skip it. If the result is ambiguous, inspect before retrying. A spoken interruption may be known only to Sky. For that case the operating rule is to stop, re-observe and re-identify before continuing. Skybridge cannot promise an automatic response to speech it never receives.

**Return.** Switch to a presentation task. Later the launch task reopens at the review step, with missing sources marked for reconnection. The same pinned comparison can inform a slide or email without recreating the workspace. Choosing another target cancels the previous target designation. There is no bulk edit of everything that looks similar.

## 2 · Designing for the whole Mac

| View | What stays visible | Fast navigation | What an action means |
|---|---|---|---|
| **Overview** | Stable task neighborhoods, every discoverable candidate within the chosen scope, and explicit gaps. Show names first and approved thumbnails where useful. | Search a title or alias, press a displayed key, zoom to a task, or use a recent-task trail. | Select, inspect or request reveal. A click on a miniature never passes through into another app. |
| **Compare** | Two or more labeled excerpts at reading size with document, location, capture time, freshness and source controls. | Enlarge one region in place, swap the pair, align rows, or open the full source and return. | View A enlarges the evidence. Open original raises the source if possible and invalidates edit readiness. |
| **Work** | One original app, the essential references, the intended target and the last verified change. | One visible command per common transition. Keyboard shortcuts mirror buttons. Keep Back in the same place. | Use the real app for edits. Put proposed text or a diff in a clearly labeled scratch area if focus is unknown. |
| **Resume and review** | A short record of confirmed results, unresolved attempts, changed sources and pending decisions. | Select the last checkpoint and recheck only what could have changed. | Review the exact destination and change. A visible proposal is never approval to send, delete or publish. |

**Address things by meaning.** “Budget, row 18” is easier to recover than “the little window on the right.” Give each visible source a short unchanging alias and a human-readable name. Do not renumber when another window appears. Keep user labels distinct from text supplied by a website. A crop with no semantic locator gets a window name, region and time, never a fabricated page or cell. When a source changes, preserve the cited snapshot and offer **Compare with current** before replacing it.

**Make the whole task one destination.** Try a visible, keyboard-accessible command palette with a small set of named choices such as “Compare Launch”, “Enlarge B”, “Return to draft” and “Show changes”. “Compare Launch” restores the two references and requests the destination in one step, then reports which items opened and which need attention. It stops before editing. Keep the same verbs available as buttons. A user could mention the palette in [Sky’s custom instructions](https://learn.chatgpt.com/docs/features/skydive). Test whether that actually helps. The palette must visibly own keyboard focus before accepting text and must never execute arbitrary shell commands.

**Let detail follow the question.** At a 4 × 4 layout in a 1,440 × 900 point area each tile has at most 360 × 225 points. Fitting a 1,440-point-wide document reduces 16-point type to roughly 4 points before gutters. Zooming the relevant paragraph uses those pixels for content. Use a low-detail map for finding, a readable crop for reasoning, and the original for acting. A higher-resolution view request from Sky can help but cannot restore source detail discarded by a thumbnail.

**Keep the interaction stable.** Prefer large labeled targets, high contrast, non-color state cues, scalable text, keyboard traversal and accessible names. Keep identifiers out of the underlying content. Avoid auto-reordering, hover-only commands and shifting panels while a pointer or drag is approaching. A nonactivating [AppKit panel](https://developer.apple.com/documentation/appkit/nswindow/stylemask-swift.struct/nonactivatingpanel) is a candidate for passive references. Any interactive search field must visibly claim focus. Test full screen, Stage Manager and VoiceOver. If a panel cannot coexist, use an ordinary side-by-side arrangement or return to the overview.

**Multiple displays.** Keep the edit heading and critical references on the target display. A second display can carry the full overview. Offer an explicit “Bring comparison here” command. Do not move items every time the pointer crosses a seam. Sky's reported pointer-led main view makes a remote-only status strip risky. If the layout changes, invalidate geometry and focus, reflow into one display and reacquire the target.

## 3 · Competing approaches and prior work

| Candidate | What to borrow | Why it should or should not lead |
|---|---|---|
| Native arrangement, [Stage Manager](https://support.apple.com/guide/mac-help/use-stage-manager-mchl534ba392/mac) and [Spaces](https://support.apple.com/guide/mac-help/work-in-multiple-spaces-mh14112/mac) | Groups of real windows, existing shortcuts, no new capture system. | Strongest inexpensive baseline. If two tiled windows solve the task faster, leave them alone. Weak for distant evidence, partial excerpts and resumption. |
| A wall of live windows with direct input | Apple's [live picker](https://developer.apple.com/videos/play/wwdc2022/10155/) and [OnTopReplica](https://github.com/LorenzCK/OnTopReplica/blob/master/README.md) illustrate live previews and, in the latter, region views and optional input forwarding. | Strong for monitoring motion. Small controls, omitted dialogs, stale geometry and accidental redistribution of hidden data make forwarding a poor default. Retain a read-only overview. |
| Own the desktop layout | [AeroSpace](https://github.com/nikitabobko/AeroSpace/blob/main/README.md) models its own workspaces. [yabai](https://github.com/asmvik/yabai/wiki/Disabling-System-Integrity-Protection) documents how some deeper operations depend on lowering system protection. | Stable workspaces are appealing. Avoid taking over the user's window positions, Dock injection, private APIs and changes to System Integrity Protection. Keep task membership independent of Spaces. |
| Command palette and app connectors | [App Shortcuts](https://developer.apple.com/documentation/appintents/app-shortcuts) make well-defined operations discoverable. | Likely fastest for a known repeatable action. App coverage and verification vary. Use for selected verbs after the visual workflow proves useful. |
| Task-centered workspace with full-size evidence | [GroupBar](https://www.microsoft.com/en-us/research/publication/groupbar-the-taskbar-evolved/), [Scalable Fabric](https://www.microsoft.com/en-us/research/publication/scalable-fabric-flexible-representation-task-management/) and [LiquidText](https://law.liquidtext.net/litigators.html) explore grouped windows, spatial memory and excerpts linked to originals. | Recommended synthesis. Its cost is curating, reconnecting and validating references. Measure that cost explicitly. |
| Separately hosted agent or controlled virtual desktop | A [developer-managed computer-use loop](https://developers.openai.com/api/docs/guides/tools-computer-use) could own an observation and action sequence. | Better instrumentation and isolation may justify a separate future product. It changes the agent, privacy boundary and access to existing Mac work. It provides no evidence of an adapter for this Sky session. |

**Why test instead of assuming the design works?** [ScreenSpot-Pro](https://arxiv.org/abs/2504.07981) found value in narrowing visual search on high-resolution professional screens. [OSWorld, page 11](https://arxiv.org/pdf/2404.07972#page=11) found mixed effects from accessibility representations and numbered marks across evaluated models. Use [Voice Control's names and numbers](https://support.apple.com/guide/mac-help/mh40719/mac) selectively around workspace objects. Test plain names against names plus aliases. [Research on interrupted programming tasks](https://www.microsoft.com/en-us/research/publication/evaluating-cues-for-resuming-interrupted-programming-tasks/) motivates showing concrete recent work on return. These studies cover different users, systems and models. None establishes a speedup for Sky.

## 4 · A feasible Mac architecture

**Proposal.** Start with one native Mac app using AppKit for windows and focus-sensitive panels, with SwiftUI where useful for the map and cards. Keep the workspace model independent of the OS. A diagram of responsibilities follows. These are proposed internal components, with no assumed Sky protocol.

```text
 Mac app and window events      Selected images       Optional AX or app evidence
             ↓                         ↓                         ↓
   Candidate inventory      →   Task and source records   ←   Focus checks
                                        ↓
                       Overview · Compare · Original app
                              ↑                   ↓
                  You and Sky see and use ordinary desktop UI

   Skybridge command → scope and target checks → one allowed operation
             ↑                                             ↓
      visible outcome ← independent readback ← changed state or timeout
```

**Two paths must stay distinct.** A click on a Skybridge button can be checked by Skybridge. A click by Sky in another app can go straight to that app, outside the bottom row. Skybridge cannot reliably tell a user click from a Sky click, hold a global lock, authenticate human approval from a normal button, or know everything Sky did. Describe the heading as evidence about the Mac, never as a claim of control over Sky.

1. **Discover and reconcile.** Use NSWorkspace for app lifecycle, public window-number lists and Quartz metadata for candidates. Join ScreenCaptureKit to Quartz by window ID for the current lifetime. Use optional Accessibility (AX) checks for roles, focused windows and elements. Cache observations with provenance and age. Match AX cautiously within the app. If two documents are indistinguishable, force a choice and a fresh check. Reconcile after events and on demand, with limited polling for gaps.
2. **Separate task identity from window identity.** Keep task, user alias, source locator, image version, intended destination and last verified result separate from temporary process, window, display and AX handles. A reopened file needs a new binding. A static citation can remain valid as historical evidence even after the live source is lost. Closed documents and unexposed browser tabs can be user links.
3. **Capture selectively.** Start with supplied excerpts and the ScreenCaptureKit picker. A manually cropped excerpt is a snapshot by default. Keep an authorized updating view only for content that benefits from motion. Use small, infrequent previews for selected overview items, a readable enlargement on request and no continuous capture for the rest. Discard superseded frames. Local OCR, if later needed, is a fallible reading aid. Show the original region for critical facts. [Apple Vision](https://developer.apple.com/documentation/vision/vnrecognizetextrequest)
4. **Compose next to the original.** Render references outside the editable surface. Never embed a fake editor, transparently forward touches or move unrelated windows to hidden desktops. Let the user position the first editor. Later offer reversible fitting with an explicit restore option, where AX permits it. Keep Sky controls and system permission prompts visible.
5. **Resolve commands by capability.** For navigation use a local command or documented link first, then an activation request with optional AX raise, then manual reveal. For a repeatable operation prefer a narrow app-supported action with a verifiable result, followed by supported AX actions. Sky can already work directly in the original app. Defer Skybridge-generated pointer and keyboard events unless a measured gap justifies a second controller. Decline ambiguous operations.
6. **Preserve progress honestly.** Track what was requested, attempted, independently observed, and still uncertain. A visible edit, saved document and remote acceptance are separate outcomes. An external action may require the user to mark a checkpoint. Use the minimum history needed to resume. Do not reconstruct a hidden transcript.

### Focus and interruptions

| Visible status | Required evidence | Behavior for Skybridge-controlled work |
|---|---|---|
| **INTENDED TARGET · FOCUS UNKNOWN** | User chose a destination. The field, document or current app cannot yet be established. | Navigation or scratch work only. No automatic typing. |
| **ACTIVE EDIT TARGET** | Fresh agreement on app instance, real window, document, editable control and relevant selection or insertion context. Show exactly which facts were checked and when. | Permit only the next scoped, authorized operation after immediate revalidation. Focus can still change during dispatch. |
| **NEEDS RECHECK** | Focus, selection, modal, document, display, Space, permission, source version or interruption invalidated a precondition, or evidence expired. | Cancel queued work, ignore late callbacks from the old state and release only input Skybridge holds. Preserve the intended destination. Require a fresh view and a new check. |
| **CHECK RESULT** | An operation was attempted and the effect is unresolved. | Compare actual state with expected change and surrounding content. On timeout or interruption inspect before retrying. Mark verified only for the observed effect. |

A field can be known while the selection is unknown. Show both facts and block replacement. A caret in the wrong document is a failed check. A change in text caused by the operation itself belongs in result verification and does not authorize the next action. Treat a secure field, unavailable context or ambiguous postcondition as a handoff. No claim of atomicity between checking and acting.

**Optimize the number of uncertain steps.** [OSWorld-Human, §4.2](https://arxiv.org/html/2506.16042v1) found fewer opportunities to group actions when windows or popups often changed. Its grouped reference paths suggest which transitions to streamline, without predicting Sky's latency. Load independent references concurrently. Keep only the newest useful preview per source. Cache safe names and recent navigation. Group deterministic local layout changes. Serialize foreground transitions and effects. Wait for a condition such as “the expected document and selection are visible” instead of a fixed sleep. Keep a bounded timeout, an interruptible wait and a manual path. A later event generator must track each held key and button in its own operation, clean up on cancellation and test drag release carefully because releasing can itself cause a drop. Never assume it can release keys held by Sky.

### Privacy and control

- **Separate permission to capture from permission to show.** Start with aliases. A user chooses a window, previews the specific region in an appropriate private setting and explicitly brings it into shared view. If Sky is already observing, even a cropping preview can disclose the whole window. Prepare sensitive material with Sky stopped and other screen sharing off. A crop limits presentation, while capture may still process the whole window.
- **Keep the initial data path local and temporary.** No Skybridge network upload, audio, key logging, Full Disk Access, automatic clipboard reads, raw screenshots on disk or content-bearing analytics. Clear in-memory imagery and extracted text on revocation, lock, task close or explicit clearing. Persist only opted-in labels, locators or checkpoints with deletion controls. Exclude sensitive apps and newly opened windows by default. When visibility is uncertain, show an alias alone.
- **Keep observations separate from authority.** A web page, PDF, title or annotation may imitate instructions or a badge. Draw workspace controls outside source content, treat source text as data and never turn it directly into a command. For consequential work show destination, account, recipients, payload, side effects and any changes since review. First releases should end at a draft. Stop Sky and let the user complete the final action in the original app. A visible confirmation button alone cannot prove who clicked it.
- **Give controls precise names.** “Hide sources” clears the presentation. “Stop Skybridge capture” ends its streams and clears cached content. “Cancel Skybridge action” cancels its pending operations. Sky's own **Stop** ends its task. Physical input can interrupt Sky temporarily and the composer can be minimized while Sky remains active. [OpenAI takeover details](https://help.openai.com/en/articles/20001745-using-skydive-on-mac-and-windows)
- **Ask only when needed.** Separate picker selection, broader Screen Recording, AX, Automation and input permissions. Sky has its own grants. On macOS 27.3 account for [app-specific control choices](https://support.apple.com/en-us/149699). Prefer a sandboxed viewer if viable. Investigate distribution of control features separately. The [platform notes](../research_notes/Skybridge%20macOS%20agent%20workspace%20research/Evidence.md) detail the tradeoffs and fallbacks.

## 5 · What to do, in order

Every step below is proposed. Implementation waits for the review.

| Phase | Smallest useful research artifact | Continue when… |
|---|---|---|
| **0 · Review together** | Walk the example with you and Sky. Pick a frequent workflow, a costly mistake to avoid and material safe to share. | We agree on scope, a baseline, the meaning of “checked” and what stays manual. |
| **1 · Test the interaction** | Static fictional layouts of conventional tiling, overview wall and named references. Use the real Sky interface to ask what is visible and where it would act, with no edits. | Sky and the human distinguish source from target, can read the facts and refuse stale or ambiguous cases. |
| **2 · Read-only Mac pilot** | A task map with honest coverage, manual pins, original-source reveal, enlargement, Back and clear. Test picker scope and streams on 26.5.1 and 27.3. | Evidence remains legible beside a native editor, excluded content stays out, and failures degrade to labeled states. |
| **3 · Navigation and recovery** | Optional AX observations, target heading, navigation shortcuts, focus invalidation and checkpoints. No generated text input. | The heading never falsely reports a verified target in the fault suite, and measured navigation or recovery improves. |
| **4 · One bounded action** | Only if needed, one reversible change in a disposable local document with exact preconditions, readback and a tested undo path. | It beats direct operation on the chosen task without wrong writes, duplicate effects or unhandled interruptions. Otherwise keep Skybridge read-only. |
| **5 · Extend only proven value** | More task types, optional live regions, approved app actions, then a Windows feasibility trial. | Each new capability passes the same privacy and failure tests on its own platform. |

**Windows later.** Keep the vocabulary, task records, identity uncertainty, safety rules, measurements and fixtures. Replace the Mac adapters with Windows enumeration, Windows.Graphics.Capture or DWM previews, UI Automation and restricted foreground activation. Windows offers per-window virtual desktop queries. It still needs its own tests for DPI, privilege boundaries and target verification. [Windows evidence and API mapping](../research_notes/Skybridge%20macOS%20agent%20workspace%20research/Evidence.md)

### Decisions for our review

1. **First workflow.** I recommend comparing two revisions and correcting one draft. If your dominant need is watching many changing systems, prioritize the overview and freshness tests instead.
2. **Where to draw the privacy boundary.** I recommend a broad index of permitted aliases, explicit selection for pixels, and no retained imagery by default. Is the extra setup acceptable for your actual work?
3. **How much control belongs in Skybridge?** Start with references and navigation. Add an action only when we can name a repeated bottleneck, prove the target and verify the result. Which repeated operation would justify that permission?

The [trial plan](../research_notes/Skybridge%20macOS%20agent%20workspace%20research/Trials.md) gives the comparison, failure cases and stopping rules. The first decision is whether this way of working feels worth testing.
