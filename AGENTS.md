# Fommi

- Keep the normal launch empty until the user adds a computer. Keep Demo data in memory and label every Demo surface.
- Never infer trust, connectivity, permission scope or live media from an address, a toggle, a screenshot or a previous session.
- Keep shared state independent of window visibility. Keep inbound and outbound lifetimes separate.
- Use SwiftUI, platform services and Swift concurrency. Keep translations in English and Simplified Chinese in sync.
- Run `./scripts/build-mac.sh` for app changes and the relevant model tests when present. Verify UI changes in native windows. Record untested hardware paths.
- Keep private desktop frames, credentials, generated outputs and personal paths out of git. Never grant system permissions on someone's behalf.
- Use a branch and draft PR after the initial scaffold. Merging, signing for distribution and publishing require separate approval.
