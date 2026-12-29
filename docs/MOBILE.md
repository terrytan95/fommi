# iPhone and iPad controller

[Mobile work item](https://github.com/terrytan95/fommi/issues/7) · [Real-device network gate](https://github.com/terrytan95/fommi/issues/4)

The universal SwiftUI target supports iOS 26 and iPadOS 26 or later. The compact layout uses tabs. Regular width uses a navigation split view. A narrow portrait session places picture controls below the fitted image. Landscape and larger layouts reserve a separate panel.

## Run

1. Open `FommiMobile.xcodeproj` with Xcode 26.6 or a compatible newer version. Select the **FommiMobile** scheme.
2. Select an iPhone or iPad simulator. Use Run. A physical device needs your own development team and signing setup.
3. Continue to an empty library and add a manual endpoint. **Explore in Demo** or **Settings → Open Demo** creates an in-memory review library. For an isolated launch add `--demo` to the Run arguments.
4. Tap the Mac mini card's Connect button. Try Picture, rotate, open Computers and use Return to session. Use the options menu to pause or revoke the sample. Disconnect clears the session. Exit Demo discards its temporary preferences.

The controller never requests Mac host permissions or listens for incoming sessions. Its local data is device-specific. The Mac and mobile targets compile the same device, session, graphics and picture sources. They do not sync private data between devices. Touch forwarding, keyboard translation, real media, LAN and Tailscale are still pending.

## Checks

```sh
xcodebuild -list -project FommiMobile.xcodeproj
./scripts/mobile-check.sh
xcrun simctl list devices available
./scripts/mobile-check.sh "$IPHONE_UDID" "$IPAD_UDID"
```

The script first verifies the scheme and builds for the simulator. Pass identifiers for clean test simulators to run the controller flow and export screenshots. The tests tap through first use, the normal empty library, Demo, picture controls, rotation, returning to a session and disconnect. Test data stays on the selected simulator. Attachments are written under `.build/mobile`.

The development Mac has Command Line Tools only. Its local xcodebuild -list exited 1. Project plist and scheme XML validation, target and file reference checks, Swift syntax parsing and shared Mac regression tests ran locally. Only a successful Xcode build and simulator run can verify the mobile targets. See the automatic checks on the mobile PR. Physical hardware and distribution signing remain unverified.
