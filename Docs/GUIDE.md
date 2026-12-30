# Skybridge guide

The [README](../README.md) has the short version. This page has the details.

## Two ways to see your windows

The **Skybridge view** takes over the screen so you can see everything and work on one
thing. **Stack** leaves you on your normal desktop and keeps the other windows in sight at
the side.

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
[Permissions and privacy](../README.md#permissions-and-privacy) for what works without it.

## Features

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
- **Watch tiles** (new in 0.2.0). Keep one part of a window in sight, such as a price or a
  progress bar. Press **Watch part** on a window in the grid and draw a box around it. It
  becomes a small live tile at the top, which glows when that part changes. Click the
  tile to open the real window.
- **Split screen.** Hold a window or Chrome tab in the left bar and drag it onto the open
  app to work in both side by side, up to four at once. Drag one of them by its title
  bar to change places: the others move aside and it locks in when you let go. Drag the
  edge between two windows to make one larger and the other smaller. Press
  **Save as workspace** to keep them together. The **×** on a card takes it out. Needs Accessibility.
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

## Details and limits

- The grid shows your windows live. **All windows** lists every window so you can
  search, check individual ones and choose what is shown. **Show titles** reveals
  document names to anyone watching.
- A small pause icon on a picture means that it stopped updating, for example because the
  window is minimized. Point at the icon to see why and how old the picture is.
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
- **Watch tiles** update up to five times a second and last until you quit Skybridge. If the
  window changes size, the tile stops and asks you to choose the area again. The window
  has to stay open: a browser tab in the background cannot be watched. Some apps stop
  drawing while another app's window covers them, and the tile then says that it may be
  paused. A watched window is captured at a higher resolution than the others.
- **Split screen** has one line between left and right and one between top and bottom.
  Dragging an edge moves the line for every window beside it, so with four windows both
  rows change together. It stops where an app will not get smaller. The sizes last until
  you go back to the grid, and a saved workspace remembers the windows but not their sizes.
- **Arrange windows** needs Accessibility access. Equal layouts keep each window's
  size when the group fits. **Restore windows** returns sizes and positions, but
  not stacking order. Sheets, fixed sizes and ambiguous matches can prevent an
  arrangement or a restore. Restore before quitting, because the undo state is
  kept in memory only.
- **Return to Mac**, or Command-W on the grid, stops the previews, clears the pictures
  and hides Skybridge.

## Status

This is a pilot. Live permission behavior, recovery across several displays and
macOS 27.3 still need real-world validation, and the trials of whether Skydive
works better with Skybridge have not been run. The earlier Map, Compare and Work
modules, the [research](../reports/), the [still image trials](../mockups/) and an
optional fictional test app (`scripts/make-fixtures.sh`) remain in the repository
for development.
