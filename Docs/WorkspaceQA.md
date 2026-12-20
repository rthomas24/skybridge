# My Mac workspace trial

**Question** — Does a named group reduce the work of returning to the correct windows after an interruption?

## Observed on the user's Mac

- **Earlier build, before broad access.** The private picker showed Finder and Chrome individually. In separate runs with either preview active, the next Add a window left “Choosing…” on screen without a visible picker. Stop capture recovered. Clicking the Finder image enlarged its tile. The overview showed colored outlines and selected all four fixtures together. The Kyoto checklist, swap, focus and rotate worked.
- **Later run with Screen Recording and Accessibility granted.** The user arranged all four fixtures in a 2 × 2 layout and observed their original frames return on restore. The plan read 240 and the revision 216. The user changed Internal from 240 to 216, reverted it and verified External was unchanged. Stack showed four items. Recalling *QA fixtures* preserved the order within the same session.
- **Before the picker return fix.** Picking External followed by Internal left the picked window covering the grid until another click. Occluded sources required the Window menu. After restart, the user confirmed that relinking required reselecting windows and choosing Replace. Show titles distinguished the cards, but the replacement dialog repeated the app name. The overview icon had not yet been tried. A timed native baseline remains unverified. The earlier missing picker and the later foreground issue have different symptoms. Neither establishes a root cause.

- **First picker return fix.** The user found both occluded fixtures with the macOS overview icon. Both pictures appeared unobstructed. The toolbar was missing and the menu bar still belonged to Fixtures. Both traces ended at 50 ms with a non-key grid and an unknown or unrelated foreground app. The user subsequently verified all four numbered relink titles and same-session order recall after rotating. With nothing selected the initial sheet incorrectly said Save.
- **Retest.** Check the toolbar and keyboard focus separately from visibility. Pick External and Internal without a header click. Check that Add a window works again directly after each pick. Open a disconnected workspace with no selection and verify its name and Choose windows action.

- **Second picker return fix.** Both runs reported an unrelated foreground process for every sample. The source no longer obscured the grid, but the toolbar remained inaccessible until clicking the header. Test the next build with the same sequence. Check below the header as well as above the Dock.
- **Relink safeguards, live check.** After restart, two selections for the four-window group offered Choose windows with no Relink action. After stopping the two previews and enabling Show titles, the four selected fixture names appeared in order in the sheet before preview. Canceled without saving and returned Show titles to off.

## Setup

Open the four fictional Skybridge Fixtures windows. Keep their locations and sizes the same at the start of every run. Use the signed app and record the OS build, display size, permissions already granted and app revision. Do not change permissions mid-run. Use the private picker unless testing broad access separately.

## Run the same task three ways

1. **Native macOS** — Use Mission Control, app switching or the Window menu as usual.
2. **My Mac, manual** — Select individual windows each time. Verify selecting one fixture leaves its siblings unselected.
3. **My Mac, named** — Save Signed plan, Budget revision 3 and Launch — Internal as *Review*. Save Launch — External alone as *Reference*. Count setup separately. Switch sets through Workspaces. If a window cannot be identified, record the extra steps needed to check it.

Start with External in front. Return to the three review windows, read the two seat counts, and identify the destination. Interrupt by bringing External back to the front. Return to Review, verify the intended draft, and change 240 to 216 in the real Internal editor. Read back the sentence and verify External is unchanged. Reset the disposable draft before repeating. Never type into a preview.

In My Mac, also check that focus, rotate and title-bar swaps retain the same three sources. Record these as separate layout checks. If Accessibility is already available, arrange the three real windows and restore them. Compare their positions and sizes to the starting layout. Otherwise verify the explanation and mark movement untested.

## Counting and acceptance

Count one action per click, keyboard shortcut, drag, scroll gesture or uninterrupted text entry. Count menu opening and item selection separately. Include retries, confirmations, permission interruptions and recovery. Record actions and elapsed seconds for setup, first reveal, return after interruption, and edit through readback. Use at least three runs per method, rotating order. Compare median return actions and total actions including setup. Report failures alongside the medians. A faster wrong result fails.

| Method / run | Setup | First reveal | Return | Edit and verify | Result / retries |
| --- | --- | --- | --- | --- | --- |
| Record actions and seconds per phase | | | | | |

## Sequential private picker regression

Use Add a window for every pick, even when broad access is available. Start each pair with no streams. Run External → Internal, Internal → External, Finder → Chrome and Chrome → Finder. Use a disposable folder and a blank browser window. Keep an existing grant unchanged. Record a missing-grant run separately if such a machine is available.

1. Pick the first window. Record picker visibility, time to first picture and whether Skybridge returns to the front without a click.
2. With the first stream still running, pick the second. Before touching anything, check whether the picker appeared, whether it dismissed, which window is in front, and whether both distinct previews are visible. Count any click needed to uncover the grid as a failure. If one picture is hidden, distinguish an occluded grid from a missing second stream. Change harmless fixture content to check for updates.
3. Repeat step 2 with system cancellation, then with Skybridge's Cancel control. Dismiss any remaining system picker before retrying. The first preview must survive both cancellations. Retry twice without Stop capture. Check for duplicate tiles or delayed selections.
4. Leave a request unanswered for 30 seconds. Expect a visible timeout, an enabled Add a window control and no loss of the first preview. Dismiss any old picker and retry. Record if the app stays in a choosing state or needs Stop capture to recover.
5. Stop capture. Verify all pictures disappear and stay absent until explicitly picked again. Repeat with the incoming source occluded. Record Window menu use separately from selecting through the overview.

| Pair / revision / grants | Picker visible | Both updating | Frontmost after pick | Extra clicks / seconds | Cancel / timeout / retry |
| --- | --- | --- | --- | --- | --- |
| One row per run | | | | | |

## Recovery checks

- Close a saved window and open a lookalike. Verify the missing entry cannot silently target its replacement. Relaunch and explicitly relink the group. Confirm saved names alone never start streams.
- With broad capture or Accessibility unavailable, verify the permission explanation and a usable return path. Record blocked cases separately from successful grants.

**Verified in isolated tests** — Independent selection, three simulated picker streams and named-group identity checks, including relinking after restart. **Pending in the controlled comparison** — Repeatable live picker recovery and measured action savings. Synthetic previews do not establish system picker behavior. The user’s successful movement and restoration checks apply to the four fixtures on the tested setup.
