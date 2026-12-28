<p align="center">
  <img src="Docs/media/icon.png" width="112" alt="Skybridge icon">
</p>

<h1 align="center">Skybridge</h1>

<p align="center"><strong>A harness for Skydive on macOS.</strong><br>
Every open window, live, on one screen, with one clear place to act.</p>

![Skybridge showing live previews of every open window](Docs/media/hero.jpg)

Skydive, the ChatGPT mode that sees and controls your Mac, works from what is on
your screen. Skybridge is the harness around it. It fills one display with a live
picture of every open window, so you and Skydive look at the whole desk at once
instead of whichever window happens to be on top. When it is time to act, one
click opens the real window inside Skybridge, and the acting happens there.

Skybridge is an independent project. It is not made by, affiliated with or
endorsed by OpenAI. Skydive offers no API, so nothing here talks to it directly:
Skybridge only arranges what is on screen. Whether Skydive works faster with
Skybridge has not been measured yet. It is also useful by itself as a live
overview of a busy Mac.

![From a crowded desk to the live grid, into one window and back](Docs/media/demo.gif)

The apps and data in these pictures are fictional. They were made for the
captures and are not part of this repository, and the browser shown is a
fictional stand-in for Chrome. Full-size clips:
[overview](Docs/media/skybridge-hero.mp4),
[live previews](Docs/media/skybridge-live-previews.mp4),
[Stack and tabs](Docs/media/skybridge-stack-tabs.mp4),
[Arrange windows](Docs/media/skybridge-arrange.mp4).

## What it does

| A normal desk: most windows are covered | The same windows in Skybridge, all visible and live |
|---|---|
| ![A desk of overlapping windows](Docs/media/before.jpg) | ![The same windows in Skybridge](Docs/media/hero.jpg) |


- **Live previews by default.** Open Skybridge and every window on your Mac
  appears as a live, read-only picture. There is nothing to select first.
- **On and off from the menu bar.** Click the Skybridge icon in the menu bar to
  enter, and click it again to go back to your Mac. Right-click for more commands.
- **Open the real thing.** Previews never take input. Click one, or its **Open**
  button, to get the real window.
- **Work inside Skybridge.** Click a window in the grid and the real one opens
  alone on the Skybridge background, with your other windows live in a switcher
  on the left. Type and click as usual, switch with one click, and choose **Back to
  grid** to put every window back where it was. Needs Accessibility.
- **Stack.** Keep the group in a small floating window beside the app you are
  working in. Its previews stay live, and they grow and reflow as you resize it.
- **Needs attention.** When an app has a question open, gets a new Dock badge or may
  have finished its work, a card appears at the top of the grid and its window gets a
  colored outline. Click the card to go there. It clears when the question is answered.
- **Compare and arrange.** Enlarge one preview, drag title bars to swap places, or
  use **Focus left**, **Rotate** and **Equal grid**. **Arrange windows** places two
  to six real windows side by side, and **Restore windows** puts them back.
- **Browser tabs.** Every open Chrome tab is listed by title, in the grid and in
  Stack. One click selects the tab and brings its window forward, with no need to
  open Chrome first and then find the tab.
- **Workspaces.** Save a named group of windows and recall it later.
- **Backgrounds.** Choose Sunset, Ocean, Aurora or Graphite on the first-open
  screen or from the Desktop menu.
- **One-click updates.** The downloaded app can check for a new version and install it.

### Stack and browser tabs

Stack floats beside the window you are working in. Each cell is live, and the
browser's tabs are listed underneath.

![Stack beside a working window, with the tab list](Docs/media/stack.jpg)

One click on a tab in the grid or in Stack selects it and brings its window
forward.

![A browser tab opened in one click](Docs/media/tabs.jpg)

### Arrange windows

Two to six real windows placed side by side, with a control to put them back.

![Six windows arranged side by side](Docs/media/arrange.jpg)

### First open

![The first-open screen with the two permissions](Docs/media/welcome.jpg)

## Install

