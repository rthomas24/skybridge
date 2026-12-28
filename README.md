<p align="center">
  <img src="Docs/media/icon.png" width="112" alt="Skybridge icon">
</p>

<h1 align="center">Skybridge</h1>

<p align="center"><strong>A harness for Skydive on macOS.</strong><br>
Every open window, live, on one screen, with one clear place to act.</p>

![The Skybridge view: eight app windows, live, on one screen](Docs/media/skybridge-view.jpg)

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

## Two ways to see your windows

Skybridge has two views of the same live windows. The **Skybridge view** takes over
the screen so you can see everything and work on one thing. **Stack** leaves you on
your normal desktop and keeps the other windows in sight at the side.

| | Skybridge view | Stack |
|---|---|---|
| **Where it is** | The whole screen | A section on the right of your normal desktop |
| **What you see** | Every window at once in a large grid | The app you are using, with a small live card for each window |
| **When you click a window** | The real app opens alone inside Skybridge, with the others in a switcher on the left | The real app comes to the front of your desktop |
| **Your other windows** | Out of sight until you go back | Still where you had them, kept to the left of the section |
| **How to open it** | Click the Skybridge icon in the menu bar | Choose **Stack** at the bottom of the grid |
| **How to leave it** | Click the icon again, or choose **Return to Mac** | Choose **Back to grid**, then **Turn off Stack** |
| **Good for** | Finding a window, checking on everything, focusing on one app | Working in one app while you keep an eye on the rest |

