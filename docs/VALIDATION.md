# Native validation · 2026-12-29

## Mac build

Apple silicon, macOS 27.3.1 (26C91), Swift 6.4.2, SwiftPM 6.4.2, Command Line Tools. The default SDK is 27.2. The standalone package also contains 26.5. The build script uses the 26 SDK link (SDKSettings 26.5). The executable reports minimum macOS 26.0. No package dependencies or global toolchain changes.

| Command | Exit | Result |
| --- | --- | --- |
| `xcodebuild -list` | 1 | No full Xcode. No Mac Xcode scheme was assumed. |
| `swift package describe` | 0 | Fommi executable and FommiTests target after P1. |
| `./scripts/build-mac.sh` | 0 | Builds Fommi, copies resources to the app, signs ad hoc and verifies. Repeated packaging also passed. |
| `./scripts/test.sh` | 0 | 13 Swift Testing cases, 0 failures. Uses swift test with the standalone TestingMacros search path where present. There are no XCTest cases. |
| `codesign --verify --strict .build/app/Fommi.app` | 0 | Local signature only. No notarization, provisioning or distribution identity. |
| `plutil -lint` on Info.plist and both Localizable.strings files | 0 | Both languages also pass key parity and format argument checks. |

The first package attempt failed because the executable already carried an ad hoc signature. The script now signs only a private staging copy before replacement. Plain swift test failed to load TestingMacros on this CLT, and its native builder could not import Testing. The default 27.2 SDK also required an absent SwiftUIMacros plugin. The scripts select the installed compatible SDK and the bundled test plugin. The linker still warns about nonexistent optional CLT Developer library and framework search directories. The binary launched and all test cases actually ran.

## What ran

The app launched on a separate native desktop. Screenshots contain only app-owned windows. Demo computers and artwork are synthetic. The panel was opened from the in-window Demo anchor, using the same NSPopover and content controller as the menu item. The system-wide status button itself was not clicked.

| State | Running app | Result |
| --- | --- | --- |
| O01 | [Welcome](validation/mac/welcome.png) · [Input guide](validation/mac/O01.png) | Controller-only had four steps and skipped host permissions. Dual role had six steps. Both local preflights returned unverifiable. Check again did not mark success. |
| M08 | [Normal empty](validation/mac/M08-empty.png) · [Demo](validation/mac/M08.png) | Set up later reached the empty library. The host switch was disabled. Normal default selectors reported Auto and no negotiated capabilities. Leaving Demo restored the normal library. |
| M09 | [Drawer](validation/mac/M09.png) · [Picture](validation/mac/M09-picture.png) | Switching asked before ending the original session. Cancelling preserved it. Computers kept the session open. Picture reserved separate space. |
| B01 | [Demo quick list](validation/mac/B01.png) | The same open popover switched to B09 after a sample first frame. |
| B09 | [Demo peek](validation/mac/B09.png) | Open session restored the existing canvas. Picture settings opened its pane. Dismissing the popover kept the session. |

A separate development build used the same views with Simplified Chinese, dark appearance, 820 × 600 points, a long name and injected reduced-transparency and reduced-motion branches. [Library](validation/mac/M08-dark.png) · [Session](validation/mac/M09-dark-compact.png). Selecting 60 fps and then 1280 × 720 kept the rate. Save for this computer changed to its saved state. These are UI tests of a fixture. The global accessibility switches were unchanged. Some supplementary captures predate the final Demo image-size update.

The window menu accepted minimize and reopen. Background inspection retained the same window ID and frame-rate selection. Minimized state itself was not independently observed. A separate local AppKit assertion exercised performClose, checked invisibility, reopened through the app command and checked NSWindow object identity, session key and visible canvas. Normal Quit with no session was verified. The destructive confirmation branch remains a manual check.

## Evidence boundaries

- Model cases cover cancellation, stale attempt and scope events, media health versus static pixels, first-frame history, preview visibility and cleanup, incoming roles, picture rollback, fitted coordinates, local held-input cleanup, damaged storage, Demo isolation, localizations and version routing.
- A regression test found transparent holes in the first Demo wallpaper. The same test passed after joining the curve to both lower corners. A second test verifies 720p, 1080p and 1440p image dimensions, shared image identity, rejection of an unsupported pair and absence of a measured FPS value.
- Still manual or deferred: real permission grants and revocation, Settings deep-link destinations and file drops, VoiceOver narration, physical keyboard and shortcuts across desktops, full-screen Spaces, other OS versions, capture, transport, preview throttling under load, host-side input release, route verification and the full eight-path matrix.
- CI results belong to the exact PR head in GitHub Checks. A local pass does not establish the remote result.

## Hosted compiler compatibility

[First Mac run](https://github.com/terrytan95/fommi/actions/runs/52551604806) used Xcode 26.6 and Swift 6.3.3. It failed to build because the synthesized MediaBuffer initializer was private. The compiler also crashed while lowering the Picture setter in Editors.swift. Use an explicit initializer and a closure at the SwiftUI binding boundary. The local package and five affected tests passed after the change. See the current PR checks for hosted confirmation.
