# Permission checks and consent

## Mac

Controllers can connect without local capture or event-posting grants. Hosts select the role, use **Request access** or the matching system pane, then **Check again**. Fommi checks on entry and on activation. Pressing a button never proves permission.

A request can return without a visible prompt. When neither access check succeeds and the request returns false, Fommi tries to open the matching Privacy & Security pane while active and free of an app-modal window. Screen capture keeps its own system prompt. An unresolved check shows instructions in the card, including a manual path when the settings link fails. A successful URL open does not identify the pane or authorize input.

On macOS 27.3 or later, look under **System & App Protection Override**. Select the running Fommi app, or use the add button if offered. If you choose to allow specific apps, limit the selection to those you need. Return to Fommi and use **Check again**. Fommi leaves remote input unavailable if the event-posting check still fails. See [Apple’s permission guidance](https://support.apple.com/en-us/149699).

If you already granted control and the page still shows **Input inactive**, select **Check again** and then **Restart and check again**. The same process can keep an earlier event-posting result. Fommi opens the running copy with the input review selected and exits the old process once the replacement launches. The action is available only while idle, with sharing off and no editor open. You can also quit and reopen the same bundle manually. If input stays inactive, check which apps the grant covers and use **Show Fommi in Finder** to verify the copy. A new [ad hoc build can have a different code identity](https://developer.apple.com/forums/thread/751658).

| Capability | What the application verifies |
| --- | --- |
| Screen | CGPreflightScreenCaptureAccess gates listening. Sharing requires a grant for the locally selected display and successful ScreenCaptureKit capture. |
| Input | CGPreflightPostEventAccess gates the control choice. Accessibility trust alone cannot authorize event posting. With multiple displays, typing also requires a focused window whose center is on the shared display. Keyboard shortcuts and clipboard access can still affect the whole Mac. Input Monitoring is separate and is never requested. |
| Network | A connection or listener is started only on a user action. The local network usage description is localized. Network.framework can report local network denial, DNS failure, refused port or missing route. A timeout gives no specific policy verdict. |
| Other | No microphone, camera, Full Disk Access, global input tap or automatic system approval. |

Use **System Settings → Privacy & Security**. The input guide distinguishes Accessibility on macOS 26, Device Control and Data Access on early macOS 27 and System & App Protection Override from 27.3. Review the exact build and target scope. A positive preflight cannot guarantee input in every application. Deep links are best-effort and have a manual path. The app cannot infer whether an unknown result represents a denial, a per-app restriction or a managed policy.

**Show Fommi in Finder** checks the running bundle identifier, executable and file URL. Confirm the correct app before granting access. Direct dragging stays disabled until a specific OS and permission pane are shown to accept a real application file. The illustration is a guide. Use the system list, picker or Add button where available.

**Allow new connections** starts a listener on TCP 49271. When enabled, this listener can receive requests on multiple interfaces. Use it only on authorized networks. Check the request number with the person connecting. Names can repeat. If a peer uses the older verification screen, compare both fingerprint rows. Disabling new requests leaves an approved guest visible in the main window and popover. **End session** stops the guest without removing saved trust. In **Trusted devices**, check the controller fingerprint to distinguish devices with the same name. **Revoke** ends that device’s access and removes its automatic approval. Outgoing connections are independent. Session loss, display change, screen sleep and failed access checks cause teardown. Test revocation and lock behavior on each supported OS.

**Keep this Mac awake** starts off each time you allow new connections. It asks macOS to prevent idle display and system sleep, even while waiting for a guest. The display stays visible and automatic locking may be delayed. Turn it off at any time or stop accepting requests to release it. Fommi checks screen and input access while waiting. Display sleep, system sleep, locking or switching users ends sharing. After you return to your unlocked desktop, enable **Allow new connections** again to start a new listener.

## Tailscale directory

After host setup, a Mac linked to the local Tailscale client listens on TCP 49271 for your own devices by default. Fommi checks the connection endpoints, the current account and the peer reported by the signed Tailscale client. The selected main display and screen permission are required. Without input permission the session is view-only. Ordinary approval, saved device trust and Tailscale account access are separate. Revoking a saved fingerprint does not remove the device from Tailscale. Turn off **Allow my Tailscale devices** to end account access, or remove the device from your tailnet.

The optional iPhone and iPad sign-in uses an app-specific [Tailscale node](https://tailscale.com/docs/features/tsnet). Only a user action opens the Tailscale authorization page in Safari. The node stores its state in non-synchronizing, device-only Keychain items. Fommi binds the network, user and local node together. It never installs a VPN profile. Unlink removes the node state locally. Revoke its entry separately in the Tailscale console if needed.

A single-use loopback connection carries the existing end-to-end Fommi TLS stream to the selected peer on port 49271. The node checks the bound account, peer ID and address again. It cannot be used as a general proxy. The app builds the library with log uploads disabled.

The [desktop CLI](https://tailscale.com/docs/reference/tailscale-cli) reports the signed-in account and its visible devices. [Device visibility](https://tailscale.com/docs/concepts/device-visibility) depends on policy. To read the whole authorized directory, Fommi requests only `devices:core:read` from the official OAuth token endpoint and reads the tailnet's devices over HTTPS. It refuses redirects. Use a separate OAuth client with only this scope for each controller. Never send a secret through a ticket, screenshot or chat.

An Apple controller stores the client secret in a separate, non-synchronizing Keychain item. Windows uses the existing current-user DPAPI vault. Unlink removes the local binding and its credential. Revoke the client in Tailscale as well if it is no longer needed. The device list and availability results stay in memory. Only a deliberate request can add a new computer to the saved list.

Allowing requests also lets a Fommi client check whether the host currently accepts requests. Checks use a separate TLS connection and return no screen data or permissions. The reply indicates whether control can be requested. Offline, not detected and identity mismatch are distinct from authorization. A sign-in, IP address, status reply or previous session never authorizes input.

## Other platforms

iPhone and iPad can initiate sessions and have no host role. Backgrounding the controller ends a real session and discards pixels. Manual connections and subnet routers depend on the system’s existing routes and access policy. Windows runs as the current interactive user. The host refuses an inaccessible or non-default input desktop, checks the primary geometry and closes sessions on lock or suspend. Protected windows, higher-integrity apps and secure desktop input are outside scope.

## References

[Apple local network privacy](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy) · [Apple permission change announcement](https://developer.apple.com/news/?id=oqng0zjk) · [Mac screen recording settings](https://support.apple.com/guide/mac-help/control-access-screen-system-audio-recording-mchld6aa7d23/mac) · [ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-in-macos) · [Windows SendInput](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-sendinput) · [Windows data protection](https://learn.microsoft.com/en-us/windows/win32/api/dpapi/nf-dpapi-cryptprotectdata)

## Mobile controls

On Mac, approving control also permits an opted-in controller to request fitting a standard window on the shared display or checking text-field focus. Fommi reads role and geometry metadata only for these features. It sends a Boolean focus result and never copies field contents. View-only access cannot request these actions.

On iPhone and iPad, **Start dictation** requests microphone and speech-recognition access. The user controls these permissions. The app requires local recognition, keeps the draft in memory and sends only explicitly submitted text. A Mac shortcut relies on the Mac’s own settings and microphone. The external display option can show remote content on a connected screen, including via AirPlay. Check who can see it.

## Pairing and sign-in

QR pairing uses local network access and the mobile camera. [Apple Account pairing](MOBILE.md#apple-account) uses a signed shared Keychain group and network access. USB pairing requires a data cable and any OS device trust decisions. No Fommi flow grants OS trust or changes account settings. Open TCP 49272 only within an authorized path and while pairing. Never publish either port. The temporary ticket is sensitive. Protect it from screenshots and screen sharing. A saved computer must still be approved for each session.

[Mac login items](https://developer.apple.com/documentation/servicemanagement/smappservice/mainapp) and [Windows Run entries](https://learn.microsoft.com/en-us/windows/win32/setupapi/run-and-runonce-registry-keys) start the user application after sign-in. Neither setting supplies credentials. Use [Mac authentication](https://support.apple.com/en-us/102442) or [Windows sign-in](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-lockworkstation) to unlock. Mac screen sleep, user session deactivation and the supplemental lock signal revoke sharing. Windows lock and session disconnect notifications also cancel invitations. Verify each lock path on a dedicated device before relying on it.
