# Architecture and decisions

## 001 · Native Mac shell

SwiftUI renders the five states. AppKit owns one retained NSWindow, one NSStatusItem and one transient NSPopover. We chose a popover for explicit show and close callbacks and a stable host while its content changes. The [native material APIs](https://developer.apple.com/documentation/swiftui/view/glasseffect(_:in:)) set the initial deployment target to macOS 26. SwiftPM and a small bundle script permit local builds without full Xcode.

## 002 · Shared state and persistence

`Workspace` is the main-actor command surface. `Library` encodes only roles, setup progress, defaults and device metadata under a versioned UserDefaults key. A damaged record disables writes. No grants, active sessions, network evidence, pixels or credentials are saved. Demo has its own workspace with no persistence provider. The normal workspace cannot start a simulated session.

`Session` couples an attempt UUID with a revocable sharing-scope UUID. A cancelled attempt, old scope or unconfirmed identity cannot publish a new frame. A successful initial frame is the history boundary. Navigation, popover visibility and host guests have separate lifetimes. Leaving input focus clears the local held-state model. No event taps or event injection are installed. The future host must independently release keys and buttons on expiry, including loss of transport.

`PictureState` separates requested constraints, pending operation ID, confirmed settings, effective configuration, capabilities and measurement. Old replies are ignored. Unsupported pairs and failed responses retain the last confirmed choice. `Viewport` maps only the fitted image rectangle. Demo renders local artwork at the selected dimensions and shares one CGImage between the main view and the visible popover. There is no periodic capture or secondary stream.

## 003 · Gates before real media

`MediaBuffer` models a three-second media-health evidence window. An explicit capture-health event can keep unchanged pixels valid. Network liveness alone cannot do so. Revocation, reconnect, scope rotation and disconnect clear pixels. With no media engine, expiry is tested using a controlled clock. Before attaching a live feed, schedule expiry on the UI, verify preview throttling while visible, stop subscriptions on close, and measure the proposed 5 fps ceiling. A stale frame must disappear even if no further event arrives.

P2 must select an established authenticated, encrypted transport after testing on two authorized Macs. Validate final peer identity, explicit pairing and session consent, even beyond a subnet router. Keep credentials in system secure storage. Evaluate ScreenCaptureKit, hardware encoding and a mature media stack with reproducible measurements before committing to a dependency. LAN, external Tailscale and routed LAN are candidates for one endpoint. The product does not own tailnet keys, routes, discovery across subnets or policy.

The first release target, single outgoing session and English plus Simplified Chinese localization are implementation defaults. See the [eight-path matrix](ROADMAP.md).