You can use both. Stack hides while you are in the Skybridge view and comes back when
you go to another app. The table describes Skybridge with Accessibility allowed. See
[Permissions and privacy](#permissions-and-privacy) for what works without it.

### The Skybridge view

Click the icon in the menu bar and every open window is on one screen, live. Click one
and the real app opens by itself inside Skybridge. The other windows wait in the
switcher on the left, and **Back to grid** shows them all again.

![From a crowded desk to the grid, into one app and on to two others](Docs/media/skybridge-view.gif)

| A normal desk: most windows are covered | One app open inside Skybridge |
|---|---|
| ![Eight overlapping windows on a normal desktop](Docs/media/desktop.jpg) | ![The Claude window alone inside Skybridge, with the other windows in a switcher on the left](Docs/media/work-inside.jpg) |

### Stack

Stack has its own section on the right of your normal desktop, with a live card for
each window. Windows that reach into it are moved left, and go back when you turn Stack
off. Click a card to bring that window to the front, or hold and drag it to change the
order.

![Stack beside the desktop: one click on a card brings its window forward](Docs/media/stack.gif)

![Stack on the right of the desktop, with Chrome's tabs listed under the cards](Docs/media/stack.jpg)

Full-size clips: [Skybridge view](Docs/media/skybridge-view.mp4),
[Stack](Docs/media/stack.mp4) and [needs attention](Docs/media/needs-attention.mp4).

**About these pictures.** They show Skybridge running with demo windows. The windows are
stand-ins made for the recording, with invented content, and are not the real apps. The
desktop, menu bar, Dock and pointer around them are drawn for the demo too. App names and
icons belong to their owners, who have no connection to Skybridge and do not endorse it.

## What it does

- **Live previews by default.** Open Skybridge and every window on your Mac
  appears as a live, read-only picture. There is nothing to select first.
- **Only in the menu bar.** Skybridge has no Dock icon and is not in Command-Tab. Click
  its icon in the menu bar to enter, and click it again to go back to your Mac.
  Right-click for more commands, including **Quit Skybridge**. If the icon is out of
  sight, open Skybridge again from Applications or Spotlight.
- **Open the real thing.** Previews never take input. Click one, or its **Open**
  button, to get the real window.
- **Work inside Skybridge.** Click a window in the grid and the real one opens
  alone on the Skybridge background, with your other windows live in a switcher
  on the left. Type and click as usual, switch with one click, and choose **Back to
  grid** to put every window back where it was. Needs Accessibility.
- **Stack.** Keep a live card for every window in a section on the right of your normal
  desktop, while you work in any app beside it.
- **Needs attention.** When an app has a question open, gets a new Dock badge or may
  have finished its work, a card appears at the top of the grid and its window gets a
  colored outline. Click the card to go there. It clears when the question is answered.
- **Compare and arrange.** Enlarge one preview, hold and drag a card anywhere in the
  grid while the others make room, or use **Focus left**, **Rotate** and **Equal
  grid**. **Arrange windows** places two to six real windows side by side, and
  **Restore windows** puts them back.
- **Browser tabs.** Every open Chrome tab is listed by title, in the grid and in
  Stack. One click selects the tab and brings its window forward, with no need to
  open Chrome first and then find the tab.
- **Workspaces.** Choose the windows that belong together, name them, and switch to them
  with one click.
- **Color schemes.** Choose Sunset, Ocean, Aurora or Graphite when you first open
  Skybridge, and change it any time with **Settings** at the top of the grid or ⌘,.
- **Dock.** It hides automatically while Skybridge is open. **Settings** can keep it in
  view, together with the menu bar. This changes nothing in System Settings.
- **Open with Skydive.** Turn this on in **Settings** and Skybridge opens when you start
  talking to Skydive, with its microphone button or its shortcut. It is off at first, and
  Skybridge has to be running in the menu bar.
- **One-click updates.** The downloaded app can check for a new version and install it.

### Needs attention

Alerts are pink to violet, so they stand out from everything else. Here ChatGPT has a
question open.

![A needs attention card above the grid and an outline around the ChatGPT window](Docs/media/needs-attention.jpg)

### Browser tabs

Chrome's tabs are listed by title in both views. One click selects a tab and brings its
window forward.

![A Chrome tab opened with one click from Stack](Docs/media/tabs.jpg)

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
  until the pointer reaches it, unless **Settings** says to always show it. The app's menus stay in the menu bar, and Command-Tab
  to another window of the group switches to it.
  Windows in full screen, minimized or on another Space, and two windows of one app
  with the same title and place, open on the desktop instead.
- **Stack** opens the first window and shows a card for each window beside your desktop.
  Click a preview there to switch, or go back to the grid. Hold and drag a preview to
  change the order, which the grid then shows too, until you quit Skybridge.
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
  or on other Spaces may be missing. Hold and drag a tab in Stack to change the order of
  the list. Chrome keeps its own order.
  Each shows its website's icon, cut from the picture Skybridge already takes of the
  Chrome window, so no site is contacted and no browser file is read. A tab shows
  Chrome's icon when its own cannot be seen, such as when the tab is very narrow.
- **Create a workspace**, at the top left, opens a picture of each window. Click the ones
  you want, give the group a name if you like, and choose **Create workspace**. Your
  workspaces then sit side by side at the top: click one to see only its windows, or
  **All** to see everything. The **…** beside the open one, or a right-click on any of
  them, lets you edit its windows and name or remove it.
  Clicking a workspace also opens any of its apps that are closed, behind the grid, and
  shows their windows as they arrive. This works after Skybridge or your Mac restarts.
  A window that stayed open is found again exactly. An app that was closed is shown with
  the windows it opens by itself: Skybridge cannot reopen a particular document, page or
  folder. Whether those come back is up to the app and to **Close windows when quitting an
  application** in System Settings → Desktop & Dock.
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

Without Accessibility, previews, the grid, Stack and workspaces all still work. Stack then
floats over your windows, and you can drag it out of the way.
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
  can change that in **Settings**. Like any web request, this shows GitHub your IP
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
- **Open with Skydive does not listen.** While it is on, Skybridge asks macOS whether
  Skydive is using the microphone, yes or no. It never opens the microphone, and it
  hears no sound and sees no keys.
- **What is written to disk.** Settings only, on this Mac: no pictures, no
  window titles, no tab titles and no list of windows outside your workspaces. Your
  privacy settings and any tasks are kept in
  `~/Library/Application Support/Skybridge/workspace.json`. Workspaces and your color
  scheme, Dock and Skydive choices are kept in the app's preferences. A workspace is its
  name and, for each window, the app and the number macOS gave that window. Remove a workspace to forget it, or
  delete the file and the preferences to forget everything.

## Status

This is a pilot. Live permission behavior, recovery across several displays and
macOS 27.3 still need real-world validation, and the trials of whether Skydive
works better with Skybridge have not been run. The earlier Map, Compare and Work
modules, the [research](reports/), the [still image trials](mockups/) and an
optional fictional test app (`scripts/make-fixtures.sh`) remain in the repository
for development.

Updates use [Sparkle](https://sparkle-project.org), whose license is included in the app.
