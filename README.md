# Fommi

Fommi starts with a native macOS interface for a remote desktop client. This baseline builds a window only. It cannot connect, capture, share or send input.

## Run the macOS scaffold

Use macOS 26 or later and Swift 6.2 or later with the macOS 26 SDK or newer. Open `Package.swift` in Xcode or run these commands with Command Line Tools.

```sh
./scripts/build-mac.sh
open .build/app/Fommi.app
```

The ad hoc build stays under `.build`. It does not install or replace an app in Applications.

[Selected designs](docs/design/selected/selected_manifest.json) · [Delivery stages](docs/ROADMAP.md) · [Issues](https://github.com/terrytan95/fommi/issues)
