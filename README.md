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

- **My Mac** lists running apps and counts eligible on-screen windows. Click a
  window diagram to switch apps. Select circles to group the windows currently on screen.
  New windows do not automatically join your selection.
- **Add a window** uses the macOS picker to share one window. Pick more for a
  live overview. For group previews, **Preview windows** requests broader Screen
  Recording access and shows the selected group. Review all windows in an app
  before sharing it. Anything shown is visible to anyone watching the screen.
- **Focus left** gives one window more room. Rotate brings the next one around.
  Drag a title bar onto another to exchange positions. Click a preview to enlarge
  it and use Open app to edit in the real application. Previews never forward input.
- **Arrange real windows** moves and resizes two to six eligible windows after
  confirmation. It requires Accessibility access. The floating Restore windows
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
