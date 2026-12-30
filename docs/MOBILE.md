# iPhone and iPad controller

[Mobile interface](https://github.com/terrytan95/fommi/issues/7) · [Network acceptance](https://github.com/terrytan95/fommi/issues/4)

The universal iOS 26 and iPadOS 26 target shares Swift transport, certificate handling, preferences, decoding and presentation state with Mac. Only macOS builds the host, permission checks and event posting. The controller never accepts screen sharing requests. USB pairing uses a short-lived loopback listener. This version uses one Fommi window on iPhone and iPad. Its session, library writes and temporary Demo preferences have a single owner. The iPad layout still adapts to window size.

## Build and run

1. Use Xcode 26.6 or a compatible version with iOS 26 support. Open `FommiMobile.xcodeproj` and select **FommiMobile**.
2. Choose a simulator. A physical device needs your development team, provisioning and an unlocked device. No distribution credentials are included.
3. Start with an empty library. Choose **Scan QR code** for a two-minute invitation shown by Fommi on your computer. Alternatively add a LAN, Tailscale or routed address. Choose picture limits, connect, check both fingerprints and wait for local approval on the host. If iOS asks for local network access, grant or decline on the device.
4. With control enabled, tap to click, hold for a right click, drag with one finger or scroll with two. The fitted surface excludes the surrounding bars. Use a hardware keyboard or the **Keyboard** panel to send committed Unicode text and specific shortcuts. Device-reserved shortcuts and IME composition remain hardware checks.
5. Picture appears below the canvas in portrait or beside it in landscape. Returning to the computer list preserves a session. Inactivity releases held input. Moving to the background ends the real session. The temporary Demo remains separate and view-only.

## Apple Account

On both devices choose the same method in Fommi. Start in **Settings → Pair a mobile device** on the Mac and **Pair with a Mac** on the controller. Apple Account uses a two-minute invitation and the normal mutual TLS connection. Use one Mac invitation at a time. Check iCloud Keychain on both devices and use the same Apple Account. Fommi never asks for an Apple Account password.

Use the same App ID prefix and [shared Keychain group](https://developer.apple.com/documentation/xcode/configuring-keychain-sharing) on both signed builds. The mobile target keeps the app’s default group first and adds `$(AppIdentifierPrefix)dev.terrytan.Fommi.pairing` for device builds. On the Mac, an authorized developer with an existing matching Apple Development identity and a valid Mac development provisioning profile can run `./scripts/build-mac.sh --development-profile PATH`. The profile must cover the Mac, the Fommi bundle identifier and the pairing group. The script does not register devices or create certificates. Keep the profile outside the repository. Ordinary builds stay ad hoc and support QR and USB pairing.

## USB cable

Connect a single unlocked physical iPhone or iPad with a data cable and choose **USB cable** on both devices. Review system trust prompts on the device. Only confirm in Fommi if the fingerprints match. Use **Allow once** on the Mac when prompted. If the system cannot provide a USB route, check the cable and close other pairing apps. The Mac uses the system USB multiplexer, an interface without a public Apple compatibility guarantee. Validate OS changes and distribution suitability before release. The Simulator cannot perform physical USB pairing. After pairing, use a network for screen sharing.

## Appearance and nicknames

Choose **Settings → Language** to use English, 简体中文, 繁體中文 or the system language. Choose **Settings → Appearance** to change the controller and in-app mark. The Home Screen uses its own icon setting. Open **Edit computer** to enter a private nickname. A scanned device appears in **All computers**. The recent list requires a successful session.

## Verify

```sh
xcodebuild -list -project FommiMobile.xcodeproj
./scripts/mobile-check.sh
xcrun simctl list devices available
./scripts/mobile-check.sh "$IPHONE_UDID" "$IPAD_UDID"
```

The script builds once and runs the shared UI flow on the selected clean simulators. The checks cover first use, an empty library, invalid manual addresses, independent picture controls, Demo, rotation, return, disconnect, dark appearance, all three languages and the return to the empty library. Results are under `.build/mobile`. The real host route, physical gestures, shortcuts, network authorization, Keychain behavior and power transitions need a device.

The development Mac only has Command Line Tools. The [0.3 simulator run](https://github.com/terrytan95/fommi/actions/runs/52663989430) covered the controller flow and the three language choices. The script also checks the installed scene configuration in the built app. Match the iPhone and iPad check to the current commit before accepting the changes.
