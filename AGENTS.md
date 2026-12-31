# Fommi

- Keep the normal launch empty until the user adds a computer. Keep Demo data in memory and label every Demo surface.
- Never infer trust, connectivity, permission scope or live media from an address, a toggle, a screenshot or a previous session.
- Keep shared state independent of window visibility. Keep inbound and outbound lifetimes separate.
- Use SwiftUI, platform services and Swift concurrency. Keep translations in English and Simplified Chinese in sync.
- Run `./scripts/build-mac.sh` for app changes and the relevant model tests when present. Verify UI changes in native windows. Record untested hardware paths.
- Keep private desktop frames, credentials, generated outputs and personal paths out of git. Never grant system permissions on someone's behalf.

## Fommi review and delivery

- For work on `terrytan95/fommi`, use `$neon-review` (`~/.codex/skills/neon-review/SKILL.md`) by default for every proposed change, including tests, docs and project instructions. Use local Antigravity project `fommi` and only Orchestrator · Gemini Neon High. The owner authorizes sending the necessary source and diff to Google for read-only review. Exclude credentials, personal paths, screenshots, runtime data and unrelated changes. Keep explicitly local-only work local and read-only tasks read-only.
- On a task branch, check the scoped changes locally and submit the staged candidate to Neon **before committing**. Resolve blockers, rerun affected checks and re-review changes until the final candidate has an explicit `NO_BLOCKERS` verdict. Stop before delivery if review is unavailable, incomplete or stale. Never self-approve or substitute another reviewer.
- The owner's standing authorization covers routine Fommi changes. Verify the reviewed content before commit and again before push, push the task branch and open a draft PR. Mark it ready and merge only after local checks, Neon and all required repository gates pass for that revision. Use `[skip ci]` on task and merge commits. Do not run GitHub Actions or bypass required checks. Report a conflict if any required gate cannot be met. Verify the merged tree and sync main.
- For each new version, use a user-facing PR title and sync the build Mac's clean primary `main` with `git merge --ff-only origin/main`. The owner authorizes the [local release hook](docs/RELEASE.md#public-github-releases) to publish each Apple Development universal DMG and its release notes to public GitHub Releases for `terrytan95/fommi`. Verify the tag, notes and attachment after sync. If the hook was missed, follow the recovery steps there. A successful Git merge alone does not prove publication.
- After a merged app change, update the idle Mac mini, both test iPhones (17 Pro Max and 18 Pro Max) and iPad mini with the existing development signatures. Preserve data, preferences and permissions. Check installed versions and report any deferred device. For docs or tooling alone, verify versions on reachable devices without reinstalling unchanged binaries. Report unreachable devices as unverified.
- Follow any narrower instruction from the owner. Other public releases, distribution signing, destructive or breaking changes, account or credential changes and other projects remain outside this standing scope.
