# Skybridge

A switchable desktop for macOS 14 and later. Skybridge fills one display on the
current Space. It can gather several windows into one view and put real, editable
windows side by side. Finder, Mission Control and your other Spaces remain available.

## Run

With Xcode 26 installed, run these commands from the project folder.

    swift test
    scripts/make-app.sh
    open dist/Skybridge.app

Use the signed bundle for permission tests. The build script prefers an available
signing identity and falls back to ad hoc signing. It does not notarize the build.

## Try it

- **My Mac** lets you search and check individual windows. Show titles reveals
  document names to anyone watching. Select all applies to the filtered list.
- **Preview selected** uses Screen Recording access. **Add a window** uses
  the macOS single-window picker. Cancel or wait 30 seconds if it fails to appear.
  Use Permissions to check access and reopen the relevant System Settings page.
- Grid previews are read-only and normally capped at the source size. Click to
  open the real window, then act there. Use the arrows to enlarge. Drag a title
  bar to swap, or use **Focus left**, **Rotate** and **Equal grid**.
- **Stack** opens the first window and keeps the group in a floating switcher.
  Click a row to switch sources. **Back to grid** returns to the comparison.
- **Workspaces** saves ordered groups for recall. Only the name, count and group
  identifier persist. After restart, select the windows in order, open the saved
  group in Workspaces, review the numbered list and choose **Relink**. Enable
  **Show titles** to distinguish documents from the same app before sharing.
  Relink requires the saved number of windows. To change that number, use
  **Manage workspaces → Replace with current windows**. Other previews can remain live while
  viewing a subset. Use All previews to see them or Stop capture to end all.
- **Arrange windows** immediately places two to six eligible windows with
  Accessibility access. Equal layouts preserve size when the group fits. The floating Restore windows
  control returns sizes and positions, without restoring stacking order. Ambiguous
  matches, sheets, fixed sizes and other constraints can prevent arrangement or
  restoration. Restore before quitting. Undo state is in memory only.
- **Kyoto demo** has four interactive sample panes. Try the itinerary, expenses,
  local clock and simulated train countdown. The data is disposable. Switching to
  the demo does not stop existing live streams.
- **Return to Mac** stops sharing, clears pictures and hides Skybridge. Escape
  backs out of an enlarged view or arrangement first. Use the menu bar grid icon
  or reopen the app to return. Stop capture clears consent for the next group.

Skybridge never synthesizes keyboard or pointer input. The desktop replaces the
earlier Map, Compare and Work shell. The underlying modules, [research](reports/),
[still image trials](mockups/) and optional fictional test app
(`scripts/make-fixtures.sh`) remain for development. Earlier workspace JSON is
left in place. This is a pilot. Live permission behavior, multi-display recovery,
macOS 27.3 and speed improvements with Sky still need real-world validation.
