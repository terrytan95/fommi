# Fommi

Fommi is a **screen sharing development build**. A Mac or Windows computer can control another computer and share its own main display at the same time. iPhone and iPad are controllers. Sharing starts off. Only controllers explicitly trusted on the host can reconnect without asking.

[Private board](https://github.com/users/terrytan95/projects/3/views/1) · [Issues](https://github.com/terrytan95/fommi/issues) · [Platform matrix](docs/ROADMAP.md) · [Test results](docs/VALIDATION.md)

Swift and Go peers have exchanged generated pictures in both directions on one Mac. **Physical capture, real input delivery, eight device combinations and external network paths await acceptance.** Use dedicated test accounts with empty desktops. Do not expose the listening port to the internet.

## Run

- **Mac** requires macOS 26+, Swift 6.2+, Go 1.26+ and a compatible SDK. Run the commands below before opening `Package.swift` in Xcode. The build prepares the local PairCode archive. Rebuild it after changes to PairCode. SwiftPM fetches Apple Swift Certificates, Swift Crypto and Swift ASN.1 at locked revisions.
- **[iPhone and iPad](docs/MOBILE.md)** use the shared **FommiMobile** scheme in `FommiMobile.xcodeproj`. Use an iOS 26 or newer SDK and Go 1.27.4 or later. Real devices need development signing.
- **[Windows](docs/WINDOWS.md)** uses a native Win32 window. With Go 1.26+ and Bash, run `./scripts/build-windows.sh`. The unsigned x64 and ARM64 executables and notices appear under `.build/windows`.

```sh
./scripts/build-mac.sh
open .build/app/Fommi.app
```

For a smaller local build, run `./scripts/build-mac.sh --optimized`. Both configurations replace only the generated bundle at the same path and use ad hoc signing. It leaves Applications and system permissions alone. Rebuilds can affect macOS recognition of permissions and Keychain entries. See [Mac permission checks](docs/PERMISSIONS.md).

## Pairing, appearance and picture settings

- **Add computer** accepts a host name or IP address first. Fommi suggests an editable name. **More options** contains the nickname, type and extra addresses. **Save computer** adds an address only.
- **Pairing code** defaults to **This session only**. On the host, enable sharing and allow screen capture and input. In Mac Settings choose **Show a pairing code**. On Windows choose **Pairing code**. Select **Show code and allow control** only when you are ready to share. Anyone who can reach the host and has this code can take control once.
- On a controller choose **Add computer → Pairing code** or **Pairing code** on Windows. Choose the nearby computer or enter its address. Enter all six digits, including any leading zeros. The code changes each minute and the invitation closes after one use, five attempts or five minutes. The host can cancel at any time. One-session codes work with 0.0.13 or newer.
- **Long-term trust** requires 0.0.15 or newer on both devices. Select it below the digits before connecting. With 0.0.16 on both devices the host shows the requesting device’s name. Approve only a request you initiated. Names can be shared by multiple devices. With a 0.0.15 peer, compare the fingerprints on both screens. If you decline, this request ends without starting a session.
- To reconnect, choose the saved computer while Fommi is running, the host is unlocked, sharing is enabled and screen and input permissions remain available. To disconnect and remove authorization, open **Settings → Trusted devices** on Mac or **Trusted devices** on Windows. Revoke a single controller or all of them. Removing the computer on a controller alone does not revoke the host's authorization.
- On Mac open **Settings → Pair a mobile device** and choose a method. On iPhone or iPad choose **Pair with a Mac** in the empty library or the link menu. Keep both apps open. Pairing saves the Mac for later connections. It never turns on screen sharing.
- **Apple Account** automatically redeems one active Mac invitation through iCloud Keychain. Use the same account, a reachable network and [matching development signatures](docs/MOBILE.md#apple-account). The default ad hoc Mac build and the Simulator show that signing is required.
- **USB cable** works with one attached iPhone or iPad. Review any OS trust prompts yourself. If asked, choose **Allow once** on the Mac. Compare the Mac fingerprint on both screens before confirming on the mobile device. Future sessions still need a network.
- For **QR code** choose that option on Mac. On Windows choose **Pair mobile**. In Fommi on iPhone or iPad select **Scan QR code**. The code expires after two minutes or one use. Scan only your own computer. Camera and local network access require your permission. Pairing saves the verified device under **All computers**. Sharing remains off.
- Open **Edit computer** to set a nickname. Clear it to display the original name. A rescan of the same identity keeps favorites, history and picture settings.
- **Language** supports the system language, English, 简体中文 and 繁體中文. Pick it in Fommi Settings on Apple devices or beside the pairing button on Windows. On Apple devices the system controls the language of OS permission prompts.
- In Apple settings choose **Follow System**, **Light** or **Dark**. Demo changes disappear on exit. Under **Settings → Color theme**, pick one of nine muted palettes or restore the original **Mint**. The selection stays on this device across light and dark modes. The light mark is 01 and the dark mark is 09. The running Mac Dock icon follows Fommi. On iPhone and iPad choose **Settings → App icon** to select one of nine themes or restore **Default**. Windows follows system app appearance.
- Choose **Open Fommi at login** on Mac or **Open at sign-in** on Windows to start after signing in. Startup is optional. Unlock the computer using the operating system before requesting access.
- **[Mobile controls](docs/MOBILE.md#controls)** lets you choose direct touch or trackpad, hold actions, tracking and scroll speeds, zoom, keyboard, voice and external display settings. Use the hand button to change them during a session. Window fitting and text field detection require an approved control session on a compatible Mac.
- **Picture** offers 28 fixed sizes up to 3840 × 2160 and 17 independent frame-rate ceilings up to 165 fps, plus Auto for each. The host fits the source within the selected size. Auto aims for 60 fps when supported. Apple peers prefer H.265 and fall back to H.264 or JPEG. Read **Measured frame rate** during motion for observed performance.
- **Stream quality** on current Apple peers offers Low latency, Balanced, Fine detail and Data saver. The controller remembers this preference locally. Video can use QUIC datagrams over UDP on the same port as TCP (49271 by default). The paired TLS connection carries authorization, control, keyframes and recovery. TCP alone remains supported. See [stream behavior and checks](docs/MOBILE.md#stream-quality).
- **Full screen** on iPhone and iPad keeps input active under the same grant. Use **Fit picture** for the whole desktop or **Fill screen** to cover the device. Drag the overview to see cropped edges. [Picture and controls](docs/MOBILE.md#full-screen)

## Tailscale

Open **Tailscale** in the sidebar, tab bar or Windows toolbar.

- On iPhone or iPad, select **Sign in to Tailscale**. Approve Fommi in the Tailscale page. Fommi joins as its own controller device through [tsnet](https://tailscale.com/docs/features/tsnet) and shows the devices your network policy allows. No OAuth client setup or VPN change is needed. The destination still needs a reachable Tailscale host running Fommi.
- **Link current account** on Mac and Windows lists the devices visible to the signed-in Tailscale client, including this computer. Access rules can limit the list. If the network or user changes, unlink before binding the new account.
- For the optional **full directory**, use **Advanced directory access** on Apple platforms or the directory form on Windows. In [Trust credentials](https://console.tailscale.com/admin/settings/trust-credentials) create a dedicated [OAuth client](https://tailscale.com/docs/features/oauth-clients) with only [devices:core:read](https://tailscale.com/docs/reference/trust-credentials). Enter the client ID and secret directly in Fommi and select **Link device directory**. Read access may require help from a tailnet administrator.
- **Check Fommi** contacts one selected Mac or Windows host. A positive response means a Fommi endpoint answered. Previously paired hosts must match their saved fingerprint. A missing response can mean the app is closed, outdated, busy or unable to share. Fommi cannot remotely prove an uninstall.
- The response expires after 30 seconds. **Request control** or **Request view** starts a separate attended request. A new computer is added only on this explicit request. Both sides still verify the fingerprints and the host chooses how much to share. Manual LAN and routed hosts still use system networking. Use the external Tailscale client for subnet routes and the optional full directory.

The Tailscale mark uses the light and dark SVG icons from [Tailscale’s official media kit](https://tailscale.com/press).

See [directory privacy](docs/PERMISSIONS.md#tailscale-directory) and [device checks](docs/DEVICE-CHECKS.md#tailscale-directory).

## Connect two authorized devices

1. In Mac Settings select the host role and check screen access for the running app. Input is optional. Turn on **Allow new connections**. On Windows use **Allow requests**. Keep the host open.
2. On the controller add a computer with one to eight host names or IP addresses. Omit URLs and ports. Enter a LAN address, an external Tailscale address or the LAN address behind an approved subnet router. Fommi uses TCP 49271.
3. Click **Connect**. On the host review the incoming request. Compare **both fingerprint rows** through a trusted independent channel. Decline on any difference. The host chooses **View only** or **Allow control**.
4. Wait for the first picture. Click or tap inside it to focus input. Press Esc on Mac or Windows to release. Use **Keyboard** or **Send text** for committed text, including Chinese. Review transmission limits and measured FPS in **Picture**.
5. **Disconnect** ends the outgoing session. **Stop control** or **Stop guest** ends an incoming one. Disabling new requests retains an approved guest. Closing the Mac window keeps sessions open. Quit ends all work.

[Architecture](docs/ARCHITECTURE.md) · [Device checks](docs/DEVICE-CHECKS.md) · [Release checklist](docs/RELEASE.md)

## Local checks

```sh
(cd PairCode && go test -race ./...)
./scripts/test-tailnet.sh
./scripts/interop.sh --all
(cd Windows && go test -race . ./internal/session)
python3 -B scripts/test_path_check.py
```

Use `./scripts/test.sh` for only Swift or `./scripts/interop.sh` for just cross-language verification. Test peers bind only to loopback and use temporary identities and generated images. They never capture real desktops or post OS input.

## Review the five designs

Normal first launch opens O01. The real library starts empty. For a temporary library choose **Fommi → Open Demo** (⇧⌘D) or start a stopped app with `open .build/app/Fommi.app --args --demo`. Stop live sessions and listening first.

In Demo inspect M08 and use the menu preview button for B01. Connect to the sample Mac mini for M09. Open the preview again for B09. Both surfaces share one session. Demo uses local artwork with no network or remote input. Exit Demo to discard the sample library. See [the selected references](docs/UI-SPEC.md).
