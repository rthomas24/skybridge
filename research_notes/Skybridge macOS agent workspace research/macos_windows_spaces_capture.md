# macOS windows, Spaces, displays and capture: what a third-party app can actually see and do

Research date: 2026-12-19. Scope: macOS 14 Sonoma, 15 Sequoia, 26 Tahoe, and 27 Golden Gate.

**Reader note 1 (premise correction).** The brief said the current macOS is 26 Tahoe. It is not: macOS 27 "Golden Gate" shipped in mid-September 2026 and 27.3 shipped on 2026-12-14. Several findings below are 27-specific and one (the 27.3 permission split) changes the design constraints for any agent-control product. Tahoe facts are still recorded because it is the previous release and many users remain on it.

**Reader note 2 (labels).**
- `[V]` VERIFIED: primary Apple page or project source file that I opened this session.
- `[C]` COMMUNITY: credible secondary report (forum poster, issue thread, maintainer comment) that I opened.
- `[C-search]` seen only in a search-result summary; the page itself was not opened.
- `[U]` UNVERIFIED / hypothesis.
- Private APIs are always marked PRIVATE. None of them is supported by Apple.

**Reader note 3 (quote fidelity).** Apple documentation pages, release notes and the cooperative-activation article were returned as raw markdown and are quoted directly. WWDC transcripts, forum threads, GitHub issues and source files were relayed through a summarising fetch tool; quotes from those are as relayed and should be spot-checked before publication.

---

## 1. Window and app enumeration: what do NSWorkspace, CGWindowList and SCShareableContent return, and what needs Screen Recording?

### Takeaway
Public APIs can list every window in the session, including off-screen ones, with ID, bounds, layer and owner PID; titles need Screen Recording permission, and which other keys are gated is undocumented and has changed between releases. No public API reports which Space a window is on, and the Accessibility window list of an app covers only the current Space.

### Cited Findings

