# Delivery and acceptance

| Work item | Implementation status | Acceptance status |
| --- | --- | --- |
| [P0](https://github.com/terrytan95/fommi/issues/1) | Public repository, linked private project, references and build scripts | Existing baseline on main. |
| [P1](https://github.com/terrytan95/fommi/issues/2) | Mac library, session canvas, popover and setup | Native checks plus isolated Demo. OS-specific permission behavior remains manual. |
| [P2](https://github.com/terrytan95/fommi/issues/3) | Attended TLS, identity comparison, recording preflight, capture, input, JPEG and negotiated H.265 or H.264, picture limits and recovery | Loopback with generated images passed. Two authorized Macs and actual input remain required. |
| [Mobile](https://github.com/terrytan95/fommi/issues/7) | Universal SwiftUI app with a shared controller, full-screen fit and fill, gestures and keyboard | [Historical 0.3 simulator checks](https://github.com/terrytan95/fommi/actions/runs/52661040597) passed on both families. Each revision needs its own checks. Physical camera and input remain open. |
| [P3](https://github.com/terrytan95/fommi/issues/4) | Manual LAN and routed candidates, linked Tailscale directories, single-device Fommi checks, selected endpoints and route diagnostics | Actual paths, a routed host without Tailscale, iPhone and iPad remain unverified. |
| [P4](https://github.com/terrytan95/fommi/issues/5) | Native Windows controller and host, x64 and ARM64 packaging, release checks | [Historical Windows CI](https://github.com/terrytan95/fommi/actions/runs/52661040566), binary checks and Go–Swift protocol tests passed on the first 0.3 QR fix. Interactive desktop checks and all physical combinations remain open. |

## Physical matrix

Every cell needs two separate devices. For each applicable combination test LAN, an external Tailscale peer address and a LAN host behind an already approved subnet router. Record outcome independently for every path. Never use loopback, CI, a sample screen or local permission results as device acceptance.

| Controller → host | macOS | Windows |
| --- | --- | --- |
| iPhone | Unverified | Unverified |
| iPad | Unverified | Unverified |
| Mac | Unverified | Unverified |
| Windows | Unverified | Unverified |

Follow the [device test procedure](DEVICE-CHECKS.md) and the [release gates](RELEASE.md). No account, network policy, distribution signing or publishing changes are included.
