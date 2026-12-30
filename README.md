<p align="center">
  <img src="Docs/media/icon.png" width="112" alt="Skybridge for Mac app icon">
</p>

<h1 align="center">Skybridge</h1>

<p align="center"><strong>See every open window on your Mac, live, on one screen.</strong><br>
Click one to work in it. A harness for Skydive, the ChatGPT computer-use mode.</p>

<p align="center"><a href="https://github.com/rthomas24/skybridge/releases/latest"><strong>Download for Mac</strong></a> · <a href="Docs/GUIDE.md">Guide</a> · <a href="https://github.com/rthomas24/skybridge/issues">Report a problem</a></p>

![Skybridge turns a crowded Mac desktop into a grid of live window previews, and one click opens the real window](Docs/media/see-everything.webp)

Skybridge is a macOS menu bar app for finding, switching and arranging windows. It shows
live previews of all your open windows in a grid, with split screen, saved workspaces and
a live side panel called Stack.

## Install Skybridge in three steps

1. **[Download Skybridge](https://github.com/rthomas24/skybridge/releases/latest)**, open the
   `.dmg` file, and drag Skybridge into Applications. [Install steps](Docs/INSTALL.md).
2. **Allow Screen Recording**, so it can show your windows. Allow **Accessibility** too, so
   it can open and arrange them. [What each one is for](#permissions-and-privacy).
3. **Click the Skybridge icon in the menu bar.** Click it again to go back to
   your Mac. Skybridge has no Dock icon; right-click the menu bar icon to quit.

You need macOS 14 or later. So far it has been tested on Apple silicon with macOS 26.

## What you can do

### Watch one part of any window

Draw a box around a number, a score or a progress bar. It becomes a small live tile above
the grid that glows when it changes, and one click opens the window.

![A box is drawn around one number in a window, it becomes a live Skybridge watch tile beside five others, and a click on the tile opens the window](Docs/media/watch-tiles.webp)

### Save windows as a workspace

Pick the windows that belong together and give them a name. Switch between groups with one
click.

![Three Mac windows are picked and saved as a Skybridge workspace, which then opens with one click](Docs/media/workspaces.webp)

### Drag windows into the order you want

Hold a window's card and drag it. The others move out of the way.

![A live window preview is dragged across the Skybridge grid while the others make room](Docs/media/drag.webp)

### Keep live window previews beside your work with Stack

Work on your normal desktop with a live card for each window at the side. Click a card to
switch.

![Stack, a panel of live window previews at the side of the Mac desktop: one click on a card brings its window forward](Docs/media/stack.webp)

### Find an open Chrome tab

Every open Chrome tab is listed by name. One click opens the right one.

![Open Chrome tabs listed by name in Skybridge, where one click opens the right tab](Docs/media/tabs.webp)

### Work in split screen with up to four windows

With a window open in Skybridge, drag another one, or a Chrome tab, from the left bar onto
it. Up to four fit side by side. Drag the edge between two windows to make one bigger and
the other smaller, or drag one by its title bar to change places. Save them as a workspace
if you like.

![Windows are dragged into a Mac split screen until four share it, then one is moved by its title bar](Docs/media/split.webp)

**Also in Skybridge:** alerts when an app needs you, four color schemes, and an option to
open by itself when you start talking to Skydive. The [guide](Docs/GUIDE.md) covers
everything.

## How it works with Skydive

Skydive, the ChatGPT mode that sees and controls your Mac, works from what is on your
screen. Skybridge puts every window on that screen, so you and Skydive look at the same
thing. When it is time to act, one click opens the real window.

Skybridge is an independent project. It is not made by, affiliated with or endorsed by
OpenAI, and it does not talk to Skydive directly. Whether Skydive works faster with it has
not been measured yet.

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
  pointer input. With Accessibility it acts only on what you choose: it raises, moves
  and resizes windows, brings back a minimized or hidden one you open, and selects
  a browser tab. When you drag a Chrome tab into a split it uses Chrome's own menu
  commands to give the tab its own window, and to put it back.
- **Tab titles are shown too.** With Accessibility allowed, the titles of open
  Chrome tabs are listed, including tabs in Incognito windows. Skybridge reads
  titles and which tab is selected, never addresses or page content. Titles are
  held in memory while Skybridge is showing, cleared when it is hidden or the
  screen locks, and never saved.
- **Alerts do not read your messages.** Skybridge checks whether a question is open and
  what number is on a Dock badge or in a window or tab title, such as "(3) Inbox", not
  what the question says. An alert names only the app
  and the reason. "May be done" is a guess, made when a busy window goes still.
- **Open with Skydive does not listen.** While it is on, Skybridge asks macOS whether
  Skydive is using the microphone, yes or no. It never opens the microphone, and it
  hears no sound and sees no keys.
- **What is written to disk.** Only what Skybridge needs, on this Mac: no pictures, no
  window titles and no tab titles. Your
  privacy settings and any tasks are kept in
  `~/Library/Application Support/Skybridge/workspace.json`. While Stack is on, the numbers
  and positions of the windows it moved are kept in `stack-windows.json` beside it, so they
  can go back even after a crash. That file goes away when Stack is turned off. Workspaces and your color
  scheme, Dock and Skydive choices are kept in the app's preferences. A workspace is its
  name and, for each window, the app and the number macOS gave that window. Remove a workspace to forget it, or
  delete the file and the preferences to forget everything.

## Build it yourself

With Xcode 26 installed, run these commands from the project folder.

    swift test
    scripts/make-app.sh
    open dist/Skybridge.app

The build script signs the app with an available signing identity and falls back
to ad hoc signing. It does not notarize the build. macOS ties permission grants to
the signature, so an ad hoc build asks for its permissions again after every
rebuild. Use a real signing identity to keep them.

## More

- [Guide](Docs/GUIDE.md): every feature, the two views compared, and known limits
- [Installing a finished build](Docs/INSTALL.md)
- [Making a release](Docs/RELEASING.md)

This is a pilot. The [guide](Docs/GUIDE.md#status) says what still needs testing.

**About these pictures.** They show Skybridge running with demo windows. The windows are
stand-ins made for the recording, with invented content, and are not the real apps. The
desktop, menu bar, Dock and pointer around them are drawn for the demo too. The camera
moves were added afterwards, and brief moments are cut out while windows settle into place.
The watch tiles clip is a short film made from Skybridge's own screens and invented windows:
the flying pieces, large tiles, sparks and speed are effects.
App names and icons belong to their owners, who have no connection to Skybridge and do not endorse it.

Updates use [Sparkle](https://sparkle-project.org), whose license is included in the app.
