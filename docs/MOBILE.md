# iPhone and iPad controller

[Mobile interface](https://github.com/terrytan95/fommi/issues/7) · [Network acceptance](https://github.com/terrytan95/fommi/issues/4)

The universal iOS 26 and iPadOS 26 target shares Swift transport, certificate handling, preferences, decoding and presentation state with Mac. Only macOS builds the host, permission checks and event posting. The controller never accepts screen sharing requests. USB pairing uses a short-lived loopback listener. One interactive window owns the session, library and temporary Demo preferences. An external presentation scene shares its picture. The iPad layout still adapts to window size.

## Build and run

1. Use Xcode 26.6 or a compatible version with iOS 26 support and Go 1.27.5 or newer. The Xcode build phase compiles the pinned Tailscale and PairCode dependencies into one archive and packages their notices. Open `FommiMobile.xcodeproj` and select **FommiMobile**.
2. Choose a simulator. A physical device needs your development team, provisioning and an unlocked device. No distribution credentials are included.
3. Start with an empty library. Choose **Scan QR code** for a two-minute invitation shown by Fommi on your computer. Alternatively add a LAN, Tailscale or routed address. Choose picture limits, connect and wait for host approval. The request shares your device name. Check the request number on both screens, or both fingerprint rows with older hosts and Windows. If iOS asks for local network access, grant or decline on the device.
4. With control enabled, tap to click, hold for a right click, drag with one finger or scroll with two. The fitted surface excludes the surrounding bars. Use a hardware keyboard or the **Keyboard** panel to send committed Unicode text and specific shortcuts. Device-reserved shortcuts and IME composition remain hardware checks.
5. Picture appears below the canvas in portrait or beside it in landscape. Returning to the computer list preserves a session. Inactivity releases held input. Moving to the background ends the real session. The temporary Demo remains separate and view-only.

If you switch apps while waiting for **Long-term trust** approval, return to Fommi before the request expires. The same request can continue while its connection stays open. If the computer approves while you are away, Fommi waits for you to return and unlock the app before it saves the computer or requests a picture. If the connection ends or the request expires, use a new code.

For a session that was already connected, use **Reconnect** after returning from the background. Fommi restores the previous view only after verifying the saved identity and receiving a new grant. Switch computers from the session toolbar or full-screen menu. Confirming ends the old session even if the new computer cannot connect.

## Home Screen widgets and App Lock

Sign both **FommiMobile** and **FommiWidgets** with the same development team. Open Fommi once, then add a small, medium or large Fommi widget for up to one, three or six computers. Choose **Edit Widget** to show recent connections first, show the last connected computer or pick a custom list for that widget. Tapping a computer opens Fommi and requests the usual connection. Removing a saved computer invalidates its shortcut.

Turn on **Settings → Privacy → App Lock** to require Face ID, Touch ID or the device passcode on launch and after backgrounding. Changing this setting also requires authentication. It starts off. A widget tap waits for unlock. Cancelling authentication discards the request.

A separate device-only Keychain group shares the computer IDs, types and filtered display names with the widget. App Lock replaces names with short identifiers. The system may briefly retain a previously rendered widget until it refreshes. Widgets never receive session images or pairing credentials.

## Add a computer

Paste or type a host name or IP address. Adjust the suggested name and open **More options** for a local nickname, computer type or additional addresses. Saving the address leaves the computer unpaired.

For immediate control, use **Add computer → Pairing code**. Ask the owner to choose **Show code and allow control** on a sharing Mac or PC. Select that computer or enter its address, then enter the current six digits and tap **Connect**. **This session only** is selected by default. On 0.0.15 or newer, choose **Long-term trust** to request reusable control. With both devices on 0.0.16 or later, confirm the device name on the host. iOS may report a generic name such as iPhone or iPad. If either side uses 0.0.15, compare both fingerprints before confirming. Next time select the saved computer. The host can revoke access under **Trusted devices**. A code cannot locate a computer across the internet on its own. For other methods use **Scan QR code**, **Pair with a Mac** or **Tailscale**.

## Full screen

Use the expand button to request landscape. **Fit picture** opens each time and keeps the entire desktop inside the safe area. Black bars preserve the desktop proportions. Choose **Fill screen** to crop the picture to the window. Drag the overview to reach hidden edges. If rotation is unavailable, the picture and controls rotate together inside the window. Exit to return to the original orientation.

Swipe vertically with two fingers to scroll even when zoomed in. Direct mode scrolls under the midpoint where your fingers started. Trackpad mode scrolls at the pointer. If the pointer is outside the visible area, tap once to reveal it and again to click.

The floating bar has exit, fit or fill, keyboard when allowed, more actions and collapse. **More actions** contains picture settings, controls, toolbar placement and disconnect. Collapse hides the overview too. The chevron brings the bar back. A separate external display keeps its own keyboard and trackpad layout. Demo and view-only sessions stay view-only.

On supported hosts **Auto** aims for 60 fps. Auto resolution uses the visible pixel size and the source shape. It steps down after sustained slow delivery and increases more gradually when delivery recovers. A fixed size or rate retains its own setting. Current Apple peers prefer hardware H.265, then hardware H.264, with JPEG available during startup or when video is unavailable. Earlier hosts and Windows use JPEG. The session reports the received size, codec and measured frames per second. Measure while scrolling or moving a window. A stationary desktop can produce very few changes. The OS, network and available hardware determine the rate you see.

Choose **4K · 3840 × 2160** in **Session picture** to request the largest frame. The host fits the desktop inside that size without upscaling. With current Apple video peers, Balanced and Fine detail can also reach 4K automatically on a large display or after you zoom in. For high refresh rates, try 90 or 120 fps and compare the measured rate while moving a window. Lower the resolution if motion becomes uneven.

## Controls

Open **Settings → Controls** or tap the hand in a session. Search by setting name. The app saves preferences separately from computers and pairings. Demo uses a temporary copy of the defaults and never sends input.

| Setting | Behavior |
| --- | --- |
| Touch | Direct maps a tap to the fitted image. Trackpad moves a virtual pointer from the center, then taps at its position. You can switch fingers to Direct automatically when a pointing device is present. Bluetooth setup stays in system Settings. |
| Touch and hold | Choose secondary click or drag. Tap with two fingers for a secondary click. During a drag, touch down with another finger before lifting the first one to continue. Lift all fingers to release. |
| Trackpad | Set independent pointer and scroll speeds from 0.25× to 2.5×. Natural scrolling changes two-finger direction. Hardware scroll events retain the system’s direction. |
| Pinch | Picture zooms locally from 1× to 5×. Start a two-finger drag sideways to pan a magnified picture, or move both fingers as you pinch. In view-only sessions you can pan in any direction. Full screen and view-only sessions always zoom the picture with touch. Outside full screen, App mode sends zoom shortcuts during control. Physical trackpad pinches still send shortcuts when control is allowed. Support depends on the app and keyboard layout. |
| Keyboard | Opt into showing the keyboard for text fields. A supported Mac reports a focus flag under an approved control grant. The keyboard panel always includes Esc. You can also show Esc on the session bar when a physical keyboard is present. |
| Windows | Fill each eligible foreground window on the shared display once per session. Manual resizing stays in effect. Disabling this option leaves earlier window changes in place. |
| External display | With a separate display scene connected, move the picture to it and use the device as a keyboard and touchpad. The OS can also mirror the device independently of Fommi. |
| Voice | Ask each time, compose a draft here, open Developer actions or send a configured Mac dictation or Skydive shortcut. The device asks for microphone and speech access only for local dictation. Fommi requires on-device recognition and sends text only on your explicit action. |

[Skydive](https://learn.chatgpt.com/docs/features/skydive) and [Mac dictation](https://support.apple.com/guide/mac-help/mh40584/mac) must be configured separately. Match the shortcut in Fommi to the one you use on your Mac. For Skydive input, choose to type on the Mac or compose locally and review the target before sending. A shortcut is a request. Fommi cannot verify the destination or forward microphone audio. If local dictation is unavailable, type in the draft instead.

**Developer actions** keeps the draft local until you choose to send it. Multiline sends use Shift + Return between lines and require a separate confirmation. Verify the destination first because some terminals execute commands on that combination.

External presentation uses a read-only scene delegate. The 27-series SDK build setting adds [scene accessory registration](https://developer.apple.com/documentation/uikit/presenting-content-on-a-connected-display). The iOS 26 SDK uses the external scene configuration. Verify both generations with physical displays.

## Tailscale

Outside Demo, open **Tailscale** and tap **Sign in to Tailscale**. Approve the independent Fommi device on Tailscale’s page. Some networks also require administrator approval. For a computer owned by the same account, tap **Connect**. This checks Fommi and requests a session. For other computers, tap **Check Fommi** first. Your system VPN is unchanged.

On the Mac, link the current Tailscale account, enable the host role and select the main display. **Allow my Tailscale devices** defaults to on. Access requires a live connection and the existing Mac screen permission. Input requires its own permission. Tagged nodes, other users on the network and the read-only OAuth directory do not qualify for automatic access. If an existing Fommi identity changes, verify it separately.

The [full directory](../README.md#tailscale) remains available under **Advanced directory access**. It uses an external network route. Existing bindings continue to work. Unlink a directory only if you want to change how Fommi connects.

## Apple Account

On both devices choose the same method in Fommi. Start in **Settings → Pair a mobile device** on the Mac and **Pair with a Mac** on the controller. Apple Account uses a two-minute invitation and the normal mutual TLS connection. Use one Mac invitation at a time. Check iCloud Keychain on both devices and use the same Apple Account. Fommi never asks for an Apple Account password.

Use the same App ID prefix and [shared Keychain group](https://developer.apple.com/documentation/xcode/configuring-keychain-sharing) on both signed builds. The mobile target keeps the app’s default group first and adds `$(AppIdentifierPrefix)dev.terrytan.Fommi.pairing` for device builds. On the Mac, an authorized developer with an existing matching Apple Development identity and a valid Mac development provisioning profile can run `./scripts/build-mac.sh --development-profile PATH`. The profile must cover the Mac, the Fommi bundle identifier and the pairing group. The script does not register devices or create certificates. Keep the profile outside the repository. Ordinary builds stay ad hoc and support QR and USB pairing.

## USB cable

Connect a single unlocked physical iPhone or iPad with a data cable and choose **USB cable** on both devices. Review system trust prompts on the device. Only confirm in Fommi if the fingerprints match. Use **Allow once** on the Mac when prompted. If the system cannot provide a USB route, check the cable and close other pairing apps. The Mac uses the system USB multiplexer, an interface without a public Apple compatibility guarantee. Validate OS changes and distribution suitability before release. The Simulator cannot perform physical USB pairing. After pairing, use a network for screen sharing.

## Appearance and nicknames

Choose **Settings → Language** to use English, 简体中文, 繁體中文 or the system language. Choose **Settings → Appearance** to change the controller and in-app mark. In **Settings → Color theme**, tap a swatch for an immediate preview and choose **Done** to close the picker. The selection is saved on this device as soon as you tap. Choose **Mint** to restore the default. Demo changes only last until you exit Demo. The remote picture keeps its own colors.

Outside Demo, open **Settings → App icon** and tap a theme to change the Home Screen icon on this device. The checkmark follows the system selection. Choose **Default** to restore the original light and dark artwork. This choice is independent of the in-app appearance and shared computers. Open **Edit computer** to enter a private nickname. A scanned device appears in **All devices**. The recent list requires a successful session.

## Verify

```sh
xcodebuild -list -project FommiMobile.xcodeproj
./scripts/mobile-check.sh
xcrun simctl list devices available
./scripts/mobile-check.sh "$IPHONE_UDID" "$IPAD_UDID"
```

The script builds once and runs the shared UI flow on the selected clean simulators. The checks cover first use, an empty library, invalid manual addresses, independent picture controls, Demo, full screen, overview navigation, rotation, return, disconnect, dark appearance, all three languages and the return to the empty library. Results are under `.build/mobile`. The real host route, physical gestures, shortcuts, network authorization, Keychain behavior and power transitions need a device.

A full Xcode installation is required for the simulator and device builds. The [earlier 0.3 simulator run](https://github.com/terrytan95/fommi/actions/runs/52663989430) covered the controller flow and the three language choices. The script also checks the installed scene configuration in the built app. Match the iPhone and iPad check to the current commit before accepting the changes.

## Stream quality

Open **Session picture → Stream quality** on a current Apple connection. The choice applies to this controller. Demo has a temporary selection. Fixed resolution and frame-rate ceilings keep their values.

- **Balanced** adapts delivery to sustained motion, with a 2–5 request window after negotiation.
- **Low latency** caps the window at two, reduces bitrate and skips background detail passes.
- **Fine detail** permits a higher bitrate. It shares Balanced's lossless refresh for static regions.
- **Data saver** reduces bitrate and caps Auto at a smaller resolution. It skips idle refinement.

In **Settings → Session settings → Transport mode**, choose **Auto**, **Prefer QUIC (UDP)** or **TCP only** before connecting. Auto pauses datagram video during sustained high latency or jitter. Prefer QUIC continues trying eligible frames while the lane is healthy. Both modes fall back to TCP when UDP is unavailable.

With 0.0.43 on both Apple endpoints, the relay warms up even when initial frames exceed the starting limit. The sender adjusts burst size and pacing, adding one repair fragment when space permits for frames of four or more fragments. A single missing fragment can then be recovered without resetting the decoder. Cursor updates can use the same lane with ordered TCP checkpoints. Input events stay on TCP.

The authenticated TLS connection keeps control events, keyframes, lossless strips and fallback video ordered. A session-bound, pinned QUIC channel can carry small dependent frames. Missing sequences or incomplete fragments cause a decoder reset and a request for a fresh frame over TLS. Unsupported or blocked UDP keeps TCP usable. The embedded Tailscale relay permits UDP only for the loopback port pair of the ticket-authorized TCP connection. A Tailscale label identifies that bridge. It cannot distinguish a direct path from a relay.

**Measured frame rate** counts frames received and decoded. Mbps is the encoded body rate. RTT measures application echo time including queueing. Jitter measures changes in that echo time. Encode and decode times cover local frame processing. QUIC share counts successfully decoded video frames in each sample. A gap counts a loss event once, including when the decoder discards several dependent frames. Recovery counts a successful fresh decode. Metal reports the first presentation per decoded frame when available. The graph retains the latest 60 decode samples in memory for the current session. These metrics cannot establish physical screen refresh or input-to-display latency.

With 0.0.30 or newer on both ends of a Fommi relay, the viewer negotiates a fragment limit and the host paces batches. A single loss requests a fresh reference frame. Repeated loss within five seconds pauses QUIC and allows at most two retries, after three and eight seconds. The same TLS session retains its grant. Under sustained load Auto can request 45 or 30 fps and return gradually to 60 fps. Explicit sizes and frame rates remain independent.

For acceptance, compare the same scrolling document over LAN and Tailscale with the same resolution and frame-rate ceiling. Verify TCP fallback with UDP unavailable, recovery during motion, text refinement when stationary, rotation, loss of host permission and immediate disconnect. Measure physical latency separately from synthetic loopback checks.
