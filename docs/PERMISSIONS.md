# Permission checks and consent

## Mac

Controllers can connect without local capture or event-posting grants. Hosts select the role, use **Request access** or the matching system pane, then **Check again**. Fommi checks on entry and on activation. Pressing a button never proves permission.

| Capability | What the application verifies |
| --- | --- |
| Screen | CGPreflightScreenCaptureAccess gates listening. Sharing requires a local grant for the main display and successful ScreenCaptureKit capture. |
| Input | CGPreflightPostEventAccess gates the control choice. A negative or unverifiable result leaves view-only access available when capture is authorized. Input Monitoring is separate and is never requested. |
| Network | A connection or listener is started only on a user action. The local network usage description is localized. Network.framework can report local network denial, DNS failure, refused port or missing route. A timeout gives no specific policy verdict. |
| Other | No microphone, camera, Full Disk Access, global input tap or automatic system approval. |

Use **System Settings → Privacy & Security**. The input guide distinguishes Accessibility on macOS 26, Device Control and Data Access on early macOS 27 and System & App Protection Override from 27.3. Review the exact build and target scope. A positive preflight cannot guarantee input in every application. Deep links are best-effort and have a manual path. The app cannot infer whether an unknown result represents a denial, a per-app restriction or a managed policy.

**Show Fommi in Finder** checks the running bundle identifier, executable and file URL. Confirm the correct app before granting access. Direct dragging stays disabled until a specific OS and permission pane are shown to accept a real application file. The illustration is a guide. Use the system list, picker or Add button where available.

**Allow new connections** starts a listener on TCP 49271. When enabled, this listener can receive requests on multiple interfaces. Use it only on authorized networks. Compare both device fingerprints for each request. Disabling new requests leaves an approved guest visible in the main window and popover. **Stop control** ends that guest. Session loss, display change, screen sleep and failed access checks cause teardown. Test revocation and lock behavior on each supported OS.

## Other platforms

iPhone and iPad can initiate sessions and have no host role. Backgrounding the controller ends a real session and discards pixels. Tailscale use depends on the system's existing routes and access policy. Windows runs as the current interactive user. The host refuses an inaccessible or non-default input desktop, checks the primary geometry and closes sessions on lock or suspend. Protected windows, higher-integrity apps and secure desktop input are outside scope.

## References

[Apple local network privacy](https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy) · [Apple permission change announcement](https://developer.apple.com/news/?id=oqng0zjk) · [Mac screen recording settings](https://support.apple.com/guide/mac-help/control-access-screen-system-audio-recording-mchld6aa7d23/mac) · [ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-in-macos) · [Windows SendInput](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-sendinput) · [Windows data protection](https://learn.microsoft.com/en-us/windows/win32/api/dpapi/nf-dpapi-cryptprotectdata)

## Pairing and sign-in

Pairing needs only local network access on the desktop and access to the camera and local network on the scanning device. Open TCP 49272 only within an authorized path and while pairing. Never publish either port. The temporary ticket is sensitive. Protect it from screenshots and screen sharing. A saved computer must still be approved for each session.

[Mac login items](https://developer.apple.com/documentation/servicemanagement/smappservice/mainapp) and [Windows Run entries](https://learn.microsoft.com/en-us/windows/win32/setupapi/run-and-runonce-registry-keys) start the user application after sign-in. Neither setting supplies credentials. Use [Mac authentication](https://support.apple.com/en-us/102442) or [Windows sign-in](https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-lockworkstation) to unlock. Mac screen sleep, user session deactivation and the supplemental lock signal revoke sharing. Windows lock and session disconnect notifications also cancel invitations. Verify each lock path on a dedicated device before relying on it.
