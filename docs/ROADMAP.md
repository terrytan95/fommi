# Delivery stages

| Stage | Deliverable | Evidence required |
| --- | --- | --- |
| [P0](https://github.com/terrytan95/fommi/issues/1) | Private repository, linked private board, selected references and a buildable package | Check visibility and links separately. Build an app on a Mac. |
| [P1](https://github.com/terrytan95/fommi/issues/2) | Mac library, session canvas, quick list, peek and setup | Inspect five native surfaces. Verify the local state and label fixtures. |
| [P2](https://github.com/terrytan95/fommi/issues/3) | Pair two authorized Macs and stream over LAN | Test identity, capture, decode, input release on both ends, recovery, negotiated resolution and measured FPS. |
| [P3](https://github.com/terrytan95/fommi/issues/4) | External Tailscale, subnet routers and mobile control | Test real phones and tablets over all paths, including a host without a Tailscale client. Mobile UI can start after P1. |
| [P4](https://github.com/terrytan95/fommi/issues/5) | Windows controller and host, compatibility and release preparation | Test every combination, document remaining gaps and review signing separately. |

## Network and platform scope

One device can have LAN, direct Tailscale and routed LAN addresses. Use the existing [Tailscale subnet router](https://tailscale.com/kb/1019/subnets). Route approval, grants and login belong to Tailscale. Do not assume multicast discovery crosses subnets. Use explicit addresses where needed. Verify the final host, its permission to run the host component and encrypted transport to that host on every path. No custom gateway, tailnet keys or policy changes.

| Controller → host | macOS | Windows |
| --- | --- | --- |
| iPhone | Unverified | Unverified |
| iPad | Unverified | Unverified |
| Mac | Unverified | Unverified |
| Windows | Unverified | Unverified |

No entry is complete until tested between separate devices. A preview, a loopback and a local permission check each answer a different question.
