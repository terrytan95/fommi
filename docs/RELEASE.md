# Development build and release gates

Fommi is an internal development build. The display version is defined in [Version.xcconfig](../Version.xcconfig). Advance only the third number for each new version. For example, running `./scripts/version.sh bump` once at 0.0.10 produces 0.0.11. Rebuilding the same version leaves it unchanged. Apple build numbers, invitation formats and network protocol identifiers are independent.

Both Apple targets use the same display version. Windows embeds matching product and file version text in the executable. The numeric Windows resource uses a trailing zero. Packaging does not publish or install an app.

- macOS defaults to ad hoc signing and a local app bundle. Use [development provisioning](MOBILE.md#apple-account) to test account pairing. Use `./scripts/build-mac.sh --optimized` to omit local source paths and debugging information from a review artifact. Keep the exact build path stable while testing grants. Distribution requires a separate signing identity, hardened-runtime and entitlement review, notarization and installation checks.
- iPhone and iPad require a full Xcode build and team provisioning for real devices. Test multitasking, background privacy, local network prompts, device-local Keychain storage and both orientations. TestFlight and store distribution need separate approval.
- Windows packaging creates x64 and ARM64 GUI executables with an asInvoker manifest. Sign and timestamp using a separately approved Authenticode workflow before distribution. Test a standard account, a locked desktop, mixed DPI, multi-monitor changes, protected windows and upgrade behavior on Windows.
- Review the app privacy manifest, required-reason API usage and all transitive dependency notices before submission. Verify there is no collection of screen contents, input or credentials by an operator service. Frame data goes to the chosen peer and is necessarily visible there.
- Require independent review of certificate handling, paired-record lifecycle, consent UX, capture scope, input release and parser bounds. Complete the [physical matrix](ROADMAP.md), including external Tailscale and the host without a Tailscale client. Check actual build-specific CI. A passing loopback test is only one gate.

## Private GitHub releases

The build Mac runs a local Git `post-merge` hook when a reviewed version bump reaches the primary `main` checkout. The hook checks the private repository, merged owner PR and matching tree. It builds the exact commit for Apple silicon and Intel, signs with the existing Apple Development identity, checks the mounted installer and creates a draft with GitHub-generated changes. It compares the downloaded DMG with the local file before publishing and verifies the resulting tag. These internal builds are not notarized. The process does not use GitHub Actions.

On the build Mac, install the reviewed `scripts/release_mac.py` as an executable copy at `git rev-parse --git-path hooks/post-merge`. Put the existing installer artwork at `fommi-installer-sky.png` inside the common Git directory. Preserve any existing hooks. Refresh the installed copy after reviewing changes to the script. Use the same full Xcode environment as normal delivery, with GitHub CLI, Go and uv available.

The trigger is a local merge or fast-forward. A GitHub-only merge stays pending until local sync. A version-neutral merge skips packaging. Check [Releases](https://github.com/terrytan95/fommi/releases) after sync because Git does not roll back a merge when a post-merge hook fails. To retry the latest version bump on clean, verified `main`, run `python3 -B scripts/release_mac.py 0`. Existing tags are preserved. For an interrupted draft, verify its target, notes and downloaded attachment against a trusted build before publishing. Never replace a published package.

## Updates and rollback

On Mac, open **Settings → Software Update** to check the latest stable private release. While running outside Demo, Fommi checks on launch and every two hours, even with the window closed. Install GitHub CLI and sign in with repository access, or open GitHub Releases in your browser. Automatic updates opt in to background downloads. Installation requires clicking **Install and restart** after ending sessions and stopping sharing. Fommi checks the installer digest and the app’s signing requirement before swapping bundles. Use the approved DMG manually if the current location is read-only or the signature differs.

For a local comparison on Mac, open **Settings → Tools → Updates and compatibility**. On Windows, choose **Updates** while idle. **Version on GitHub** opens the private repository in your browser. Paste the line from `Version.xcconfig` or enter another device’s version. Fommi compares the numbers locally. A newer version on main does not establish that a package exists or that a peer is compatible.

For an update, obtain an approved build for your platform from the project owner. Stop sharing, end outgoing sessions and quit before switching builds. Reopen Fommi, check the installed version and review permissions before reconnecting.

Updating does not install a service, change the firewall or convert the database. Apple library v1 writes Auto for unsupported legacy sizes and rates, plus optional precise preference fields. Re-saving in an older version can remove nicknames and extended selections. Recheck preferences after downgrading. Never overwrite unreadable records. Preserve system credentials. A downgrade may remove the ability to connect even when preferences remain readable.

Stop new requests, end guests and outgoing sessions, then quit. Run the approved previous artifact from a separate stable location. Recheck OS permissions and pairing prompts. On Windows keep the protected data file under the same user account. This is the first Windows build, so the fallback is to stop it. Do not remove private data, certificates or application permissions as part of a binary rollback.
