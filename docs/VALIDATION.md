# Local regression checks

Run ./scripts/test-tailnet.sh on macOS to test PairCode and TailnetBridge with the Go race detector, then check Swift interoperability. On Linux run go test -race ./... in PairCode and go test -race -tags ts_omit_logtail ./... in TailnetBridge. The live Swift peer fixture runs only on macOS.

Windows pins go-qrcode and winres’s indirect resize dependency in go.mod and go.sum. The encoder generates local pairing images and winres scales executable icons. Retain the existing encoder to preserve scanned code compatibility until a replacement passes the pairing and QR checks. At each dependency refresh run govulncheck ./... in Windows on Windows, review both pins and replace affected code before shipping a reachable vulnerability.

# 0.3.0 development checks · 2026-12-29

These local results apply to the attended-session branch. [Hardware checklist](DEVICE-CHECKS.md) · [Eight combinations](ROADMAP.md). The earlier sections below document the original interface build.

## Additional Mac pairing methods

Local checks used temporary identities, an in-memory invitation exchange, and a disposable Unix socket that implements two USB multiplexer responses. They exercised the actual TLS protocol, matching and mismatched certificates, confirmation, ambiguity, cancellation, disconnected and premature replies, expiry, upgrade history and Demo isolation. Switching the device filter to Wi-Fi caused the intended regression test to fail. The restored filter passed. Native Mac checks covered the picker in light and dark appearances, signing guidance and the USB confirmation screen. An unsigned build cannot verify iCloud sync. Development signing, device trust, a physical cable and a real shared account still require the [hardware checks](DEVICE-CHECKS.md#invitation-checks).

## Remote input refresh

On macOS 27.3.1 the existing process continued to display an unverified result after an input grant and a manual check. Reopening the identical ad hoc build and returning to the same setup step showed **Preflight passed** without a new request. The regression test fails on the previous settings fallback. It now verifies that detected trust stops the repeat prompt, inactive input cannot grant control, and a confirmed preflight clears the inactive state. Resume checks cover onboarding, Settings, Demo and busy workspaces. A positive preflight alone does not demonstrate actual remote input delivery.

## Mac permission feedback and menu material

The original request action discarded the system response and could leave the same unverified label on screen. A regression test replayed this outcome without making a system request. It also checks that a positive response alone cannot approve access, that an unavailable settings destination offers instructions and that Demo and controller-only workspaces perform no permission requests.

The previous quick list had an opaque gradient. Native view checks now find an active behind-window popover material in both the quick list and the session preview. With Reduce Transparency enabled the fallback is opaque. The checks do not change the system setting. A real prompt, the actual settings destination and a change in permission scope need verification by the device owner.

## Build 3

[The first Mac CI build](https://github.com/terrytan95/fommi/actions/runs/52658804568) hit the same Swift 6.3.3 IR generation crash as the earlier picture setter. Pass an explicit closure when binding the login toggle to an actor-isolated method. The 6.4.2 local build did not expose this compiler defect.

- The three Apple localization catalogs contain the same 306 keys with matching format arguments. Resource lookup, preference restoration, Demo isolation and preservation of an open session passed. Windows lookup and substitution checks passed, including default locale selection for Taiwan, Hong Kong, Macao, Singapore and mainland China.
- A clean Mac build and ad hoc signature verification passed. All 40 Swift checks passed with the Go peer enabled. Go race checks passed. Both Windows variants passed cross-compilation, vet, native test compilation and binary resource inspection. Native Windows execution remains a separate check.
- Apple Vision decoded QR images produced by Core Image and the Windows Go package. The Apple controller redeemed each invitation against an ephemeral TLS peer on loopback. Tests cover expiry, private address limits, identity mismatch, replay against a new ticket, cancellation, repeat pairing, local nickname persistence and absence of an active session. Tests use memory-only certificate stores and generated images.
- All 476 fixed picture combinations round-tripped with v1-compatible storage. Swift requested 120, 144 and 165 fps ceilings from the Go host. Go requested 144 from Swift. Both hosts returned synthetic images with the requested caps. These tests measure protocol behavior. Sustained display frame rates remain unknown.
- A high-entropy 3840 × 2160 fixture formerly exceeded the frame budget. Both encoders now retry within the same bound and preserve the dimensions. Decoder limits remain in force.
- Checked normal Mac welcome and Demo settings, home, canvas, picture controls and both panel states in native windows. A rendering regression caught transparent in-app marks even though the PNG files were present. Direct ImageIO decoding restored the selected 01 and 09 artwork. A test checks actual rendered colors and opacity. In a separate development instance, switching from English to Traditional and Simplified Chinese updated the settings page and sidebar. The native picture sheet kept 3840 × 2160 selected when the rate was set to 165 fps.
- The isolated development copy reported a missing login item. Registration remains a user action with a System Settings fallback. Local checks still needed include full Xcode, mobile camera, physical devices, high refresh performance, login registration, lock handling, Dock and Home Screen behavior, Windows UI and cross-network access. Startup is opt-in and does not unlock an operating system.

An immediate rescan during TLS teardown reproduced the hosted pairing failure on loopback. The Mac invitation now accepts up to three pending candidates, consumes one ticket on the main actor and closes the remaining candidates. Six repetitions each of the overlapping-handshake case and the rendered-code case passed locally.

Follow-up checks held an older Windows TLS candidate open and submitted the same code from two clients. The previous serial listener timed out. Five race-enabled runs of the bounded implementation each redeemed the invitation once. Two further regressions reproduced a dropped approval panel on menu navigation and a timeout misreported as a broken link. Both now pass.

A click on the actual menu bar item highlighted it but opened the old panel on the desktop containing the main window. The active desktop stayed unchanged. The button, popover window and owning process were checked separately. Restoring the original collection behavior reproduced two failed assertions. The new policy passed both cases and kept the in-window preview unchanged. The corrected local app was started in the background on Desktop 2. Clicking the system item on Desktop 1 opened B01 on that desktop in normal mode. A second click removed it. The same check showed B09 for a view-only Demo and the Demo session survived closing the panel. The in-window Demo preview stayed on Desktop 2. The original focus, pointer and active desktop were preserved. Full screen, moving between desktops with the panel open, a closed or minimized window and physical media remain manual checks.

[Mac](https://github.com/terrytan95/fommi/actions/runs/52663989362), [Windows](https://github.com/terrytan95/fommi/actions/runs/52663989359) and [iPhone and iPad](https://github.com/terrytan95/fommi/actions/runs/52663989430) passed on `6cb4f05`. The Mac run included 41 Swift checks. Windows ran its native window, protected storage and overlapping invitation tests. Each simulator produced nine UI captures including dark settings in all three languages. These checks precede the explicit single-scene manifest and cancellation on Windows minimize.

## Earlier build 2 evidence

Mac mini, Apple silicon, macOS 27.3.1 (26C91), Swift 6.4.2, standalone Command Line Tools, macOS 26.5 SDK, Go 1.27.5. The source archive was extracted into a separate directory with no prior build outputs. Shared dependency caches were retained.

| Check | Exit | Observed result |
| --- | --- | --- |
| `./scripts/build-mac.sh` | 0 | Clean build of version 0.3.0, build 2. English and Simplified Chinese usage descriptions, privacy declarations, dependency notices, icon and ad hoc signature were present. |
| `./scripts/build-mac.sh --optimized` | 0 | Stripped development metadata. The artifact scan found no absolute user-directory paths. Launched, opened Demo, displayed a sample canvas, disconnected and quit. |
| `codesign --verify --deep --strict .build/app/Fommi.app` | 0 | Local signature verified. No distribution identity or notarization. |
| `./scripts/interop.sh --all` | 0 | 31 Swift Testing cases passed. One launches the separate Go test peer in both directions. No system screen capture or event posting. |
| `go test -race -shuffle=on` on the portable session package | 0 | Wire bounds, view-only, denial, fingerprint mismatch, granted input and explicit stop passed in three shuffled repetitions from the clean archive. |
| `./scripts/build-windows.sh` | 0 | Built amd64 and arm64. Verified PE subsystem, architecture, cursor resource, asInvoker manifest and notices. Binaries from two different parent directories match byte for byte. |
| `go vet ./...` and `go test -c` for Windows | 0 | Windows adapters checked and native test executables compiled for both architectures. Neither native test executable ran here. |
| `python3 -B scripts/test_path_check.py` | 0 | Seven route evidence cases. Also checked real IPv4 and IPv6 loopback and the local Tailscale address without contacting another node. |
| `swiftc -frontend -parse -target arm64-apple-ios26.0` | 0 | iOS and iPadOS source syntax only. The host reports a macOS sysroot. Project plist and scheme checked separately. |
| `xcodebuild -list -project FommiMobile.xcodeproj` | 1 | No full Xcode, iPhoneOS SDK or simctl. This revision has no local iOS build. |
| `actionlint v1.7.12` | 0 | Local workflow lint only. No remote workflow was dispatched. |

Standalone CLT also reports missing optional Developer Frameworks and usr/lib search directories. No linker, launch or test failure resulted from those warnings.

### Observed behavior

- Launched the local Mac app in a separate native desktop. Inspected setup, the host-off state, independent picture controls, Demo home, the outgoing canvas and both popover states. The same popover returned to the quick list after Disconnect. Both popover captures used the in-window Demo anchor. No system grants were clicked. The Mac app exited normally.
- Mutual TLS used fresh test identities and the actual transport. Swift → Go and Go → Swift each exchanged JPEG frames and Unicode text with a test input sink. A Swift loopback run achieved 14.35 decoded frames/s at a 15 fps cap on a generated 1280 × 720 image. This is one short development measurement. ScreenCaptureKit, GDI and a physical network were outside that measurement.
- A stalled synthetic source invalidated pictures and required fresh consent. A held key was released at the host. A new read-only scope could not replay old input. Tests covered an input attempt from a view-only client, bidirectional sessions, address fallback, no-history failures, unchanged screen health and an old approval after cancellation.
- An expired preview initially survived its media deadline. The regression failed before the preview began using the original evidence time. The repaired test also checks the 200 ms update boundary. An explicit Windows host stop initially looked like a lost socket. The fix passed 20 race-enabled repetitions. A compatibility test reproduced failure of the previous library reader on rate 15 and now verifies its Auto fallback and unmodified wire rate.
- Building from an extracted archive inside another repository originally stamped the enclosing Git revision into the Windows files. Disabling automatic VCS stamping for the staging build resolved the mismatch on both architectures.
- The offline [test page](validation/host-check.html) was checked in a real browser. Verified corner targets, static and moving frames, modifier and button release, Chinese input, right click, scroll and reset. Fixed overflow at 1280 × 720. The corner checks also passed at 1920 × 1080, 1024 × 600, 820 × 600 and 390 × 844. These checks validate the page itself.

### Still required

OS permission prompts, Keychain persistence with actual signatures, real display capture, host input delivery and revocation, protected apps, physical keyboards, Screen Recording and input settings drop targets, VoiceOver, full-screen Spaces, iPhone/iPad builds, Windows execution and DPAPI persistence, all three real network paths and every cell of the physical matrix. No real-device evidence is claimed.

---

# Historical 0.2 interface validation · 2026-12-29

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