CGWindowListCopyWindowInfo (public)
- `[V]` Available since macOS 10.5; the current doc page shows no deprecation. It "generates and returns information about the selected windows in the current user session", and "generating the dictionaries for system windows is a relatively expensive operation". The page documents no permission requirement. — [Apple: CGWindowListCopyWindowInfo](https://developer.apple.com/documentation/coregraphics/cgwindowlistcopywindowinfo(_:_:))
- `[V]` Apple's 2019 statement of the privacy model: the function returns metadata for windows "on or off screen", including size, position, window ID, and the owning app's name and PID. "The window name and sharing state are not available, unless the user has preapproved the app for screen recording." It "never triggers an authorization prompt, instead it filters the set of metadata that it returns". — [WWDC19 session 701, Advances in macOS Security](https://developer.apple.com/videos/play/wwdc2019/701/)
- `[C]` Conflict with the above: a developer reports that on macOS 26 Tahoe, without Screen Recording permission, `kCGWindowOwnerName` is `nil` for other apps' windows, and that on macOS 27 beta 4 (build 26A5388g) it is populated without permission. Created July 2026. — [Apple Developer Forums thread 839069](https://developer.apple.com/forums/thread/839069)
- `[V]` Apple DTS reply in that thread (relayed): the reference "does not document any permission gating of its keys"; which keys are populated without permission "is undocumented and may change at any time". DTS points to `CGPreflightScreenCaptureAccess()` and `CGRequestScreenCaptureAccess()` for permission state and to `SCShareableContent` for enumeration. — [Apple Developer Forums thread 839069](https://developer.apple.com/forums/thread/839069)
- `[C]` `CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID)` plus a filter on `kCGWindowLayer` is used to find desktop wallpaper windows with no TCC prompt; it still worked in a probe on macOS 27 beta. — [Forums thread 849969](https://developer.apple.com/forums/thread/849969); [Forums thread 830748](https://developer.apple.com/forums/thread/830748)

SCShareableContent / SCWindow (public, macOS 12.3+)
- `[V]` `SCShareableContent` exposes `windows`, `displays`, `applications`, with retrieval variants `excludingDesktopWindows:onScreenWindowsOnly:`, `...onScreenWindowsOnlyAbove:`, `...onScreenWindowsOnlyBelow:`, `getCurrentProcessShareableContent`, and `info(for:)`. — [Apple: SCShareableContent](https://developer.apple.com/documentation/screencapturekit/scshareablecontent)
- `[V]` `SCWindow` exposes exactly: `windowID` (CGWindowID), `title`, `owningApplication`, `windowLayer`, `frame`, `isOnScreen`, and `isActive` ("indicates if the window is currently streaming"). There is no Space, minimized, or hidden property. — [Apple: SCWindow](https://developer.apple.com/documentation/screencapturekit/scwindow)
- `[V]` With `onScreenWindowsOnly: true`, "only windows that are on screen are returned". — [WWDC22 session 10156, Meet ScreenCaptureKit](https://developer.apple.com/videos/play/wwdc2022/10156/)
- `[V]` Consent model per DTS (October 2026): the two documented consent paths are the Screen Recording permission "requested by `SCShareableContent`" and `SCContentSharingPicker`. A developer reports that calling any `SCShareableContent` method triggers the Screen Recording prompt. — [Forums thread 849969](https://developer.apple.com/forums/thread/849969)
- `[V]` AltTab's source describes `SCShareableContent.getExcludingDesktopWindows` as "expensive for the OS; we cache as much as possible", and wraps it in a 5-second watchdog because the OS sometimes never calls back. — [AltTab: WindowCaptureEvents.swift](https://raw.githubusercontent.com/lwouis/alt-tab-macos/master/src/events/WindowCaptureEvents.swift)

Other Spaces, minimized, hidden, full screen
- `[V]` Per-app AX enumeration is Space-limited: AltTab's source notes `kAXWindows` covers only the current Space, and that brute-forcing element IDs through PRIVATE `_AXUIElementCreateWithRemoteToken` is "the only way to reach elements the app omits from `kAXWindows`". — [AltTab: AXUIElement.swift](https://raw.githubusercontent.com/lwouis/alt-tab-macos/master/src/macos/api-wrappers/AXUIElement.swift)
- `[V]` AltTab's PRIVATE SkyLight bindings for enumeration: `CGSCopyWindowsWithOptionsAndTags` (window IDs for given Spaces, z-ordered), `CGSCopySpacesForWindows`, `CGSCopyManagedDisplaySpaces`, `CGSCopyWindowProperty` (title via `kCGSWindowTitle`), and a batched `SLSWindowQueryWindows` iterator returning ID, parent, PID, level, alpha, bounds, title, and a tags bitfield that carries minimized, app-hidden and fullscreen state. — [AltTab: SkyLight.framework.swift](https://raw.githubusercontent.com/lwouis/alt-tab-macos/master/src/macos/api-wrappers/SkyLight.framework.swift); [AltTab: CGWindowID.swift](https://raw.githubusercontent.com/lwouis/alt-tab-macos/master/src/macos/api-wrappers/CGWindowID.swift)
- `[C]` A BetterTouchTool forum developer reports using `CGSCopyWindowsWithOptionsAndTags` to learn which Spaces windows are on and whether they are minimized or hidden, and notes that CG APIs can list other-Space windows but AX references cannot be obtained to focus them. — [Folivora community thread](https://community.folivora.ai/t/how-to-get-access-to-other-space-windows/30078) `[C-search]`

### Inferences
- A public-API-only inventory is feasible: `CGWindowListCopyWindowInfo(.optionAll)` or `SCShareableContent(onScreenWindowsOnly: false)` gives every window's ID, frame, layer and owner. With Screen Recording granted it also gives titles.
- "Which Space is this window on", "is it minimized", and "is its app hidden" are not answerable from `SCWindow` or the documented CGWindow keys. Hidden state is available per app from `NSRunningApplication.isHidden`; minimized state is available per window through AX (`AXMinimized`), but only for windows AX can reach. Background knowledge, not re-verified this session.
- Skybridge should treat the unprivileged CGWindow metadata set as unstable across OS versions (it changed between 10.15, 26 and 27 betas) and gate features on `CGPreflightScreenCaptureAccess()`, not on which keys come back.

### Gaps
- I did not open the Apple pages for `NSWorkspace.runningApplications` / `NSRunningApplication` this session. Background knowledge (unverified here): they list GUI and background apps with bundle ID, PID, activation policy, `isActive`, `isHidden`, launch date and icon, need no permission, and say nothing about windows. Pointer: https://developer.apple.com/documentation/appkit/nsrunningapplication
- The exact per-key gating of `CGWindowListCopyWindowInfo` on shipping 14.x, 15.x, 26.x and 27.x was not tested. The WWDC19 statement and the 2026 forum report disagree about `kCGWindowOwnerName`. Needs an on-device probe on each OS.
- Whether macOS 27 final kept the beta 4 behaviour for `kCGWindowOwnerName` is unknown.

---

## 2. Live capture: ScreenCaptureKit, the fate of CGWindowListCreateImage, and capturing covered, off-Space or minimized windows

### Takeaway
ScreenCaptureKit can stream or snapshot a single window with its full content while it is occluded, off-screen or on another Space, and Apple presents many small low-frame-rate streams as a supported pattern; minimized windows pause. Real tools still hit sharp edges in 2026 (replayd serialises screenshot requests, a WindowServer leak on some macOS 26 machines, failure on full-screen windows in inactive Spaces) and fall back to a private call for minimized windows.

### Cited Findings

Single-window capture semantics (public)
- `[V]` "When the source window is occluded or partially occluded, the stream output always includes the window's full content. And this also applies to the case when the window is completely off-screen or moved to other displays." Recap: "It's display and space independent." — [WWDC22 session 10155, Take ScreenCaptureKit to the next level](https://developer.apple.com/videos/play/wwdc2022/10155/)
- `[V]` "When the source window is minimized, the stream output is paused, and it resumes when the source window is no longer minimized." — [WWDC22 session 10155](https://developer.apple.com/videos/play/wwdc2022/10155/)
- `[V]` A single-window filter includes "just that window and nothing else. No child, pop-up, or other windows". To include child windows automatically, use a display-based filter with included apps. `SCStreamConfiguration.includeChildWindows` now exists as a property. — [WWDC22 session 10155](https://developer.apple.com/videos/play/wwdc2022/10155/); [Apple: SCStreamConfiguration](https://developer.apple.com/documentation/screencapturekit/scstreamconfiguration)
- `[V]` Filter constructors: `init(desktopIndependentWindow:)`, `init(display:including:)`, `init(display:excludingWindows:)`, `init(display:including:exceptingWindows:)`, `init(display:excludingApplications:exceptingWindows:)`. Properties include `contentRect`, `pointPixelScale`, `includeMenuBar`. — [Apple: SCContentFilter](https://developer.apple.com/documentation/screencapturekit/sccontentfilter)

Performance and frame rate
- `[V]` Frames are IOSurface-backed; "an idle frame status means the video sample hasn't changed, so there's no new IOSurface"; capture is "up to your display's native resolution and frame rate" with "lower CPU overhead than existing capture methods". — [WWDC22 session 10156](https://developer.apple.com/videos/play/wwdc2022/10156/)
- `[V]` `minimumFrameInterval` caps the rate; on a 120 Hz display "the stream output can also achieve up to 120 fps". Queue depth is 3 to 8, default 3. Dirty rects identify changed regions. — [WWDC22 session 10155](https://developer.apple.com/videos/play/wwdc2022/10155/)
- `[V]` Apple's own live-picker example: one stream per window, thumbnail 284 by 182, `minimumFrameInterval` of 1/5 s, described as "an efficient and high-performance solution to creating large number of thumbnail-sized streams with live content update". — [WWDC22 session 10155](https://developer.apple.com/videos/play/wwdc2022/10155/)
- `[V]` Apple's OBS comparison: CGWindowListCreateImage-based capture dipped "as low as 7 fps"; ScreenCaptureKit delivered 60 fps with "up to 15 percent less RAM" and CPU "cut by up to half". — [WWDC22 session 10155](https://developer.apple.com/videos/play/wwdc2022/10155/)

Screenshots
- `[V]` `SCScreenshotManager` (macOS 14.0+): `captureImage(contentFilter:configuration:)`, `captureSampleBuffer(contentFilter:configuration:)`, `captureImage(in:)`, and `captureScreenshot(contentFilter:configuration:)` / `captureScreenshot(rect:configuration:)` taking an `SCScreenshotConfiguration` and returning `SCScreenshotOutput`. — [Apple: SCScreenshotManager](https://developer.apple.com/documentation/screencapturekit/scscreenshotmanager)
- `[V]` AltTab gates `captureScreenshot` on macOS 26.0+, so that call is a Tahoe-era addition. AltTab's comments record that `captureSampleBuffer` "spins up a short-lived capture stream per call", that on some macOS 26 machines this "leaks WindowServer memory until the session is force-logged-out" (their issue #5786), and that `captureScreenshot` "fails (SCStreamError -3811) on fullscreen windows whose Space is inactive". — [AltTab: WindowCaptureEvents.swift](https://raw.githubusercontent.com/lwouis/alt-tab-macos/master/src/events/WindowCaptureEvents.swift)
- `[V]` AltTab limits itself to 2 concurrent captures because "replayd serves screenshot requests one at a time, each behind its three permission checks". It uses one-shot screenshots, not persistent streams, and refreshes on demand. — [AltTab: WindowCaptureEvents.swift](https://raw.githubusercontent.com/lwouis/alt-tab-macos/master/src/events/WindowCaptureEvents.swift)
- `[V]` PRIVATE fallback: AltTab keeps `CGSHWCaptureWindowList` "because it can screenshot minimized windows, which CGWindowListCreateImage can't". Its binding comment says it captures minimized windows and windows in other Spaces, but not off-screen content. — [AltTab: WindowCaptureEvents.swift](https://raw.githubusercontent.com/lwouis/alt-tab-macos/master/src/events/WindowCaptureEvents.swift); [AltTab: SkyLight.framework.swift](https://raw.githubusercontent.com/lwouis/alt-tab-macos/master/src/macos/api-wrappers/SkyLight.framework.swift)
- `[V]` DockDoor advertises live previews "including ones on other desktops, other displays, and minimized or hidden ones", for macOS 13+. `[C-search]` Its changelog says the screenshot manager was migrated to ScreenCaptureKit for Sequoia. Its actual capture path was not verified. — [DockDoor README](https://raw.githubusercontent.com/ejbills/DockDoor/main/README.md); [DockDoor changelog](https://dockdoor.net/CHANGELOG.html)

Legacy Core Graphics capture
- `[C-search]` `CGWindowListCreateImage` was deprecated in macOS 14.0 and marked unavailable in the macOS 15 SDK: "'CGWindowListCreateImage' is unavailable: obsoleted in macOS 15.0 - Please use ScreenCaptureKit instead." `CGDisplayCreateImage` got the same treatment. — [WebKit bug 277564](https://bugs.webkit.org/show_bug.cgi?id=277564); [sentry-unreal issue 1126](https://github.com/getsentry/sentry-unreal/issues/1126); [wxWidgets/KiCad issue](https://gitlab.com/kicad/code/wxWidgets/-/issues/15)
- `[C]` The symbol still runs: a shipping App Store app called `CGWindowListCreateImage` on desktop-level windows without TCC through macOS 26; on macOS 27 beta 4 and later it returns a gray image. DTS called this a contradiction of the WWDC19 statement and asked for a bug report (FB25105074). — [Forums thread 849969](https://developer.apple.com/forums/thread/849969)
- `[V]` Apple's migration note: "All the window image options that you have available for the CGWindowList API can be found inside the SCStreamConfiguration class... The window list options... are provided inside SCShareableContent." — [WWDC23 session 10136](https://developer.apple.com/videos/play/wwdc2023/10136/)
- `[V]` ScreenCaptureKit updates page, June 2023: "Deprecated `CGStream`. Use SCStreamConfiguration instead." — [Apple: ScreenCaptureKit updates](https://developer.apple.com/documentation/updates/screencapturekit)

Permission, picker, indicators, exclusion
- `[V]` `SCContentSharingPicker` (macOS 14.0+) is "a picker presented by the operating system"; apps must use the `shared` instance. It supports `maximumStreamCount`, per-stream configuration, and `present(using:)` styles. — [Apple: SCContentSharingPicker](https://developer.apple.com/documentation/screencapturekit/sccontentsharingpicker)
- `[V]` Since macOS 14, "for every SCStream that is created... a live preview with controls for the stream will be displayed in a new Video menu bar item". Presenter Overlay "is available with every application that uses ScreenCaptureKit". — [WWDC23 session 10136](https://developer.apple.com/videos/play/wwdc2023/10136/)
- `[C]` macOS 15 Sequoia added a recurring re-consent dialog for apps that capture without the picker: "[App name] is requesting to bypass the system private window picker and directly access your screen and audio." Frequency moved from weekly to monthly during the 15.0 betas, with an "allow for one month" choice. — [TidBITS, 2024-08-19](https://tidbits.com/2024/08/19/apple-reduces-excessive-sequoia-permission-requests-shifts-to-monthly)
- `[V]` The Persistent Content Capture entitlement (macOS 14.4+) is "a Boolean value that indicates whether a Virtual Network Computing (VNC) app needs persistent access to screen capture"; it must be requested from Apple by form. — [Apple: Persistent Content Capture](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.persistent-content-capture)
- `[V]` Excluding your own windows from your own capture is done with the filter: Apple's sample builds `SCContentFilter(display:excludingApplications:exceptingWindows:)` with the app's own bundle ID to avoid the "hall of mirrors effect". — [WWDC22 session 10156](https://developer.apple.com/videos/play/wwdc2022/10156/)
- `[V]` Hiding a window from other capturers is not supported. A developer reports that on macOS 15.4+ a window with `NSWindow.sharingType = .none` is still captured by ScreenCaptureKit. DTS: "At this time there are no public APIs for preventing screen capture." (July 2025) — [Forums thread 792152](https://developer.apple.com/forums/thread/792152)

### Inferences
- A "see everything at once" wall is supported in principle: one `desktopIndependentWindow` stream per window at thumbnail size and about 5 fps is Apple's own demo. The practical ceiling on stream count, and GPU and memory cost at 30 to 60 windows, is not published and must be measured.
- Persistent low-rate streams are likely a better fit than bursts of one-shot screenshots, because AltTab's evidence shows the one-shot path is serialised by replayd and has leaked on macOS 26. This is an inference from one project's comments.
- Frame freshness for a covered or off-Space window depends on the app continuing to draw. ScreenCaptureKit returns the window's content, but apps commonly throttle or stop rendering when fully occluded or on an inactive Space. Expect stale frames for some apps; an "idle" frame status does not distinguish "nothing changed" from "app is not drawing".
- Minimized windows have no supported live capture. Options are the last frame before minimise, or the PRIVATE `CGSHWCaptureWindowList`.
- An unattended agent that captures the screen directly will hit the Sequoia-and-later monthly re-consent dialog unless it holds the VNC-oriented entitlement, which Apple may not grant for this use. Using the system picker avoids that but requires a human to choose content.
- Skybridge cannot rely on `sharingType` to keep its overlay out of the agent's pictures if the agent's capture is a separate process; exclusion has to be done in the capturing process's content filter.

### Gaps
- Whether `CGDisplayStream` is hard-obsoleted in the macOS 15 SDK (as the brief assumed) was not confirmed. Apple's page for the type shows no deprecation banner in the markdown rendition, and the only Apple statement found is the "Deprecated CGStream" line above.
- Current status of the Sequoia monthly prompt in 15.1+, 26 and 27 was not verified. A MacRumors headline from 2024-10-07 says 15.1 reduced popup frequency `[C-search]`: https://macrumors.com/2024/10/07/apple-screen-recording-popup-update
- No Apple statement was found on maximum concurrent `SCStream` count or per-stream cost.
- No authoritative source was found on how stale an off-Space or fully covered window's frames are, per app class (AppKit, Electron, Metal games, video players).
- Whether `SCContentSharingPicker` alone truly needs no Screen Recording grant is supported by DTS's "two consent paths" wording and community reports, but the WWDC23 transcript does not say so explicitly.
- DockDoor's capture implementation and its permission prompts were not read from source.

---

## 3. Spaces, Mission Control and Stage Manager: is there any public API, and what do the private approaches cost?

### Takeaway
There is no public API to enumerate Spaces, find a window's Space, move another app's window between Spaces, or switch Space; Apple DTS confirmed this in June 2026. The private SkyLight route has been progressively closed since macOS 14.5: moving other apps' windows between Spaces now effectively requires yabai's Dock.app injection with SIP partially disabled, or simulating a user drag.

### Cited Findings

Public surface
- `[V]` Apple DTS (Quinn, June 2026), asked for the supported way to save and restore window Space assignments: "As far as I know there are no APIs that let you achieve this goal." Reliance on the CGS calls and the `com.apple.spaces` plist is reliance on "implementation details... subject to change without notice and... without there necessarily being any equivalent replacement." An enhancement request was filed (FB23070247). — [Forums thread 830748](https://developer.apple.com/forums/thread/830748)
- `[V]` `NSWorkspace.activeSpaceDidChangeNotification` (macOS 10.6+) is posted "when a Spaces change occurs" and "doesn't contain a `userInfo` dictionary", so it does not identify the Space. — [Apple: activeSpaceDidChangeNotification](https://developer.apple.com/documentation/appkit/nsworkspace/activespacedidchangenotification)
- `[V]` `NSWindow.CollectionBehavior` controls only an app's own windows: `canJoinAllSpaces` ("the window can appear in all spaces"), `moveToActiveSpace`, `stationary` ("Mission Control doesn't affect the window"), `transient`, `managed`, the full-screen options, and Stage Manager roles `primary`, `auxiliary`, `canJoinAllApplications`. — [Apple: NSWindow.CollectionBehavior](https://developer.apple.com/documentation/appkit/nswindow/collectionbehavior-swift.struct)
- `[V]` `NSScreen.screensHaveSeparateSpaces` reports "whether each screen can have its own set of spaces". — [Apple: NSScreen](https://developer.apple.com/documentation/appkit/nsscreen)
- `[V]` AeroSpace's guide: "Apple doesn't provide public API to communicate with Spaces". AltTab's contributor notes say there is no API to ask "how many Spaces does the user have?" `[C-search]`. — [AeroSpace guide](https://raw.githubusercontent.com/nikitabobko/AeroSpace/main/docs/guide.adoc); [AltTab contributing notes](https://alt-tab.app/contributing)

Private approaches (all PRIVATE, unsupported)
- `[V]` AltTab binds `CGSCopyManagedDisplaySpaces` (displays with their Spaces and 64-bit IDs; only correct per display when "Displays have separate Spaces" is on, otherwise everything collapses into one "Main" entry), `CGSManagedDisplayGetCurrentSpace`, `CGSCopySpacesForWindows`, `CGSCopyWindowsWithOptionsAndTags`, `SLSSpaceSetFrontPSN`, and `CGSSetSymbolicHotKeyEnabled` (toggles system shortcuts such as Command-Tab; persists after quit). It does not bind any move-window-to-Space call. — [AltTab: SkyLight.framework.swift](https://raw.githubusercontent.com/lwouis/alt-tab-macos/master/src/macos/api-wrappers/SkyLight.framework.swift)
- `[V]` Hammerspoon `hs.spaces` "utilize[s] some private APIs which means that Apple could change them at any time" and is "experimental". Creating, removing and jumping to Spaces is done by opening Mission Control and driving the Dock's accessibility elements; "there is some visual feedback which we cannot entirely suppress". `gotoSpace` waits `MCwaitTime` (author found 0.3 s reliable). `windowsForSpace` returns many non-user windows. — [Hammerspoon hs.spaces docs](https://www.hammerspoon.org/docs/hs.spaces.html)
- `[V]` yabai needs SIP partially disabled to "inject a scripting addition into Dock.app", because Dock.app "owns the sole connection to the macOS window server" for these operations. Features that need it: moving, swapping, creating or destroying Spaces; removing window shadows; window transparency and animations; scratchpad windows; window layers; sticky windows; picture-in-picture. Apple silicon on macOS 13+ needs `csrutil enable --without fs --without debug --without nvram` plus the `-arm64e_preview_abi` boot argument. — [yabai wiki: Disabling SIP](https://github.com/koekeishiya/yabai/wiki/Disabling-System-Integrity-Protection)
- `[V]` yabai's README lists support through "Sequoia 15.0+, and Tahoe 26.0+" on Intel and Apple silicon, needs Accessibility permission, and needs Screen Recording "if and only if you want to enable window animations". — [yabai README](https://raw.githubusercontent.com/asmvik/yabai/master/README.md)

Breakage history
- `[C]` macOS 14.5 (May 2024): `hs.spaces.moveWindowToSpace` began returning `true` without moving the window; it had worked on 14.4.1. The underlying call quoted is `SLSMoveWindowsToManagedSpace`. yabai's author supplied a SIP-friendly workaround for Sonoma (yabai commit `98bbdbd`). — [Hammerspoon issue 3636](https://github.com/Hammerspoon/hammerspoon/issues/3636)
- `[C]` macOS 15 Sequoia: yabai's author says the three functions his Sonoma workaround used were "NOP'd" and "they nuked the implementation in the WindowServer"; the remaining functions require the caller to be the window's owner or Dock.app. yabai's changelog says moving windows between Spaces on Sequoia requires SIP disabled. — [Hammerspoon issue 3636](https://github.com/Hammerspoon/hammerspoon/issues/3636)
- `[C]` Amethyst (2024-09-28): "Due to changes Apple has made in macOS 15, Amethyst may no longer be able to support moving windows between native spaces... I don't currently know of a way outside of yabai's Dock injection to accomplish it." A user reported the problem persisting on 15.7.7 in July 2026. — [Amethyst discussion 1682](https://github.com/ianyh/Amethyst/discussions/1682)
- `[C]` Still broken later: reports on 15.0.1, 15.2 and Tahoe 26.1; the issue is open as of February 2026. The working non-SIP workaround is to synthesise a mouse-down on the title bar, press the Control-number desktop shortcut, then release. It needs the desktop shortcuts enabled and fails on unusual title bars. — [Hammerspoon issue 3698](https://github.com/Hammerspoon/hammerspoon/issues/3698)
- `[C]` macOS 26 Tahoe: yabai's scripting addition initially failed (Space focus failed silently) because Dock internals moved; contributors relocated function pointers by byte-pattern search in the new Dock binary. The issue was closed 2025-10-03 as working on HEAD. — [yabai issue 2634](https://github.com/asmvik/yabai/issues/2634)
- `[V]` macOS 26 beta known issue: "If System Settings > Desktop & Dock > Displays have separate Spaces is disabled, WindowServer will crash at login time." (153570422) — [macOS Tahoe 26 release notes](https://developer.apple.com/documentation/macos-release-notes/macos-26-release-notes)
- `[C]` macOS 27 beta (June 2026): `CGSMainConnectionID`, `CGSCopySpaces`, `CGSGetWindowWorkspace` and `CGSMoveWindowsToManagedSpace` still resolve via `dlsym`, but the `com.apple.spaces` plist was restructured (top-level `Monitors` moved under `SpacesDisplayConfiguration → Management Data`), breaking a shipping layout manager (FB23017010). — [Forums thread 830748](https://developer.apple.com/forums/thread/830748)

AeroSpace: avoiding Spaces altogether
- `[V]` AeroSpace emulates workspaces: "if the workspace isn't active then all of its windows are placed outside the visible area of the screen", and on quit it places them back. Caveat: "macOS doesn't allow to place windows outside the visible area entirely." — [AeroSpace guide](https://raw.githubusercontent.com/nikitabobko/AeroSpace/main/docs/guide.adoc)
- `[V]` It "uses only a single private API to get window ID of accessibility object `_AXUIElementGetWindow`", "will never require you to disable SIP", and aims to be "resistant to macOS updates". Runs on macOS 13+. — [AeroSpace README](https://raw.githubusercontent.com/nikitabobko/AeroSpace/main/README.md)
- `[V]` Side effects it documents: Mission Control "shows windows too small"; it recommends disabling "Displays have separate Spaces"; the workspace pool is shared across monitors and two monitors cannot show the same workspace. — [AeroSpace guide](https://raw.githubusercontent.com/nikitabobko/AeroSpace/main/docs/guide.adoc)

### Inferences
- For a product that must ship with SIP on, native Spaces should be treated as read-mostly at best (and only through private calls), and not as something Skybridge can rearrange. The durable designs are AeroSpace's (own the layout, ignore Spaces) or one that keeps all managed windows on a single Space and presents its own overview.
- Reading Space membership through `CGSCopyManagedDisplaySpaces` and `CGSCopySpacesForWindows` has survived 14, 15, 26 and the 27 betas in AltTab, but DTS has explicitly said such details can vanish without replacement. Any use should be optional and feature-detected.
- A direct consequence for "see every window": because AeroSpace-style emulation keeps every window on the active Space (parked mostly off-screen), single-window ScreenCaptureKit capture and AX access both keep working for all of them. That avoids the two hardest problems (AX cannot see other-Space windows; Space moves are blocked).
- Stage Manager has no programmatic control surface that I found; only the per-window collection-behaviour hints for an app's own windows.

### Gaps
- yabai's status on macOS 27 was not checked.
- The claim that macOS caps Spaces at 16 appeared only in secondary articles about AeroSpace `[C-search]` and is unverified.
- I found no Apple documentation of any Stage Manager API beyond `CollectionBehavior`; absence was not exhaustively proven.
- Whether simulated title-bar drag plus Control-number still works on macOS 27.3 (given the new control-permission model) is untested.
- Space-switch animation duration and whether "Reduce motion" shortens it were not sourced beyond Hammerspoon's remark that it "minimizes" the visual feedback.

---

## 4. Accessibility API: what can be read and observed, and where does it fail?

### Takeaway
AX remains the only cross-app way to read structure and to move, resize, raise and focus other apps' windows, but it is per-app, synchronous, timeout-prone, blind to other Spaces without a private trick, and uneven across Electron, Chromium and games. As of macOS 27.3 the permission that gates it has been split and made more granular, which is the single most important platform change for an agent workspace.

### Cited Findings

Permission model (macOS 27.3, December 2026)
- `[V]` "macOS 27.3 beta 2 introduces increased transparency and more granular options for two APIs: Device Control and Data Access, and Full Disk Access." Changes include "a split of Device Control and Data Access into two settings: (1) System & App Protection Override, and (2) Accessibility"; granting "by selecting the requesting app from a list"; guidance to grant access "to only the specific apps (for System & App Protection Override)"; "the option for users to configure apps to ask every time they require access"; and "a transparency indicator when a requesting app is controlling another app using System & App Protection Override". (192585326) — [macOS 27.3 release notes](https://developer.apple.com/documentation/macos-release-notes/macos-27_3-release-notes)
- `[V]` Developers "should be prepared to adjust how you onboard users and make sure apps can gracefully handle having access to only a limited set of folders or apps". Existing grants "remain in effect". Apps that use "the new Accessibility settings to provide assistive technologies" can "request entitlements to deliver the same experience for new installations"; "additional entitlement details will be available soon". — [macOS 27.3 release notes](https://developer.apple.com/documentation/macos-release-notes/macos-27_3-release-notes)
- `[V]` Related 27.3 fixes: apps granted control through System & App Protection Override "might encounter issues interacting with Safari and other applications that use WebKit" (fixed); "apps that use the CoreGraphics API to post input events, such as mouse and keyboard events, might not display a live activity properly. This issue does not affect apps that use the Accessibility API or apps that install listening event taps." — [macOS 27.3 release notes](https://developer.apple.com/documentation/macos-release-notes/macos-27_3-release-notes)
- `[V]` macOS 27.0: "Apps can no longer access the local TCC database directly." — [macOS 27 release notes](https://developer.apple.com/documentation/macos-release-notes/macos-27-release-notes)

Behaviour and limits seen in production code
- `[V]` AltTab reads an app's windows with one batched AX call combining `kAXWindows` (current Space only) with the focused and main windows, "which AppKit does not filter by Space". — [AltTab: AXUIElement.swift](https://raw.githubusercontent.com/lwouis/alt-tab-macos/master/src/macos/api-wrappers/AXUIElement.swift)
- `[V]` Timeouts: AltTab lowers the global AX messaging timeout from the 6-second default to 1 second "to avoid AX calls blocking threads". It treats `.cannotComplete` as "app unresponsive, retry later" and other errors as permanent: "A failed call is not an answer." — [AltTab: AXUIElement.swift](https://raw.githubusercontent.com/lwouis/alt-tab-macos/master/src/macos/api-wrappers/AXUIElement.swift)
- `[V]` PRIVATE `_AXUIElementGetWindow(AXUIElement, *CGWindowID)` maps an AX element to its CGWindowID (macOS 10.10+). Called on a descendant it returns the containing window's ID. It is the only private call AeroSpace uses. — [AltTab: HIServices bindings](https://raw.githubusercontent.com/lwouis/alt-tab-macos/master/src/macos/api-wrappers/ApplicationServices.HIServices.framework.swift); [AeroSpace README](https://raw.githubusercontent.com/nikitabobko/AeroSpace/main/README.md)
- `[V]` PRIVATE `_AXUIElementCreateWithRemoteToken(CFData)` builds an AX element from a 20-byte token (pid, 0, `0x636f636f`, 8-byte element ID). AltTab iterates element IDs under a wall-clock budget to find windows on other Spaces and inactive native tabs. — [AltTab: HIServices bindings](https://raw.githubusercontent.com/lwouis/alt-tab-macos/master/src/macos/api-wrappers/ApplicationServices.HIServices.framework.swift); [AltTab: AXUIElement.swift](https://raw.githubusercontent.com/lwouis/alt-tab-macos/master/src/macos/api-wrappers/AXUIElement.swift)
- `[V]` Observation: AltTab wraps `AXObserverAddNotification` per app, and separately registers PRIVATE WindowServer callbacks (`SLSRegisterConnectionNotifyProc`, `SLSRequestNotificationsForWindows`) for per-window events. — [AltTab: AXUIElement.swift](https://raw.githubusercontent.com/lwouis/alt-tab-macos/master/src/macos/api-wrappers/AXUIElement.swift); [AltTab: SkyLight.framework.swift](https://raw.githubusercontent.com/lwouis/alt-tab-macos/master/src/macos/api-wrappers/SkyLight.framework.swift)
- `[C]` yabai on macOS 26 betas: the `window_destroyed` signal stopped firing for some users, so layouts did not update when windows closed. — [yabai issue 2634](https://github.com/asmvik/yabai/issues/2634)
- `[C]` AX position read and write still worked in a probe on macOS 27 beta. — [Forums thread 830748](https://developer.apple.com/forums/thread/830748)

Electron and Chromium
- `[V]` "On macOS, third-party assistive technology can toggle accessibility features inside Electron applications by setting the `AXManualAccessibility` attribute programmatically." Electron also enables accessibility automatically "in the presence of assistive technology", and offers `app.setAccessibilitySupportEnabled(enabled)`. — [Electron accessibility docs](https://www.electronjs.org/docs/latest/tutorial/accessibility)
- `[C-search]` `AXEnhancedUserInterface` is an undocumented attribute set by screen-reader functionality; setting it from a third-party tool breaks window positioning and animations, which is why Electron added `AXManualAccessibility`. — [Electron PR 10305](https://github.com/electron/electron/pull/10305/files/75b2915feef8e742111f05965d2542d661d7932d); [accessibility-dev list, Sept 2020](https://lists.apple.com/archives/accessibility-dev/2020/Sep/msg00007.html)

### Inferences
- The standard AX read surface (background knowledge, not re-verified against Apple's reference this session): per-app element via `AXUIElementCreateApplication(pid)`; attributes such as role, subrole, title, value, position, size, children, focused UI element, selected text, main, minimized; actions such as `AXRaise` and `AXPress`; hit-testing with `AXUIElementCopyElementAtPosition`; batched reads with `AXUIElementCopyMultipleAttributeValues`; settable position and size for windows; observer notifications for focused-window-changed, window-created, moved, resized, miniaturized, UI-element-destroyed, value-changed and title-changed.
- Full-tree walks are expensive because every attribute read is a synchronous cross-process message with a multi-second default timeout. A design that needs structure for many windows should read lazily (focused window first), batch attributes, run per-app queues, and cache with observer-driven invalidation.
- Chromium-family apps expose little until an assistive client is detected or the attribute is set; forcing the tree on has a rendering cost for the app. Games and custom-drawn canvases expose essentially nothing, so pixels remain the fallback.
- The 27.3 split strongly suggests two distinct capabilities going forward: "Accessibility" for assistive reading and "System & App Protection Override" for controlling other apps, with per-app scoping, optional ask-every-time, and a system indicator while control is exercised. An agent workspace should assume per-app grants and a visible indicator are the normal case, and should degrade cleanly when only some apps are controllable.

### Gaps
- Apple's AXUIElement reference pages returned 404 at the URLs tried, so the public AX function list, the documented default timeout, and notification names are not cited from a primary source here. AltTab's "6-second default" comment is the only timeout source. Pointer: https://developer.apple.com/documentation/applicationservices/axuielement_h
- Exactly which API calls fall under "System & App Protection Override" versus "Accessibility" in 27.3 (AX read, AX set-attribute, AX actions, CGEvent posting, event taps) is not specified in the release note. This needs Apple's forthcoming entitlement documentation and on-device testing.
- Whether an AI-agent product qualifies as "assistive technology" for the 27.3 entitlement is unknown.
- No measured data on AX tree-walk latency per app class was found.
- Java, Qt and game-engine AX coverage was not researched.

---

## 5. Multi-display facts, coordinate systems, and virtual displays as a private screen for the agent

### Takeaway
Display geometry is fully available through public APIs, but creating a virtual display is not: Apple DTS confirmed in August 2026 that only a widely used SPI exists. Tools disagree on whether "Displays have separate Spaces" should be on, and private Space enumeration only reports per-display data when it is on.

### Cited Findings
- `[V]` `NSScreen` provides `screens`, `main` ("the screen object containing the window with the keyboard focus"), `frame`, `visibleFrame`, `backingScaleFactor`, `safeAreaInsets`, `auxiliaryTopLeftArea`/`auxiliaryTopRightArea`, `localizedName`, `maximumFramesPerSecond`, `deviceDescription`, `screensHaveSeparateSpaces`, and conversion methods between screen and backing coordinates. Newer members include `cgDirectDisplayID` and `touchCapabilities`. Changing display attributes requires Quartz Display Services. — [Apple: NSScreen](https://developer.apple.com/documentation/appkit/nsscreen)
- `[V]` WindowServer bounds are top-left-origin global coordinates (AltTab's comment on PRIVATE `SLSWindowIteratorGetBounds`). `SCContentFilter.contentRect` is in screen points and `pointPixelScale` converts points to pixels. — [AltTab: SkyLight.framework.swift](https://raw.githubusercontent.com/lwouis/alt-tab-macos/master/src/macos/api-wrappers/SkyLight.framework.swift); [Apple: SCContentFilter](https://developer.apple.com/documentation/screencapturekit/sccontentfilter)
- `[V]` PRIVATE `CGSCopyManagedDisplaySpaces` gives correct per-display Spaces only when "Displays have separate Spaces" is enabled; otherwise all displays collapse into one entry labelled "Main". — [AltTab: SkyLight.framework.swift](https://raw.githubusercontent.com/lwouis/alt-tab-macos/master/src/macos/api-wrappers/SkyLight.framework.swift)
- `[V]` Conflicting tool guidance: AeroSpace recommends disabling "Displays have separate Spaces" ("macOS works better and more stable"); Hammerspoon `hs.spaces` recommends enabling it; yabai required it enabled on macOS 11 and 12. — [AeroSpace guide](https://raw.githubusercontent.com/nikitabobko/AeroSpace/main/docs/guide.adoc); [Hammerspoon hs.spaces docs](https://www.hammerspoon.org/docs/hs.spaces.html); [yabai README](https://raw.githubusercontent.com/asmvik/yabai/master/README.md)
- `[V]` Virtual displays: asked for a supported public API to create a desktop display, Apple DTS (Kevin Elliott, August 2026) answered: "No, not a public one. There's an SPI thats relatively widely known and which several apps have built upon, but we've never provided public API for this." — [Forums thread 842949](https://developer.apple.com/forums/thread/842949)
- `[V]` Apple DTS (late 2026): "The macOS SDK doesn't declare `CGVirtualDisplay`, so there's no documented behavior to describe for a display it creates." No documented way exists to deliver direct touch to an app-created display or to associate a virtual HID device with a display. — [Forums thread 858788](https://developer.apple.com/forums/thread/858788)
- `[V]` macOS 27 "Touch on Mac": `NSScreen.touchCapabilities` exists; per TN3212 as quoted by DTS, in macOS 27 the multi-touch check "returns `true` for all displays when a touch-capable Sidecar display is connected". — [Forums thread 858788](https://developer.apple.com/forums/thread/858788)
- `[C-search]` BetterDisplay's README lists v4.3.6 for macOS 26 and earlier and v5.x for macOS 27 and 26.3+. DeskPad is described as the pioneer of on-screen `CGVirtualDisplay` use. A forum thread titled "ScreenCaptureKit confuses virtual displays" exists. — [BetterDisplay repo](https://github.com/waydabber/betterdisplay); [VirtualDisplayKit](https://gh.r-mj.com/xocialize/VirtualDisplayKit); [Forums thread 786829](https://developer.apple.com/forums/thread/786829)

### Inferences
- Coordinate handling (background knowledge, not cited): AppKit screen coordinates have a bottom-left origin on the primary display with y up; Quartz, CGWindow, AX and CGEvent use a top-left origin with y down. Conversions must be done against the primary screen's height, and pixel coordinates in captured images must be scaled by each display's backing scale factor. An agent that derives click points from pictures needs a single canonical mapping per display.
- A private "agent display" built on PRIVATE `CGVirtualDisplay` is technically proven by shipping apps but is SPI, is not App Store eligible, and has reported capture quirks. It is a research-prototype option, not a foundation.
- A supported alternative with similar isolation is a macOS virtual machine through the Virtualization framework, which gives the agent its own desktop without private APIs. This is a hypothesis for the roadmap, not researched here.

### Gaps
- No primary source was opened for coordinate-system conventions or for `NSApplication.didChangeScreenParametersNotification`.
- Current working state of `CGVirtualDisplay` on 26.x and 27.x was not verified from a primary project page.
- Sidecar and AirPlay displays as agent surfaces were not researched beyond the touch note.
- Content of thread 786829 was not read.

---

## 6. Activating, raising, moving and resizing windows

### Takeaway
Since macOS 14, activation is a request the system may decline, and a background helper cannot reliably bring another app forward with public API alone; window switchers therefore use private SkyLight calls plus `AXRaise`. Moving and resizing through AX still works; switching Spaces without injection means visible Mission Control animation.

### Cited Findings
- `[V]` "Cooperative activation addresses this problem by making app activation a request instead of a command... apps should... not assume the system will grant them activation. The system dynamically determines whether to grant activation state based on the context." Introduced with WWDC23 (macOS 14). — [Apple: Passing control from one app to another with cooperative activation](https://developer.apple.com/documentation/appkit/passing-control-from-one-app-to-another-with-cooperative-activation)
- `[V]` "Only the active app can influence the activation context", by calling `NSApp.yieldActivation(to:)` before the target calls `activate()`. "`NSWorkspace` automatically handles this for you when opening URLs or applications." — [Apple: cooperative activation](https://developer.apple.com/documentation/appkit/passing-control-from-one-app-to-another-with-cooperative-activation)
- `[C]` Developer report (July 2025, macOS 14+): `activateWithOptions:` with `NSApplicationActivateIgnoringOtherApps` no longer works; that option is deprecated; `yieldActivationToApplication` and `activateFromApplication` "silently fail when the calling app isn't frontmost" with no error. No Apple reply. — [Forums thread 793253](https://developer.apple.com/forums/thread/793253)
- `[C-search]` Apple's page for `NSRunningApplication.activate(from:options:)` says calling it "doesn't guarantee app activation". A thread titled "Activating application from Terminal occasionally fails on macOS 26" exists. — [Apple: activate(from:options:)](https://developer.apple.com/documentation/appkit/nsrunningapplication/activate(from:options:)); [Forums thread 807805](https://developer.apple.com/forums/thread/807805)
- `[V]` PRIVATE focus path in AltTab: `_SLPSSetFrontProcessWithOptions(psn, wid, mode)` brings a process forward for a specific window with flags for which windows rise and whether it counts as user-initiated; `SLPSPostEventRecordTo` posts a raw event record to make the window key; `SLSSpaceSetFrontPSN` sets the front process for one Space; `GetProcessForPID` (removed from public headers) maps PID to PSN. `AXRaise` (`kAXRaiseAction`) is applied and its error returned so stale elements can be re-resolved. — [AltTab: SkyLight.framework.swift](https://raw.githubusercontent.com/lwouis/alt-tab-macos/master/src/macos/api-wrappers/SkyLight.framework.swift); [AltTab: HIServices bindings](https://raw.githubusercontent.com/lwouis/alt-tab-macos/master/src/macos/api-wrappers/ApplicationServices.HIServices.framework.swift); [AltTab: AXUIElement.swift](https://raw.githubusercontent.com/lwouis/alt-tab-macos/master/src/macos/api-wrappers/AXUIElement.swift)
- `[V]` Space switching without injection is visibly animated: Hammerspoon's `gotoSpace` opens Mission Control and waits about 0.3 s before acting. `[C]` yabai's injected scripting addition can switch Spaces and a Tahoe patch "removed the animation delay". — [Hammerspoon hs.spaces docs](https://www.hammerspoon.org/docs/hs.spaces.html); [yabai issue 2634](https://github.com/asmvik/yabai/issues/2634)
- `[V]` Off-screen parking limit: "macOS doesn't allow to place windows outside the visible area entirely." — [AeroSpace guide](https://raw.githubusercontent.com/nikitabobko/AeroSpace/main/docs/guide.adoc)
- `[V]` macOS 27.0 added `NSApplication.presentationOptions` `.disableScreenCornerInteractions` to disable Hot Corners, and extended Window > Move & Resize and Full Screen Tile menus to non-sheet open and save panels. — [macOS 27 release notes](https://developer.apple.com/documentation/macos-release-notes/macos-27-release-notes)
- `[C-search]` macOS 27.0.1 fixed "some third-party remote access apps could not move windows on a target Mac". — [Apple Support: What's new for enterprise in macOS Golden Gate 27](https://support.apple.com/en-us/148830)

### Inferences
- A supported activation path exists when Skybridge itself is frontmost: it can yield to the target and activate it. If Skybridge is the user's frontmost shell most of the time, cooperative activation works in its favour. A background agent process activating apps on its own initiative is exactly what the model is designed to refuse.
- Raising a specific window of a multi-window app with only public API means AX: set the window as main or perform `AXRaise`, then activate the app. Reliability across Spaces and for full-screen windows is why switchers resort to the private SkyLight calls.
- The fastest "navigation" is to avoid it: show live window surrogates inside Skybridge and only raise the real window when input must be delivered.
- With 27.3, every control action on another app may surface a system transparency indicator and may be scoped per app, so action latency and consent are now product-level concerns, not only engineering ones.

### Gaps
- `kAXMainAttribute` / `kAXFocusedAttribute` semantics and AX window move and resize are not cited to Apple's reference (pages not retrieved).
- No source was found for hard limits on AX-driven window animation speed or for the duration of the native Space-switch animation.
- `NSWorkspace.openApplication` as an activation route for already-running apps from a background process was not tested or sourced.

---

## 7. What changed in macOS 26 Tahoe, and in macOS 27 Golden Gate, for all of the above?

### Takeaway
Tahoe's release notes contain no new public windowing, tiling, Spaces or enumeration API; the changes are behavioural breakage for private-API tools and one new ScreenCaptureKit screenshot call. macOS 27 is the larger shift: tighter TCC, changed unprivileged window metadata and capture behaviour, a restructured Spaces plist, and in 27.3 a split, per-app, indicator-backed permission for controlling other apps.

### Cited Findings

macOS 26 Tahoe (released September 2025)
- `[V]` The Tahoe release notes have no ScreenCaptureKit, Core Graphics window-list, Accessibility-API, Spaces, Mission Control or Stage Manager API section. Window-related entries are a Full Screen layout fix (151266898), the "Displays have separate Spaces" WindowServer crash known issue (153570422), and a Reduce Transparency flicker known issue (152060485). — [macOS Tahoe 26 release notes](https://developer.apple.com/documentation/macos-release-notes/macos-26-release-notes)
- `[V]` `SCScreenshotManager.captureScreenshot(contentFilter:configuration:)` with `SCScreenshotConfiguration` is used by AltTab only on macOS 26.0+. — [AltTab: WindowCaptureEvents.swift](https://raw.githubusercontent.com/lwouis/alt-tab-macos/master/src/events/WindowCaptureEvents.swift); [Apple: SCScreenshotManager](https://developer.apple.com/documentation/screencapturekit/scscreenshotmanager)
- `[V]` Regression seen by AltTab on some macOS 26 machines: per-call capture streams leak WindowServer memory. — [AltTab: WindowCaptureEvents.swift](https://raw.githubusercontent.com/lwouis/alt-tab-macos/master/src/events/WindowCaptureEvents.swift)
- `[C]` yabai's Dock injection broke and was repaired for Tahoe by October 2025; moving windows between Spaces through Hammerspoon is still broken on 26.1. — [yabai issue 2634](https://github.com/asmvik/yabai/issues/2634); [Hammerspoon issue 3698](https://github.com/Hammerspoon/hammerspoon/issues/3698)
- `[C-search]` Forum thread titles indicate other Tahoe behaviour changes: "Bug or Feature: Changes to Window Reopen Behavior in macOS 26" and "Binary executable requires Accessibility Permissions in Tahoe". — [Forums thread 798325](https://developer.apple.com/forums/thread/798325); [Forums thread 808897](https://developer.apple.com/forums/thread/808897)

macOS 27 Golden Gate (released mid-September 2026; 27.3 on 2026-12-14)
- `[C-search]` Release timing: MacRumors, 2026-09-17, describes macOS 27 as released that week; 27.3 is reported as released 2026-12-14. Apple release-notes pages exist for 27, 27.2, 27.3 and a 27.4 beta. — [MacRumors, 2026-09-17](https://macrumors.com/2026/09/17/new-features-changes-macos-27/); [letsdatascience summary of 27.3](https://letsdatascience.com/news/apple-releases-macos-golden-gate-273-with-tighter-app-permis-199d6ddb)
- `[V]` 27.0 release notes: "Apps can no longer access the local TCC database directly"; other developers' app containers are denied by default without a prompt; Hot Corners can be disabled per app via presentation options; Mission Control and full-screen fixes (177660206, 174992242); "Intel-based applications that will no longer run in macOS 28.0 now display a treatment in Get Info". No ScreenCaptureKit, CGWindow, Accessibility-API or Spaces API entries were found by keyword search of the notes. — [macOS 27 release notes](https://developer.apple.com/documentation/macos-release-notes/macos-27-release-notes)
- `[V]` 27.3: the Device Control and Data Access split, per-app selection, ask-every-time option, and control transparency indicator described in section 4. Also, `automationmodetool enable-automationmode-without-authentication` now always requires UI authentication, and the `Privacy_AllFiles` System Settings deep link is no longer supported. — [macOS 27.3 release notes](https://developer.apple.com/documentation/macos-release-notes/macos-27_3-release-notes)
- `[C]` 27 beta behaviour changes reported by developers: `kCGWindowOwnerName` returned without permission; `CGWindowListCreateImage` returning gray for desktop windows; `com.apple.spaces` plist restructured. — [Forums thread 839069](https://developer.apple.com/forums/thread/839069); [Forums thread 849969](https://developer.apple.com/forums/thread/849969); [Forums thread 830748](https://developer.apple.com/forums/thread/830748)
- `[V]` ScreenCaptureKit types (`SCContentFilter`, `SCStreamConfiguration`, `SCContentSharingPicker`) now list availability on iOS 27, iPadOS 27, tvOS 27 and visionOS 27 in addition to macOS. — [Apple: SCContentFilter](https://developer.apple.com/documentation/screencapturekit/sccontentfilter); [Apple: SCContentSharingPicker](https://developer.apple.com/documentation/screencapturekit/sccontentsharingpicker)
- `[V]` Platform direction signals in 27.x notes: "Siri AI" App Intents schema domains and a Siri AI Developer Preview in 27.3; Touch on Mac. — [macOS 27.3 release notes](https://developer.apple.com/documentation/macos-release-notes/macos-27_3-release-notes); [Forums thread 858788](https://developer.apple.com/forums/thread/858788)

### Inferences
- Neither Tahoe nor Golden Gate added a public windowing, tiling or Spaces API for third parties. Liquid Glass shows up in the notes only as control and menu appearance changes, not as windowing API.
- Apple's direction across 15, 26 and 27 is consistent: more consent friction for direct capture (Sequoia re-prompts), fewer working private window-server calls (14.5, 15), and now scoped, indicator-backed control of other apps (27.3). A design that depends on broad silent capture and control is swimming against that current; a design built around explicit, visible, per-app grants is aligned with it.
- The Apple-sanctioned route for app actions is increasingly App Intents and Siri AI schemas. That is adjacent to this note's scope but relevant to "fast actions without pixels".

### Gaps
- I searched the 27.0 release notes by keyword and read selected sections, not the full 65 KB document. The 27.2 and 27.4 beta notes were not opened.
- WWDC25 and WWDC26 session content for ScreenCaptureKit, AppKit and Accessibility was not reviewed; Apple's "ScreenCaptureKit updates" page lists nothing after June 2024, so SDK-diff-level additions in 26 and 27 may be missing here.
- No first-hand testing on any OS version was done; every behavioural claim above is from documentation, source code or reports.
- Whether Tahoe changed window corner radii, title-bar hit areas or drag regions in ways that affect synthetic title-bar drags was not researched.
