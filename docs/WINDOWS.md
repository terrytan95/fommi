# Windows host and controller

Use a standard user session on a dedicated Windows 11 test computer. The x64 and ARM64 executables share a Win32 user interface and the same Go session engine. Keep the app visible. No service, driver, startup entry, firewall rule or elevated execution is installed.

## Build

Use Go 1.27.5 or newer. For an offline build with Go 1.26, use 1.26.12 or a later 1.26 patch and set `GOTOOLCHAIN=local` to prevent an automatic toolchain download. From Git Bash at the repository root run the following.

```sh
./scripts/build-windows.sh
```

The build verifies modules, generates the cursor icon and an asInvoker manifest in a private staging directory, compiles both targets and checks the PE machine, subsystem, icon and execution level. Keep `ThirdPartyNotices.txt` with the executables. Match `Fommi-amd64.exe` to x64 and `Fommi-arm64.exe` to ARM64. These are unsigned development files. Do not disable OS protections to run them.

## Use

- **Pairing code** defaults to one session. Choose **Long-term trust** to request future control after the owner approves on the host. Version 0.0.16 shows the controller name when both peers support it. With a 0.0.15 peer, the prompt asks you to compare fingerprints. Use **Trusted devices** to revoke one or all controllers. Choose a nearby host or enter an address, type its six digits and choose **Pair and control**. To host, enable **Allow requests** and then choose **Pairing code → Show code and allow control**. Keep the private window open until connected. Anyone who knows the current code and can reach the computer can take control once. Code invitations last up to five minutes, rotate every minute and allow five attempts total.
- **Pair mobile** shows a two-minute code in the idle canvas. It uses TCP 49272 independently of screen capture. Close the code or minimize the window to cancel the invitation. Restoring the window leaves the code closed. Scan in Fommi on iPhone or iPad.
- **Language** switches between the Windows display language, English, 简体中文 and 繁體中文. It uses the protected local preference file. A failed save restores the previous choice.
- **Nickname** is local and optional. **Open at sign-in** registers this executable under the current user’s Run key. Check Windows Startup Apps if the OS blocks it. No service or automatic sign-in is installed.
- Window backgrounds and the running icon follow Windows app appearance. System high contrast takes priority. Stock controls and dialogs retain system rendering.

- To control a computer, select **New computer**, enter a name and one to eight comma-separated addresses and use **Connect**. Known endpoints retain a saved certificate fingerprint. **Unpair** requires local confirmation and keeps the address and preferences.
- Choose a resolution bound and a rate independently. Automatic selection prefers 1080p up to 30 fps. The actual decoded dimensions and measured rate appear after media arrives. Save a picture choice explicitly to keep it.
- For ordinary connections, verify both fingerprint rows and wait for host approval. Click within the image to focus it. Esc releases input. Use **Send text** for committed characters. Local modifiers, browser shortcuts and IME behavior require hardware validation.
- To share the primary display, choose **Allow requests** and confirm. Review the pending request, check both rows on both devices and choose control, viewing or cancellation. The initial choice is cancellation. Disable new requests without ending the current guest. **End session** closes the current session and keeps any saved trust. In **Trusted devices**, check the controller fingerprint before you revoke trust. Closing the main window ends the application after confirmation if needed.
- The current-user DPAPI record lives under `%LOCALAPPDATA%\Fommi`. A lock prevents concurrent writers. Corrupt records block startup. No silent replacement or plaintext fallback is provided.

## Tailscale

Choose **Tailscale** above the canvas. Use the installed Windows client in Program Files or link the [read-only directory](../README.md#tailscale). Select a row and check its Fommi status. Save any open computer edits before requesting a session. The check uses its own short-lived identity. A connection request must match the checked host and any existing pin. Closing the directory cancels pending work.

## Verify on Windows

Run on an isolated test desktop with Go installed. The optional window check opens the app briefly. The vault test uses a temporary local data directory and DPAPI. The tests never inject events into other apps or capture the desktop.

```powershell
Set-Location Windows
go mod verify
go vet ./...
$env:FOMMI_TEST_WINDOW = "1"
go test -count=1 -timeout=60s -v ./...
```

The Win32 capture and input adapters use GDI and SendInput on the active standard desktop. Lock, suspension, disconnect, shape changes and unsupported desktop access end the session. UAC prompts, protected content and higher-integrity apps are outside the supported scope. See [device checks](DEVICE-CHECKS.md) for the separate physical tests.
