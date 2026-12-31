# Attended sessions

## Native shells

SwiftUI and AppKit implement the five selected surfaces. The main window and status item live for the life of the app. Each opening creates a fresh popover. The status panel follows the menu bar and dismisses on a Space change. The in-window Demo preview stays with the window. One main-actor Workspace owns the device library and one outgoing Session. The iPhone and iPad target compiles the same Shared directory. A Mac HostService independently owns one listener, one request or guest and the capture scope. The Windows build uses a native Win32 window, Go goroutines and a UI-thread dispatcher. Fommi installs no service. Opt-in trusted control runs in an unlocked desktop session while sharing is enabled.

Normal launch creates no sample peers or history. The Demo initializer has no persistent store, network connection or permission service. Demo artwork never acquires Live or input capability. Test peers live in test targets and run with a generated source and a recording input sink.

## Device identity and authorization

The Swift client and host use Network.framework and Security. Swift Certificates builds X.509 certificates using CryptoKit P-256 signing keys. Windows uses Go crypto/tls and crypto/x509. TLS 1.3 with mutual certificate presentation and the `fommi/1` ALPN identifier terminates at the final host. Tickets and resumption are disabled. Fommi adds no OS trust root or long-lived shared password.

Each self-signed leaf must pass time, algorithm, curve and self-signature checks. TLS proves possession of the leaf key. An unknown leaf can enter manual comparison, be checked against an invitation, or take part in the explicit six-digit flow below. With a legacy or Windows peer, the two people compare the first 128 bits of each certificate's SHA-256 fingerprint in the same order over an independent trusted channel. A mismatch must be declined. For manual setup the controller pins all 256 bits to the chosen record after a valid first frame. Future mismatches block that candidate. A second record cannot silently acquire the same pin. Removing a pin requires explicit confirmation while disconnected.

The host issues a fresh grant for the main display on each connection. Requests without a matching device authorization need local approval. A host can instead authorize one control session by explicitly displaying a rotating code. Input needs both the local OS capability and the current control grant. The host independently enforces this, even when the client ignores its UI restrictions. Changing the main display invalidates the Mac grant. Closing the listener rejects pending requests and leaves an approved guest intact. Stopping the guest ends that scope. A previous guest must establish a new authenticated connection.

In 0.0.36 Apple controllers send a validated display name in `requestName` on the inner TLS `hello` for a session, never on availability probes or outer relay packets. This discloses the controller name to the selected host before approval. The controller commits to a fresh 32-byte nonce bound to the TLS exporter and name. A compatible Mac returns an independent random challenge on an attended offer. The controller reveals its nonce. The Mac checks the commitment before presenting a prompt. Each end derives the same eight digits from the binding and both contributions. No number is sent in a packet or used as a credential. Compare it over an independent trusted channel. A missing exporter aborts the negotiated flow. A peer without the extension uses the legacy comparison.

The shorter manual check has fewer possible values than full fingerprints. Reject unexpected requests even if the name is familiar. For first contact, prefer a pairing invitation or an explicit pairing code. A compromised endpoint or an approved guest can see personal information on the shared screen. Use an isolated test desktop and only an authorized network. The listener can bind on multiple interfaces. Keep it off untrusted networks.

## One-time control code

On a sharing desktop the host can explicitly authorize control by displaying a six-digit code. Both the screen and input capabilities must remain available. The host rotates a random code every 60 seconds using a monotonic clock. All connections share a budget of five attempts across rotations. The whole invitation lasts up to five minutes. Closing or hiding it, locking the host or stopping the listener revokes the invitation. The host removes the code before sharing. Once admitted, a session uses normal media and input checks. The default mode requires fresh approval on reconnect.

Bonjour/DNS-SD advertises `_fommi-code._tcp.local.` on the existing TCP 49271 listener only while a code is open. Discovery supplies a candidate name and endpoint. No code or proof is published. An explicit address also works when multicast is unavailable, including across approved routed networks. Apple tries IPv4 first for nearby hosts and can retry the same service over IPv6 on a route failure. Only a supported private address and the expected port can proceed. For a manually selected Tailscale address, a failed relay route can fall back to the same address via the system network while the account binding is unchanged. A certificate or permission failure stops the request. The controller sends one code attempt to one selected computer. Fommi operates no public directory mapping short codes to IP addresses.

