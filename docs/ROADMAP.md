# Delivery and acceptance

| Work item | Implementation status | Acceptance status |
| --- | --- | --- |
| [P0](https://github.com/terrytan95/fommi/issues/1) | Private repository, linked private project, references and build scripts | Existing baseline on main. |
| [P1](https://github.com/terrytan95/fommi/issues/2) | Mac library, session canvas, popover and setup | Native checks plus isolated Demo. OS-specific permission behavior remains manual. |
| [P2](https://github.com/terrytan95/fommi/issues/3) | Attended TLS, identity comparison, recording preflight, capture, input, JPEG, negotiated caps and recovery | Loopback with generated images passed. Two authorized Macs and actual input remain required. |
| [Mobile](https://github.com/terrytan95/fommi/issues/7) | Universal SwiftUI app with a shared controller, gestures and keyboard | Previous UI revision passed simulator CI. The current controller requires a new Xcode run. |
| [P3](https://github.com/terrytan95/fommi/issues/4) | Manual LAN, external Tailscale and routed candidates, selected endpoint display and route diagnostics | Actual paths, a routed host without Tailscale, iPhone and iPad remain unverified. |
| [P4](https://github.com/terrytan95/fommi/issues/5) | Native Windows controller and host, x64 and ARM64 packaging, release checks | Windows executable inspection and Go–Swift protocol tests passed. Windows desktop execution and all physical combinations remain open. |

## Physical matrix

Every cell needs two separate devices. For each applicable combination test LAN, an external Tailscale peer address and a LAN host behind an already approved subnet router. Record outcome independently for every path. Never use loopback, CI, a sample screen or local permission results as device acceptance.

| Controller → host | macOS | Windows |
| --- | --- | --- |
| iPhone | Unverified | Unverified |
| iPad | Unverified | Unverified |
| Mac | Unverified | Unverified |
| Windows | Unverified | Unverified |

Follow the [device test procedure](DEVICE-CHECKS.md) and the [release gates](RELEASE.md). No account, network policy, distribution signing or publishing changes are included.
