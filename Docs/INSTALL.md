# Install Skybridge

Get Skybridge only from its
[Releases page](https://github.com/rthomas24/skybridge/releases). Do not install a
Skybridge disk image from anywhere else, or one marked LOCAL TEST ONLY.

You need a Mac with macOS 14 or later. The app is built for both Apple silicon and Intel.
You do not need Xcode.

## Install

1. Download `Skybridge-<version>.dmg` from the Releases page and open it.
2. Drag **Skybridge** onto the **Applications** shortcut in the window that opens.
3. Eject the disk image, then open Skybridge from your Applications folder.
4. macOS says that Skybridge was downloaded from the internet and asks whether you want to
   open it. Choose **Open**.

If macOS says instead that it cannot check Skybridge for malicious software, or that the
app is damaged, stop. Move it to the Trash, download it again from the Releases page, and
[report it](https://github.com/rthomas24/skybridge/issues) if it happens twice. A correct
download does not show that message.

## Allow live previews

Skybridge opens on a screen titled **Turn on live previews**. It lives in the menu bar at
the top of the screen and has no Dock icon. To quit it, right-click that icon.

**Screen Recording (needed for previews)**

1. Choose **Allow** next to Screen Recording. macOS shows its own request; follow it to
   System Settings. If you closed it, choose **Open Settings** in Skybridge.
2. In **Privacy & Security → Screen & System Audio Recording**, switch **Skybridge** on.
   macOS may ask for your password or Touch ID.
3. If macOS offers to quit and reopen Skybridge, accept. Otherwise choose **Quit and
   reopen** in Skybridge.

The macOS name for this setting mentions audio. Skybridge captures pictures only.

**Accessibility (optional, recommended)**

1. Choose **Allow** next to Accessibility, then **Open System Settings** in the macOS
   request.
2. In **Privacy & Security → Accessibility**, switch **Skybridge** on.

Without it, previews still work, but Skybridge cannot open one exact window inside
Skybridge, arrange windows, list Chrome tabs or show most alerts.

You can also choose **Continue without previews**. **Set up** at the top right brings the
permissions back later. The README explains
[what each permission is used for](../README.md#permissions-and-privacy).

## If a permission does not take effect

- Quit Skybridge and open it again.
- If the switch is already on but Skybridge still asks, select Skybridge in that list,
  remove it with **−**, and add it again with **+**.
- Make sure you are opening the copy in Applications, not the one in the disk image.

## Update or remove

To update, right-click the menu bar icon and choose **Check for Updates…**. If there is a new version, choose **Install Update** and Skybridge replaces
itself and reopens. Your settings stay, and so should both permissions. Skybridge also asks
once whether it may check by itself. When it finds a new version that way, an arrow
appears beside the menu bar icon.

You can always update by hand instead: quit Skybridge, drag the new version from the
[Releases page](https://github.com/rthomas24/skybridge/releases) into Applications and
choose **Replace**.

To remove it, quit Skybridge, move it to the Trash, and remove it from both lists in
Privacy & Security. Its settings are in `~/Library/Application Support/Skybridge`.