Download the disk image from the
[Releases page](https://github.com/rthomas24/skybridge/releases) and follow the
[install steps](Docs/INSTALL.md). You need macOS 14 or later, not Xcode.

## Build it yourself

With Xcode 26 installed, run these commands from the project folder.

    swift test
    scripts/make-app.sh
    open dist/Skybridge.app

The build script signs the app with an available signing identity and falls back
to ad hoc signing. It does not notarize the build. macOS ties permission grants to
the signature, so an ad hoc build asks for its permissions again after every
rebuild. Use a real signing identity to keep them.

## Using it

- The grid shows your windows live. **All windows** lists every window so you can
  search, check individual ones and choose what is shown. **Show titles** reveals
  document names to anyone watching.
- Remove a preview with its close button. **Stop capture** ends every preview, and
  **Start live previews** brings them back.
- **Add a window** uses the macOS single-window picker. Cancel or wait 30 seconds
  if it fails to appear.
- Grid previews are normally capped at the size of the real window. Use the arrows
  on a preview to enlarge it. Escape backs out of an enlarged view or an
  arrangement.
- **Click a preview** to work in that window inside Skybridge. The Dock stays hidden
  until the pointer reaches it. The app's menus stay in the menu bar, and Command-Tab
  to another window of the group switches to it.
  Windows in full screen, minimized or on another Space, and two windows of one app
  with the same title and place, open on the desktop instead.
- **Stack** opens the first window and keeps the rest in the floating window.
  Click a preview there to switch, or go back to the grid.
  With Accessibility it has its own section on the right: windows that reach into it
  are moved left, and narrowed only if they are too wide, then put back when you turn
  Stack off. Drag its left edge to change the width. A window that cannot get narrow
  enough stays partly behind it, and full screen Spaces and other displays are not
  affected.
  It hides while you are in Skybridge and comes back when you go to another app,
  until you choose **Turn off Stack** or leave Skybridge.
- **Tabs** appear as a row of buttons above the toolbar and as a list in Stack
  while Chrome is running. This needs Accessibility access. Tabs are listed by
  title only, with no picture of background tabs. Safari and Firefox are not
  supported, other Chromium browsers are untested, and tabs in minimized windows
  or on other Spaces may be missing.
- **Workspaces** saves ordered groups for recall. Only the name, the number of
  windows and an identifier are stored. After a restart, select the windows in
  order, open the saved group and choose **Relink**. Relink requires the saved
  number of windows. To change that number, use
  **Manage workspaces → Replace with current windows**.
- **Arrange windows** needs Accessibility access. Equal layouts keep each window's
  size when the group fits. **Restore windows** returns sizes and positions, but
  not stacking order. Sheets, fixed sizes and ambiguous matches can prevent an
  arrangement or a restore. Restore before quitting, because the undo state is
  kept in memory only.
- **Return to Mac** stops the previews, clears the pictures and hides Skybridge.

## Permissions and privacy

Skybridge asks for two macOS permissions. You can turn either off at any time in
System Settings → Privacy & Security.

| Permission | Needed? | What it is used for |
|---|---|---|
| Screen & System Audio Recording | Required for previews | Reading the picture of each window so it can be shown live. Skybridge captures pictures only, never audio. |
| Accessibility | Optional, recommended | Bringing the exact window you pick to the front, moving and resizing real windows when you work inside Skybridge, use Stack or arrange windows, reading and switching Chrome tabs, noticing open questions and Dock badges, and telling closed windows from hidden ones. |

Without Accessibility, previews, the grid, Stack and workspaces all still work.
**Open** then brings the app forward instead of one particular window. Working inside
Skybridge, arranging, the tab list and most alerts are unavailable, and a closed window
can take longer to leave the grid. No other permission is used: tabs
are read through Accessibility, not through Apple Events.

What happens to your data:

- **Every window is shown.** Previews start by themselves and include every
  window, also password managers, messages and anything else that is open. Remove
  the previews you don't want on screen, or stop capture.
- **Pictures are never saved.** Previews are live frames held in memory. They are
  not written to disk and not recorded. They are cleared when you stop capture,
  return to your Mac, lock the screen, put the Mac to sleep or quit.
- **Nothing about you or your windows is sent anywhere.** The only network requests are
  for updates: Skybridge reads a small file on GitHub to see whether there is a new
  version, and downloads it if you say so. It asks before it checks by itself, and you
  can change that in the Skybridge menu. Like any web request, this shows GitHub your IP
  address, and the version you have.
- **Anything else watching your screen sees the previews too.** A screen share, a
  recording, or an assistant such as Skydive sees whatever Skybridge shows, and
  handles it under its own rules. With Skydive that means the pictures go to
  OpenAI's service. A window that was hidden behind others stops being private
  once its preview is on screen.
- **Skybridge never types or clicks for you.** It does not generate keyboard or
  pointer input. With Accessibility it can raise, move and resize windows and
  select a browser tab, and nothing else.
- **Tab titles are shown too.** With Accessibility allowed, the titles of open
  Chrome tabs are listed, including tabs in Incognito windows. Skybridge reads
  titles and which tab is selected, never addresses or page content. Titles are
  held in memory while Skybridge is showing, cleared when it is hidden or the
  screen locks, and never saved.
- **Alerts do not read your messages.** Skybridge checks whether a question is open and
  what number is on a Dock badge, not what the question says. An alert names only the app
  and the reason. "May be done" is a guess, made when a busy window goes still.
- **What is written to disk.** Settings only, on this Mac: no pictures, no
  window titles, no tab titles and no list of your windows. Your privacy settings
  and any tasks are kept in
  `~/Library/Application Support/Skybridge/workspace.json`. Named workspaces (a
  name, a window count and an identifier) and your background choice are kept in
  the app's preferences. Delete the file or the preferences to forget them.

## Status

This is a pilot. Live permission behavior, recovery across several displays and
macOS 27.3 still need real-world validation, and the trials of whether Skydive
works better with Skybridge have not been run. The earlier Map, Compare and Work
modules, the [research](reports/), the [still image trials](mockups/) and an
optional fictional test app (`scripts/make-fixtures.sh`) remain in the repository
for development.

Updates use [Sparkle](https://sparkle-project.org), whose license is included in the app.
