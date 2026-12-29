# Fommi

Fommi is a native desktop controller interface for Mac. You can save computers and picture preferences locally. **Pairing, network discovery, screen sharing and remote input are unavailable.** Sample sessions run only in a labeled, in-memory Demo.

[Private board](https://github.com/users/terrytan95/projects/3/views/1) · [Issues](https://github.com/terrytan95/fommi/issues) · [Roadmap](docs/ROADMAP.md) · [Validation and screenshots](docs/VALIDATION.md)

![Recent computers in Demo](docs/validation/mac/M08.png)

## iPhone and iPad

Open [FommiMobile.xcodeproj](FommiMobile.xcodeproj) in Xcode with an iOS 26 SDK. Choose the shared **FommiMobile** scheme, select an iPhone or iPad simulator and Run. [Mobile controller and verification](docs/MOBILE.md).

## Build and run the Mac app

Use macOS 26 or later, Swift 6.2 or later, and an SDK with native Liquid Glass. The package has no external dependencies. Open `Package.swift` in Xcode for development. Use the packaged app for Finder and permission checks.

```sh
./scripts/build-mac.sh
./scripts/test.sh
open .build/app/Fommi.app
```

The script creates an ad hoc debug build. It never replaces an installation in Applications. Rebuilds may invalidate previous macOS grants. Check the path and use a stable, signed test build before testing persistent access.

## Review the five surfaces

1. On first launch choose **Continue** or **Set up later**. Only the host role adds local screen and input steps. To revisit O01, open **Settings → Run setup**.
2. M08 starts empty. Add a computer with one or more host names or IP addresses. Select it in **All computers**. Use the star to pin it, the row menu to edit or reorder it, and Return to try the primary action. The normal Connect command explains the missing engine.
3. Press ⇧⌘D or choose **Fommi → Open Demo**. You can also launch a stopped app with `open .build/app/Fommi.app --args --demo`. Demo changes disappear on exit. The top-right menu preview button opens the same native panel as the status item, anchored to the main window for review.
4. Inspect B01, then select **Mac mini → Connect**. M09 and B09 share one sample frame. **Computers** returns to the library without ending the session. **Open session** restores it. **Picture** docks next to the viewport. Use the sidebar button for the computer drawer.
5. Use the Demo options menu for waiting, pause, reconnect, revocation, failure and simultaneous inbound control. Disconnect ends only the outgoing session. Stop control ends only the selected incoming session. Closing the window leaves the app running. Use **Window → Open Fommi** or the status item to reopen it.

Use [architecture and decisions](docs/ARCHITECTURE.md) for the implementation boundaries, [permissions](docs/PERMISSIONS.md) for operating-system behavior, and [UI scope](docs/UI-SPEC.md) for the selected references.
