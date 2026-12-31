# Physical device acceptance

Test only computers you are authorized to share. Use a separate account, hide notifications and close private work before allowing a guest. Sharing covers the entire selected display. A test page cannot prevent another app or notification from appearing.

## Safe test target

On the host open [host-check.html](validation/host-check.html) locally in a browser. Full screen is optional and user-directed. This page has no network dependencies, persistent storage or input history. It shows a moving marker and page refresh counter, four corner targets, current modifier and button state, right-click and wheel counts and a disposable text field. Enter only synthetic text. The page's counter measures page updates. Fommi's **Picture** panel measures received pictures.

On a Mac with two displays, place the secondary display above or left of the main display and use different scale factors. Choose the secondary display and verify all four targets, scrolling and window fitting. Confirm a trusted device needs approval there. Change the layout or disconnect that screen while a request is pending and again during a drag. Verify sharing stops, held input releases and the main display never appears.

## Route evidence

Use the existing network and already approved [Tailscale subnet router](https://tailscale.com/docs/features/subnet-routers). Directory binding is optional and leaves grants, firewall rules, routes and router settings alone. Manual host names and IP addresses remain available. Bonjour discovery is unnecessary. A verified route does not authorize capture.

| Route to test | Required observations |
| --- | --- |
| LAN | Two distinct devices on the intended LAN. Use the host's LAN address and verify the selected endpoint. |
| Tailscale peer | The controller and host are existing peers. Use the host's Tailscale address. Use independent Tailscale connection evidence if reporting direct transport versus relay. |
| Subnet router | The controller is outside the target LAN. Select its routed LAN address. Verify the chosen prefix, router and return path. The final authorized host must have no Tailscale client for this case. Verify its Fommi fingerprint, never the router's. |

On Mac or Windows with Python 3.9+, run the following with the actual selected numeric address. Use `python` if appropriate on Windows.

```sh
python3 -B scripts/path_check.py "$HOST_IP"
```

The helper reads only local route and Tailscale status data. It sends no probe to the target. It checks whether the system-selected source or interface also has the local Tailscale address. A Tailscale peer needs an exact peer IP match. A routed prefix needs a non-default PrimaryRoutes match. An allowed route alone is insufficient. An unknown result is inconclusive. The helper never prints device names, IPs, tokens or peer lists. On iPhone or iPad use the existing network UI for route evidence.

If DNS lookup fails, compare the numeric address. For a refused port, check the host role and whether requests are enabled. If a route is missing or access is denied, inspect the local connection and have an authorized administrator check policy. A timeout has multiple possible causes. Do not reset the saved fingerprint to fix a network error.

## Fommi Relay

Use three authorized lab devices running 0.0.27 or later. Keep test desktops empty. Get permission from the network and device owners before testing on managed equipment. Relay is off by default and does not advertise subnet routes.

1. Pair the Apple controller with both the bridge Mac and the destination. The bridge needs its own pairing with the destination, including a private IPv4 address. The destination can be a Mac or Windows PC. Use separate device identities.
2. The bridge must already trust the controller, and the destination must already trust the bridge. These are **long-term remote control grants**. Use only devices that should have that access. The original controller still needs independent authorization from the destination.
3. On the bridge Mac enable both roles and allow new connections. In **Settings → Fommi Relay**, enable **Use this Mac as a bridge** and select only the authorized destination. The bridge accepts one session at a time. Stopping sharing resets its relay permissions.
4. On the destination allow new connections. On Mac enable **Accept requests via trusted bridges**. Windows asks for local approval of the trusted bridge on each attempt. Verify the final request identifies the original controller.
5. In the controller’s saved computer menu, choose **Connection route** and the bridge. **Relay only** tests the bridge path. **Direct, then relay** tries ordinary addresses before Tailscale addresses, then uses the bridge for reachability failures. An identity mismatch or denial must stop the attempt. **Direct only** clears the preference.
6. Check the bridge name under **Picture → Connection details**. With 0.0.28 or newer on all three Apple devices, use moving content and check for measured QUIC video. Small H.264 and HEVC inter frames can use a separate, end-to-end QUIC lane. Approval, input, frame descriptors, keyframes and large images stay on TLS over TCP. Older bridges, Windows destinations and JPEG use reliable delivery. The bridge sees endpoint identities and traffic timing, and must never start capture or input for a relay session.
   - Test blocked UDP and loss during video. Expect reliable video without another approval or a control upgrade. UDP must match the two TCP endpoint pairs. Port translation or network policy may prevent QUIC. Leave network rules unchanged.
7. Test a denied final request, view-only access, a changed pin, revocation, interruption and stopping sharing. The bridge must reject unlisted computers. A remote request cannot select an arbitrary address or port. After a relayed session ends or drops, connect again manually. Forgetting either pairing clears that route. Record real LAN and Tailscale results separately from loopback tests.

## Tailscale directory

- From a fresh iPhone or iPad install, confirm that the Tailscale tab offers sign-in without credential fields. Cancel once. Then sign in on an authorized test network, approve the controller if required, check one visible desktop and check that the request numbers match on both devices. Relaunch, cancel a request and unlink. Check that system VPN settings and saved computers have not changed.
- On a Mac, link the signed-in account. Switch to Recent and Settings and back. Repeat during refresh and after hiding and reopening the window. The visible directory should reload automatically or provide a specific error and retry.

1. With a disposable profile and no selected devices, bind the signed-in client. Compare visible rows, including offline and controller-only devices, to the local client. Switch accounts and refresh. Confirm the old binding refuses the new directory. Unlink without changing the paired library or the active VPN.
2. Use a dedicated read-only OAuth client to compare the full inventory to the same tailnet's console. Check revoked credentials, missing scope, a temporarily locked credential store and a device with no current connectivity signal. Exclude secrets, addresses and names from evidence.
3. Check one authorized test host. Verify no approval prompt, screenshot, input or history change. Repeat with sharing disabled, a different host certificate, an old app and a pending session. Confirm the availability result expires and a mismatched identity cannot become trusted.
4. Request a session on a responding host, compare request numbers on Apple devices or both fingerprint rows with a legacy peer, deny once, then approve view only. Check that the first frame still requires confirmation. Repeat with control on a dedicated test machine. A direct request in the UI does not describe whether Tailscale uses a direct or relayed network path.

## Invitation checks

On an unlocked test computer with sharing off, show a code. Scan it in Fommi on a mobile device. Confirm only the verified record appears in All devices. Quit and reopen the mobile app. Confirm the saved name and pin are intact. Rescan with a new code, then repeat with a stale code. Confirm the nickname and picture settings stay with the original identity. Use separate codes to check cancellation on close, minimize, sleep and lock. Restoring the window must not restore a cancelled invitation. Record any acceptance of an old code as a failure. Do not include a readable code or personal device details in a report.

On two signed devices, try **Apple Account** on the same account and network. Check that one active invitation pairs without a scan and that cancellation, an expired invitation, disabled sync, different accounts and mismatched certificate fingerprints leave the controller unpaired. Use dedicated test devices with these configurations. Repeat with two simultaneous invitations. Check that the controller waits for a single invitation. Never record the ticket or any account identifier.

On one physical iPhone or iPad, try **USB cable** with sharing off and Wi-Fi disconnected. Check first use, a repeat attempt more than ten minutes after boot and an upgraded Mac. Verify the extra Mac confirmation when required, compare fingerprints and confirm on the controller. Try a charge-only cable, two USB devices, a Wi-Fi-only device, disconnect before confirmation and backgrounding the controller. None may create a pin. After success, reconnect the network and verify that connecting still requires consent. Repeat on both device families.

## Six-digit control

Use a dedicated desktop and test data. Keep real codes, device names and addresses out of logs and screenshots.

1. With sharing on but input unavailable, check that the desktop cannot issue a control code. After local authorization, open the code window and explicitly allow control.
2. Choose **Add computer → Pairing code** on the controller. Test a single nearby host, two hosts and a manually entered address. Never send one code to multiple hosts. Denying local network access must leave manual entry available.
3. Try an incorrect code, a code replaced after a minute and a code from a closed window. No record, picture or input should appear. Confirm that five attempts across rotations close the invitation. Closing the window during verification must also cancel it.
4. Start a fresh invitation. Enter the current code. Verify a single controller gets a real picture and can type into the test target without another approval. A second controller cannot reuse the code. End control and reconnect normally. Both devices must ask for approval. Check that previous nicknames, favorites and picture choices survive.

## Trusted devices

1. Use two disposable identities with Fommi 0.0.15 or newer. Check that **This session only** is selected on each new code sheet. Choose **Long-term trust**, enter a valid code and decline on the host. Confirm no picture, input or new trust record. Repeat against a 0.0.14 host and check the upgrade guidance.
2. Repeat on matching 0.0.16 builds. Confirm the requesting device name appears without a fingerprint checkbox, then approve on the host. Repeat with a 0.0.15 peer and check the legacy fingerprint prompt on both devices. Restart both apps, unlock the host and explicitly allow sharing. Connect from the saved computer list without retyping a code. Check that another device still needs approval.
3. Revoke the active controller, verify that sharing with it ends and confirm that reconnecting now needs approval. Repeat with **Revoke all**. Check lock, missing input access and sharing off separately. Verify local persistence after relaunch on each OS.

## Mobile control preferences

Use a disposable document on the approved display. Try Direct, Trackpad, two-finger tap and scroll, drag handoff, natural direction, both speeds and both pinch modes. At 5× zoom check all four corners and the reset button. Hot-plug a mouse and a keyboard. Compare the on-screen and physical Esc paths. Check an editable field, secure field and read-only label. Verify that no keyboard opens from an unapproved or view-only peer. Check cancellation during a drag and on backgrounding.

Opt into window fitting and switch among two standard windows, a dialog and a second display. Verify that only eligible windows on the shared display resize and that manual resizing is preserved. Confirm external screen attachment, loss and privacy on backgrounding with HDMI and AirPlay. Check the single input owner with iPad multitasking. Test microphone denial, offline recognition, stopping dictation before sending, wrong shortcuts and app-specific zoom support. Do not use private documents or include live desktop frames in test reports.

## Mobile full screen and motion

1. Use a nonprivate test display. Start view-only, enter full screen and confirm that controls cannot send input. Reconnect with control. Check all four corner targets in Fit, then use the overview to reach the same targets in Fill. Rotate the device, try Direct and Trackpad, collapse and move the toolbar, open Picture, then exit full screen. The same approved session should stay connected.
2. With Auto selected, record the target, received dimensions, codec and measured FPS over at least 10 seconds of continuous motion. Repeat on the same route, device and workload with a fixed 1080p and 60 fps target. Record cold first-frame time separately from steady motion and idle updates. Confirm Auto resizing never replaces a saved preference.
3. Verify an older JPEG peer, a hardware H.264 connection and a current Mac with HEVC. Confirm that a failed decoder can only lower the current codec limit. Stop sharing during capture, during a resize and on a still desktop. The previous image must expire and input must stop. Use only authorized route changes and system permission actions.

## Checks for each combination

1. Verify both OS versions, Fommi build and the network case. Start with listening off. Cancel a request, reject an unmatched fingerprint and decline a share. None may produce a first frame or advance history.
2. Check both rows on both devices. Grant view only. Verify a changing counter, then pause the counter. The picture must stay live while new captures arrive. Confirm that no controller input reaches the test page.
3. Disconnect. Reconnect with control. Confirm the previously pinned host and fresh consent. Check the first approved frame time, actual dimensions, observed FPS over at least 10 seconds and received updates in B09. Open and dismiss the popover repeatedly without starting another session. On a Mac, keep the main window on a different desktop. Click the actual status icon from the current desktop with the main window open, minimized and closed. The panel must appear below that icon without a desktop switch. Check that it closes on a desktop change and that the in-window Demo preview stays with its own window.
4. At 1280 × 720 and 1920 × 1080 bounds, try 15 and 30 fps separately. Check that all 28 fixed sizes and 17 independent limits are available between current peers. Test 120, 144 and 165 fps ceilings at a low size and at 3840 × 2160. Record actual dimensions and observed FPS separately. A legacy host only advertises 2560 × 1440 at 15 fps. Verify it rejects unsupported combinations without discarding the last valid choice. Change host aspect ratio only on a test device if authorized. Check bounds and absence of stretching.
5. Tap all four targets after resizing the viewport. Confirm local controls and bars never act on the host. Use right click and scrolling, send 你好 Fommi, test modifiers and shortcuts, and verify Esc and focus changes release held state.
6. While a button or modifier is held on the test page, interrupt the test link using a user-approved method. Confirm host release, stale frame removal, no input replay and fresh consent on the single retry. Repeat with screen permission revoked by the user. Verify that a new display or new consent cannot show old pixels.
7. On Mac test window close, reopen, minimize, full screen, another outgoing target and cancellation. Run both directions. Stop new admissions and attempt another request. The first guest must remain visible until explicitly stopped. Stopping one direction must preserve the other.
8. Verify the permission guide on the installed OS. Do not infer permission from an illustration or a drop. Record actual system settings behavior, reduced motion, reduced transparency, VoiceOver, a long nickname and all three languages. Switch back to the system setting.
9. End all sessions. Confirm no held input, background listener, replay, screenshot, credential in preferences or unexpected saved setting. Verify restart and explicit unpairing. Report failures even if a later retry succeeds.

## Evidence record

Use device aliases and a test-run ID. Never include private desktop frames, live identifiers, full addresses, keys or entered text in Git.

| Build / date | Controller OS | Host OS | Route and proof | Grant | First picture ms | Requested limits | Received size / measured fps | Pointer, IME and release | Reconnect and revocation | Outcome |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Pending | — | — | — | — | — | — | — | — | — | Unverified |