Apple and Windows share [PairCode](../PairCode/code.go) using [bytemare/opaque](https://github.com/bytemare/opaque) v0.18.0, the default [RFC 9807](https://www.rfc-editor.org/rfc/rfc9807.html) configuration and both validated TLS certificate fingerprints in role order. Registration is local to the host and ephemeral per attempt. Only the three OPAQUE messages cross the connection. The same TLS stream carries the grant and all media. A stale response, pin mismatch, wrong code or cancelled request cannot switch to manual approval on that connection. Both controllers resolve the address and pinned identity before starting a code exchange. A new address for a known computer keeps its local name and picture settings. Ambiguous matches or an address list with no space fail before consuming an attempt. Apple saves the peer after a valid grant and Windows saves a new pin or route after decoding a frame. The code is never a saved credential. Keep it private. The dependency has not been independently audited for this use.

## Long-term trust

From 0.0.39 a Mac host can also explicitly trust a controller during a numbered approval. The host holds that decision for the current connection until the controller requests a supported frame and the host has captured it. Before sending the first frame, the host saves the two authenticated identities using the same store as code pairing. Cancellation before confirmation, revocation and failed writes leave no new grant. Ordinary one-session approvals remain temporary. Each host grants access independently.

A controller explicitly choosing long-term trust adds an optional boolean `trust: true` to `codeStart`. The host echoes it in `codeReply`. A missing echo ends this attempt before the proof. After successful code verification the invitation closes and the host asks the owner whether to trust the requesting device and allow future control. Decline, expiry and failed storage prevent sharing. No control starts before local approval. The host stores both complete TLS fingerprints together in a separate local Keychain item on Mac or the user DPAPI vault on Windows. On Windows, the host waits for the approved controller to request its first valid picture on the same connection before committing trust. A controller that leaves during the prompt creates no record. A previous code, a QR pairing, an address or a saved outbound pin alone cannot create this authorization.

Starting with 0.0.16 a host offers `acceptsDeviceName` only in a long-term trust reply. After verifying that reply, the controller includes its local `deviceName` with the proof on the same TLS connection. The host presents it only after verifying the proof. This single-line label is limited to 96 UTF-8 bytes. It is self-reported, may be generic and is never stored as a credential. The prompt still requires local approval. Peers without this extension keep the fingerprint comparison UI. Saved fingerprint pairs and reconnect checks are unchanged.

When a saved host pin matches, the controller can send `trust: true` on `hello`. The host checks the actual pair of TLS identities against its own records and returns `trust: true` on `offer` only for an approved match. The controller still waits for the session grant. Absent support or a missing binding keeps ordinary comparison and approval. A changed pinned host stops the connection. Revoking a record ends that controller’s session. Stop sharing before leaving the computer unattended if you do not want any trusted connections. A failed revocation can leave the previous record on disk. Keep sharing off until revocation succeeds.

## Pairing invitations

QR pairing runs a separate, two-minute TLS listener on TCP 49272. Its QR code contains the computer name, type, up to four private or tailnet address literals, a full certificate digest, a random 32-byte single-use ticket and an expiry. Keep the code private. Mobile rejects URLs, DNS names, arbitrary ports and public addresses. The host must prove its identity before receiving the ticket. The socket only exchanges pair and paired messages. Closing the invitation stops the listener.

The controller saves the full pin and a record in **All devices** after confirmation. A rescan of the same identity prioritizes the verified route and preserves existing routes and preferences. Unverified records sharing an address stay distinct. Pairing grants no session, permission or history entry.

**Apple Account** exchanges the same live invitation through an app-specific [synchronizable Keychain item](https://developer.apple.com/documentation/security/ksecattrsynchronizable). Only choosing that method publishes a name, candidate addresses, certificate digest, ticket and expiry. A fresh random item identifier isolates overlapping invitations. The mobile controller checks for one unexpired invitation for up to two minutes. Multiple current invitations require a retry. The controller validates the TLS peer before sending the ticket. A local Keychain write alone proves neither sync nor pairing. Withdrawal is best effort when a Mac closes the window or consumes the ticket. A crash or delayed sync can leave expired data in Keychain. The original listener and deadline independently limit redemption. Private keys, saved pins, local nicknames and session grants never sync.

**USB cable** uses the Mac’s local usbmuxd transport. A Network.framework framer requests a device list and connects to the fixed Fommi port only for a single USB record. It excludes wireless transports. The controller opens a temporary TLS listener on IPv4 loopback port 49273 while the USB screen is open. The Mac sends a cable offer containing a name and up to four candidate routes, including a validated local Bonjour name when available. The controller must compare the displayed Mac fingerprint before confirming, since loopback alone cannot identify a Mac. The controller saves the verified TLS pin only after the Mac acknowledges. The channel never accepts remote input or pictures and gives no evidence of LAN reachability.

A Mac records whether it has accepted a mobile invitation. The first pairing or the first ten minutes after system startup can skip an extra Mac confirmation. Unknown upgrade history, unavailable boot time without first-pair evidence and older sessions require **Allow once**. The user must still start USB pairing on the Mac and confirm on the mobile device.

## Storage

Apple device identity and controller bindings use separate Keychain records. Apple preferences keep the existing versioned library of UUIDs, names, optional local nicknames, candidate addresses, roles, history and picture choices. Corrupt preference data is preserved and writes are disabled. Windows keeps the identity and saved computers in a current-user DPAPI-protected record with a single-writer lock and atomic replacement. It does not sync with Apple platforms. Session grants, live routes, decoded pixels, typed text, held input and frame measurements stay in memory.

## Wire protocol

TCP port 49271 carries one ordered TLS stream. Headers are UTF-8 JSON preceded by a four-byte unsigned big-endian byte length in 1…8192. A frame body contains 1…4194304 bytes. An audio body contains an even number of bytes in 2…3840. Decoders check JPEG, H.264 and HEVC dimensions against the approved setting before allocating the decoded image.

| Direction | Message | Effect |
| --- | --- | --- |
| Controller → host | availability | Checks one Fommi endpoint without creating an approval request. |
| Host → controller | availabilityReply | Reports whether the host can consider a control request and closes this connection. No grant or media. |
| Controller → host | hello | Starts an ordinary request after TLS and any known-pin check. |
| Controller → host | codeStart | Starts a code request with KE1 and optional video preference. |
| Host → controller | codeReply | Returns KE2 for the current invitation. |
| Controller → host | codeProof | Sends KE3. A valid proof consumes the same active invitation once. Each code message uses at most 1,024 bytes of proof data. |
| Host → controller | offer | Lists supported resolution and rate pairs. Ordinary requests open the comparison UI. |
| Host → controller | grant | Records one view or control decision. Each grant applies to this stream only. Trusted reconnects also require a new grant. |
| Controller → host | pull | Requests one picture with independent resolution and rate constraints. |
| Host → controller | frame | Reports the applied pair and sends one JPEG or a negotiated H.265 or H.264 sample. Only a valid decoded frame opens the canvas. |
| Host → controller | unsupported | Rolls back a pending change or fails an unsupported initial choice. |
| Controller → host | input | Sends a bounded pointer, wheel, USB keyboard usage, Unicode commit or release. |
| Controller → host | clipboard | Sends up to 4096 bytes of UTF-8 plain text on the approved control link after the first frame. |
| Host → controller | clipboardResult | Reports whether the host wrote the text locally. |
| Controller → host | clipboardRead | Requests plain text once with a fresh clipboardID after an offer with sharesClipboard and the first controlled frame. |
| Host → controller | clipboardReply | Echoes clipboardID with up to 4096 bytes of UTF-8 text. Missing text means the request failed. |
| Controller → host | audioRequest | Requests system sound after the first frame, only if the offer included `systemAudio: true`. |
| Host → controller | audio | Sends 48 kHz mono signed 16-bit little-endian PCM with the approved request’s audioID. |
| Controller → host | filesReady | Opts into file transfer after the first controlled frame and an offer with acceptsFiles. |
| Either | file | Exchanges one file offer, receiver credits, chunks or a terminal status for the selected transfer ID. |
| Either | audioStop | Declines, cancels or stops one audioID. Video continues. |
| Either | end | Ends the attempt without automatically reconnecting. |
| Host → controller | denied or captureFailed | Ends the scope and clears media. |

The optional video field in hello, codeStart and offer negotiates ordered delivery. Peers without this field use one outstanding JPEG pull. Current Apple peers can overlap two requests after decoding the first frame. The host captures one frame at a time and queues at most one pull. A settings change drains earlier requests and confirms the new pair with a single decoded frame. Scope changes clear any queued work.

Current Apple peers prefer hardware HEVC (H.265), then hardware H.264, then JPEG. The Mac prepares VideoToolbox alongside capture and uses JPEG during startup. A missing encoder falls back locally. A controller that loses its decoder drains earlier requests and lowers the codec limit on the next pull without changing consent or picture settings. A pull cannot increase that limit. Video frames carry bounded parameter sets in the header and four-byte length-prefixed NAL units in the body. The decoder requires a keyframe on format changes, refuses in-band parameter replacement and discards decoder state on JPEG or disconnect. Only a decoded frame advances the live session.

The jpeg-2 offer advertises the full catalog through a versioned field alongside five original pairs for old readers. This keeps the header below 8 KiB. Peers without the field use only advertised pairs. The base profile has 28 sizes and 17 caps from 10 through 165 fps. A Mac can also advertise supports480p for the 854 × 480 box. Older peers keep the base catalog. A frame that exceeds 4 MiB is retried at lower JPEG quality with the same dimensions. A frame still outside the limit fails closed. Current controllers turn an Auto rate into an explicit 60 fps request when the host advertises support. Hosts resolve legacy wildcard requests within the five original pairs when possible. The mobile controller adapts only Auto resolution to its viewport and sustained delivery rate. Explicit rate and size choices remain independent. Both engines fit the actual source without stretching or upscaling. The UI reports decoded dimensions and an observed rate over at least one second. Display mode remains unchanged.

## Controller options

An optional pull field requests text-field focus detection or window fitting. A Mac honors it only after a first picture, while the controller is on the canvas, and with an active control grant, screen and input checks and Accessibility trust. A frame can return an optional focus flag. Older and Windows peers ignore the additional fields. In the host process, window identities remain local to one control session. The field check uses roles and enabled state, excludes secure fields, and sends no text, titles or app names. Turning off options stops new requests. A pull already in flight can still complete.

Direct input uses the inverse of the local image transform. Trackpad gestures accumulate bounded relative deltas. The finger state machine gives each drag a single held button through finger handoffs. Cancellation, blur and scope changes release held input. Hardware pointer events use a separate UIKit path. A second display is presentation-only and never initiates another viewer. External display support, text-field detection and automatic window fitting start off.

## Media and input

One ScreenCaptureKit video stream belongs to one approved main-display scope and picture configuration. Its single-slot buffer drops superseded images. On quiet desktops the Mac requests a fresh still after 450 ms without a new frame. Blank, suspended or stopped capture invalidates the buffer. Permission, geometry and generation checks also run around capture and before sending. Windows uses GDI on the current interactive desktop and JPEG on the wire. HDR, virtual displays and multiple source displays have no advertised support.

File transfer requires control and opt-in from both peers. The sender selects one regular file up to 8 MiB. The receiver explicitly chooses a folder before requesting data in chunks of up to 4096 bytes. Saving rechecks permission and uses an exclusive rename to avoid overwriting an existing file. Cancellation, disconnection and 60 seconds without progress release the pending transfer.

System audio starts off. In Picture, a Mac, iPhone or iPad viewer can request audio even in view-only mode. The Mac pauses remote input while it waits for local approval in the guest banner. Each approval starts a separate ScreenCaptureKit stream for system sound, excluding Fommi and the microphone. Capture and pending writes each hold up to three packets. Playback holds up to 100 ms. Audio never renews the picture lease. Muting and disconnecting discard buffered samples. Trust and reconnects do not restore audio.

Mac hosts opt into receiving clipboard text per device. The offer advertises acceptsClipboard only when enabled. The host checks control permission again on every write and confines the pasteboard change to this Mac. The iOS sender can opt into foreground copy notifications. A brief app switch keeps only a change counter bound to the computer and its pin for up to 60 seconds. Backgrounding ends control as usual. On return to an authorized session with the same Mac, a changed counter can send the latest text. The manual Paste button is independent of automatic sending. Windows peers omit this feature.

Reading the Mac clipboard requires separate consent for the next session. The host rechecks consent and control scope on each request. Only an explicit action in the session keyboard requests a read. A matching reply can replace the controller’s unchanged local clipboard once while the keyboard is active. Fommi keeps no text history, never pastes automatically and suppresses automatic forwarding of the returned copy.

The Apple preview reuses the decoded CGImage. While visible it publishes at most once per 200 ms and expires after three seconds without current media. It owns no socket or capture source. Cancellations and new stream scopes discard old callbacks. A lost active session permits one fresh connection attempt with new consent. Queued input never crosses that boundary.

AppKit routes events only through the focused fitted view. iPhone and iPad use tap, drag, long press, two-finger scrolling, optional keyboard presses and explicit text commits. Windows uses a focusable picture window. Mac hosts use CGEvent and Windows hosts use SendInput in a normal user session. Release events are generated on local focus loss and independently at the host on shutdown or expiry. Shortcuts reserved by the OS can stay local. Use explicit text entry for input methods.

[Mac permissions](PERMISSIONS.md) · [Route and hardware tests](DEVICE-CHECKS.md) · [Platform gates](ROADMAP.md)
