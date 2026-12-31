# Development build and release gates

Fommi is an internal development build. The display version is defined in [Version.xcconfig](../Version.xcconfig). Advance only the third number for each new version. For example, running `./scripts/version.sh bump` once at 0.0.10 produces 0.0.11. Rebuilding the same version leaves it unchanged. Apple build numbers, invitation formats and network protocol identifiers are independent.

Both Apple targets use the same display version. Windows embeds matching product and file version text in the executable. The numeric Windows resource uses a trailing zero. Packaging does not publish or install an app.

- macOS defaults to ad hoc signing and a local app bundle. Use [development provisioning](MOBILE.md#apple-account) to test account pairing. Use `./scripts/build-mac.sh --optimized` to omit local source paths and debugging information from a review artifact. Keep the exact build path stable while testing grants. Distribution requires a separate signing identity, hardened-runtime and entitlement review, notarization and installation checks.
- iPhone and iPad require a full Xcode build and team provisioning for real devices. Test multitasking, background privacy, local network prompts, device-local Keychain storage and both orientations. TestFlight and store distribution need separate approval.
- Windows packaging creates x64 and ARM64 GUI executables with an asInvoker manifest. Sign and timestamp using a separately approved Authenticode workflow before distribution. Test a standard account, a locked desktop, mixed DPI, multi-monitor changes, protected windows and upgrade behavior on Windows.
- Review the app privacy manifest, required-reason API usage and all transitive dependency notices before submission. Verify there is no collection of screen contents, input or credentials by an operator service. Frame data goes to the chosen peer and is necessarily visible there.
- Require independent review of certificate handling, paired-record lifecycle, consent UX, capture scope, input release and parser bounds. Complete the [physical matrix](ROADMAP.md), including external Tailscale and the host without a Tailscale client. Check actual build-specific CI. A passing loopback test is only one gate.

## Updates and rollback

On Mac, open **Settings → Tools → Updates and compatibility**. On Windows, choose **Updates** while idle. **Version on GitHub** opens the private repository in your browser. Paste the line from `Version.xcconfig` or enter another device’s version. Fommi compares the numbers locally. A newer version on main does not establish that a package exists or that a peer is compatible.

For an update, obtain an approved build for your platform from the project owner. Stop sharing, end outgoing sessions and quit before switching builds. Reopen Fommi, check the installed version and review permissions before reconnecting.

There is no automatic updater, installer, service, firewall change or database conversion. Apple library v1 writes Auto for unsupported legacy sizes and rates, plus optional precise preference fields. Re-saving in an older version can remove nicknames and extended selections. Recheck preferences after downgrading. Never overwrite unreadable records. Preserve system credentials. A downgrade may remove the ability to connect even when preferences remain readable.

Stop new requests, end guests and outgoing sessions, then quit. Run the approved previous artifact from a separate stable location. Recheck OS permissions and pairing prompts. On Windows keep the protected data file under the same user account. This is the first Windows build, so the fallback is to stop it. Do not remove private data, certificates or application permissions as part of a binary rollback.
