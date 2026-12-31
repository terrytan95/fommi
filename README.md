<div align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Sources/Fommi/Shared/Resources/Fommi-Dark-mark.png">
    <img src="Sources/Fommi/Shared/Resources/Fommi-mark.png" width="80" height="80" alt="">
  </picture>
  <h1>Fommi</h1>
  <p><strong>Your desktop, within reach.</strong><br>
  Control a Mac or Windows PC from your computer, iPhone or iPad over LAN or Tailscale.</p>
  <p>
    <a href="https://github.com/terrytan95/fommi/releases/latest">Download for Mac</a> ·
    <a href="#quick-start">Quick start</a> ·
    <a href="#connect">Connect</a> ·
    <a href="#tailscale">Tailscale</a> ·
    <a href="#guides">Guides</a>
  </p>
</div>

![Fommi Demo showing recent computers on Mac and picture controls on iPhone](docs/readme/fommi.jpg)

<p align="center"><em>Demo on Mac and iPhone · Sample computers and a simulated desktop</em></p>

## Pick up where you left off

- **Find your computer.** Pin favorites, add nicknames and reconnect from the Recent tab. A Mac or PC can share its screen while controlling another computer.
- **Turn your phone into a trackpad.** Tap the desktop directly or move a pointer, scroll with two fingers and type with the on-screen keyboard. [Explore mobile controls](docs/MOBILE.md#controls)
- **Tune the picture for the task.** On Apple devices, choose **Fine detail** for reading or **Low latency** for quick interactions. Set resolution and frame rate independently and save them per computer.
- **Choose who gets control.** Approve a view-only session, offer a one-time control code or trust a controller for future visits. A Mac host can also allow devices on your own [Tailscale account](#tailscale).

## Quick start

**Development preview.** Use a dedicated test account with an empty desktop. [Physical device and network checks](docs/ROADMAP.md#physical-matrix) are still in progress. Keep the listening port off the public internet.

| Platform | Role |
| --- | --- |
| [macOS 26+](#try-the-mac-demo) | Host and controller |
| [Windows 11](docs/WINDOWS.md#build) | Host and controller |
| [iOS and iPadOS 26+](docs/MOBILE.md#build-and-run) | Controller only |

[Download the latest macOS installer](https://github.com/terrytan95/fommi/releases/latest) for Apple silicon or Intel. This preview uses an Apple Development signature and lacks Apple notarization.

### Try the Mac Demo

With Swift 6.2+ and Go 1.26+ installed, run these commands from the repository root. One Mac is enough.

```sh
./scripts/build-mac.sh
open .build/app/Fommi.app --args --demo
```

If Fommi is already running, end live sessions and stop listening first. Choose **Fommi → Open Demo** (⇧⌘D), then connect to the sample **Mac mini**. Demo uses local artwork, sends no remote input and discards its library on exit. Launch without `--args --demo` for the real library, which starts empty.

<details>
<summary><strong>Build notes for Mac, Windows and mobile</strong></summary>

- **Mac** — Use a compatible macOS SDK. Run the script before opening `Package.swift` in Xcode and again after PairCode changes. It prepares the local PairCode archive. SwiftPM fetches Swift Certificates, Swift Crypto and Swift ASN.1 at locked revisions. Use `./scripts/build-mac.sh --optimized` for a smaller build. Both builds replace only the generated bundle at the same path and use ad hoc signing. A rebuild can affect [macOS permissions](docs/PERMISSIONS.md#mac) and Keychain recognition.
- **Windows** — Use Go 1.27.5+ or the patched 1.26 line (1.26.12+) on x64 or ARM64. Run `./scripts/build-windows.sh` from Git Bash. Keep the unsigned development executable and notices together in `.build/windows`.
- **iPhone and iPad** — Use Xcode with an iOS 26 or newer SDK and Go 1.27.5+. Open `FommiMobile.xcodeproj` and select **FommiMobile**. Use a simulator or configure development signing for a physical device.

</details>

## Connect

The **host** shares one display. The **controller** is the device you use to view or control it. Keep the host unlocked, with Fommi open and reachable on your private network.

1. **Enable sharing on the host.** On Mac, select the host role in Settings, check screen access and choose **Display to share** if you have multiple displays. Turn on **Allow new connections**. On Windows, choose **Allow requests**. Enable input only if you want to grant control.
2. **Add the computer.** On the controller, choose **Add computer**. Enter a host name or IP address without a URL scheme or port. Use **More options** for a nickname, device type or additional addresses, up to eight total. Saving an address grants no access.
3. **Request a session.** Choose **Connect**. On Apple devices running 0.0.36 or later, confirm the same request number on both devices over a trusted channel. Older peers and Windows still require checking both fingerprint rows. Decline any mismatch.
4. **Choose access on the host.** For a numbered request on the main display of a Mac running 0.0.39 or later, choose **Trust and allow control** to let this controller reconnect automatically while sharing is on. **Control once** and **View only** last for one session. For a previously saved computer without a host grant, confirm once to establish trust.

On a secondary Mac display, approve each request or use a code with **This session only**. To switch displays, turn off new connections and stop the guest. A display configuration change stops sharing and clears the selection.

**To end a session**, choose **Disconnect** on the controller. On the host, choose **End session**. This stops viewing and control immediately and keeps any saved trust. Closing the Mac window or disabling new requests leaves active sessions running. Quitting Fommi ends them.

<details>
<summary><strong>Use a six-digit code or grant long-term trust</strong></summary>

**Anyone who can reach the host and knows the current code can take control once.** Show a code only when you are ready to share.

1. Enable sharing and allow capture and input. In Mac Settings choose **Show a pairing code**. On Windows choose **Pairing code**. Select **Show code and allow control**.
2. On the controller choose **Add computer → Pairing code** or **Pairing code** on Windows. Choose the nearby computer or enter its address. Enter all six digits, including leading zeros. **This session only** is the default.
3. The [code](docs/ARCHITECTURE.md#one-time-control-code) changes every minute. The invitation closes after one use, five attempts or five minutes. The host can cancel it at any time. One-session codes require 0.0.13 or later.

For repeat access, choose **Long-term trust** below the digits before connecting. Both devices need 0.0.15 or later. With 0.0.16 or later on both devices, the host sees the requesting device’s name. Names can repeat. Approve only a request you initiated. If either device runs 0.0.15, compare the fingerprints on both screens. Declining ends the request.

On Windows or when sharing the main display on Mac, a trusted controller can reconnect without asking while the host is unlocked, Fommi is running, sharing is on and screen and input permissions are available. To [revoke access](docs/ARCHITECTURE.md#long-term-trust), open **Settings → Trusted devices** on Mac or **Trusted devices** on Windows. Revoke one controller or all of them. Deleting the saved computer on the controller leaves the host’s grant in place.

</details>

<details>
<summary><strong>Pair a phone or tablet with QR, Apple Account or USB</strong></summary>

On Mac, open **Settings → Pair a mobile device**. On iPhone or iPad, choose **Pair with a Mac** from the empty library or link menu. Keep both apps open.

- **QR code** — Choose this option on Mac or **Pair mobile** on Windows. On the mobile device choose **Scan QR code**. Scan only your own computer. The invitation expires after two minutes or one use. You decide whether to grant camera and local network access.
- **[Apple Account](docs/MOBILE.md#apple-account)** — Fommi redeems one active Mac invitation through iCloud Keychain. Use the same account, a reachable network and matching development signatures. The default ad hoc Mac build and Simulator cannot use this method.
- **[USB cable](docs/MOBILE.md#usb-cable)** — Attach one iPhone or iPad. Review system trust prompts yourself. If asked, choose **Allow once** on Mac. Compare the Mac fingerprint on both screens before confirming on mobile. Sessions still need a network.

These methods save a computer under **All devices** without changing sharing settings. Rescanning the same identity preserves favorites, history and picture settings.

</details>

## Tailscale

Open **Tailscale** in the sidebar, tab bar or Windows toolbar. Your network policy determines which devices appear.

- **iPhone and iPad** — Choose **Sign in to Tailscale** and approve Fommi on Tailscale’s page. Fommi joins as a separate controller through [tsnet](https://tailscale.com/docs/features/tsnet). Your system VPN stays unchanged.
- **Mac and Windows** — Choose **Link current account** to use the signed-in Tailscale client. Unlink before changing users or networks.

On Apple devices, choose **Connect** for a computer owned by your Tailscale account. Fommi checks the selected computer and requests a session in one step. For other computers, choose **Check Fommi**, then **Request control** or **Request view** within 30 seconds.

A Mac set up for hosting with a linked local account allows your own Tailscale devices by default. Both ends verify the account on the live connection. This access covers the selected main display and uses only existing macOS permissions. Turn off **Allow my Tailscale devices** in Sharing to end account access. **Allow other connections** controls ordinary requests separately. Lock or sleep still stops sharing.

<details>
<summary><strong>Full directory, subnet routes and verification</strong></summary>

For the optional full directory, open **Advanced directory access** on Apple devices or the directory form on Windows. In [Trust credentials](https://console.tailscale.com/admin/settings/trust-credentials), create a dedicated [OAuth client](https://tailscale.com/docs/features/oauth-clients) with only [devices:core:read](https://tailscale.com/docs/reference/trust-credentials). Enter the client ID and secret directly in Fommi and select **Link device directory**. Read access may require a tailnet administrator.

Use the external Tailscale client for the full directory and subnet routes. For an approved subnet router, enter the destination’s LAN address. Manual and routed addresses use system networking over TCP 49271 by default.

A missing response can mean Fommi is closed, outdated, busy or unable to share. Previously paired computers must match the saved fingerprint. A check alone never adds a computer. When you request access to a new computer, verify both fingerprint rows and let the host choose how much to share.

[Directory privacy](docs/PERMISSIONS.md#tailscale-directory) · [Device checks](docs/DEVICE-CHECKS.md#tailscale-directory) · [Tailscale SVG credits](https://tailscale.com/press)

</details>

## Guides

[Mac permissions](docs/PERMISSIONS.md) · [iPhone and iPad](docs/MOBILE.md) · [Windows](docs/WINDOWS.md) · [Architecture](docs/ARCHITECTURE.md) · [Device checks](docs/DEVICE-CHECKS.md)

<details>
<summary><strong>Picture, input and appearance</strong></summary>

- **Picture** puts Auto, 480p, 720p, 1080p and 4K first on Apple devices. The 480p option requires a compatible host. You can still choose other sizes and set the frame-rate limit separately up to 165 fps. Auto targets 60 fps when supported. The picture fits without stretching. Check **Measured frame rate** during motion for actual performance.
- **[Stream quality](docs/MOBILE.md#stream-quality)** offers Low latency, Balanced, Fine detail and Data saver on current Apple peers. Apple peers prefer H.265 and fall back to H.264 or JPEG. Video can use QUIC datagrams over UDP on the same port as TCP. TLS over TCP carries authorization, control, keyframes and recovery. TCP alone remains supported.
- **[Full screen](docs/MOBILE.md#full-screen)** on iPhone and iPad keeps the current control grant. Choose **Fit picture** to see the desktop or **Fill screen** and drag the overview to reach cropped edges. The hand button opens gesture, keyboard, voice and display settings. Window fitting and text field detection require approved control of a compatible Mac.
- **Input** starts when you click or tap inside the picture after approval. Press Esc on Mac or Windows to release focus. Use **Keyboard** or **Send text** for committed text, including Chinese.
- **Clipboard** is optional. Enable **Receive clipboard text** on the host Mac, then reconnect. In the session keyboard, use **Paste** to send plain text up to 4 KB, then ⌘ V to paste it. On iPhone and iPad, **Send new copies to Mac** also forwards new text while Fommi is in front during control.
- To copy the other way, enable **Allow clipboard reads for the next session** on the Mac before connecting. During control, choose **Copy from Mac clipboard** in the session keyboard to replace this device’s clipboard with up to 4 KB of plain text. The Mac can revoke access at any time. All clipboard options start off. Avoid copying passwords and codes while sharing.
- **Play system audio** in Picture requests approval on the Mac for this session. This can include notification sounds. The microphone stays off.
- **File transfer** on Apple devices requires a control session. Send one file up to 8 MiB. The recipient chooses the folder before transmission. Existing files stay untouched.
- **Appearance** on Apple devices supports Follow System, Light and Dark. Choose Mint or nine muted palettes in **Settings → Color theme**. The Mac Dock icon follows Fommi. On iPhone and iPad, choose **Settings → App icon** for nine alternatives or restore Default. Windows follows system appearance.
- **Language** supports English, 简体中文 and 繁體中文 or the system language. Look in Settings on Apple devices or beside the Windows pairing button. The OS controls permission prompt language.
- **Startup** is optional. Choose **Open Fommi at login** on Mac or **Open at sign-in** on Windows. Unlock the computer through the OS before requesting access.

</details>

<details>
<summary><strong>Run local checks and inspect the five Demo views</strong></summary>

```sh
(cd PairCode && go test -race ./...)
./scripts/test-tailnet.sh
./scripts/interop.sh --all
(cd Windows && go test -race . ./internal/session)
python3 -B scripts/test_path_check.py
```

Use `./scripts/test.sh` for Swift only or `./scripts/interop.sh` for cross-language verification. Test peers use loopback, temporary identities and generated images. They never capture real desktops or post OS input.

Normal first launch opens O01. In Demo, inspect M08 and open the menu preview for B01. Connect to the sample Mac mini for M09 and reopen the preview for B09. Both surfaces share one session. See the [selected designs](docs/UI-SPEC.md).

</details>

---

[Roadmap](docs/ROADMAP.md) · [Test results](docs/VALIDATION.md) · [Release checklist](docs/RELEASE.md) · [Issues](https://github.com/terrytan95/fommi/issues) · [Private board](https://github.com/users/terrytan95/projects/3/views/1)
