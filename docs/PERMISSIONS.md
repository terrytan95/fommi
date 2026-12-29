# Permission checks on Mac

The controller-only path requests no local capture or input authorization. On the host path, the app checks Core Graphics preflight results on entry, explicit recheck and app activation. It never edits TCC, clicks approval dialogs or equates opening Settings with an authorization.

| Capability | Evidence and limits |
| --- | --- |
| Screen | CGPreflightScreenCaptureAccess. A positive result means the preflight passed. It says nothing about a selected display, window, active stream or remote access. |
| Remote input | CGPreflightPostEventAccess. A positive result does not establish authorization for every target app. Listening to input is separate. |
| Discovery and monitoring | Neither runs. No local network scan, input tap, microphone, camera or Full Disk Access request. |

The UI can distinguish unchecked, waiting, checking, preflight passed, denied, limited, ask every time, restricted and unverifiable. These preflight APIs do not expose every reason. A negative result stays unverifiable. The app does not infer a denial or administrative policy.

Follow **System Settings → Privacy & Security**. Screen recording and input are independent. For input the guide distinguishes macOS 26 Accessibility, early macOS 27 Device Control and Data Access, and System & App Protection Override on 27.3 and later. Consult [Apple’s updated permission guidance](https://support.apple.com/en-us/149699), [the original announcement](https://developer.apple.com/news/?id=oqng0zjk) and [screen recording controls](https://support.apple.com/guide/mac-help/control-access-screen-system-audio-recording-mchld6aa7d23/mac). The guide offers manual instructions when a deep link fails. Actual input injection and per-app scope need target-specific tests.

**Show Fommi in Finder** resolves the running bundle and checks its identifier, filename and executable. Use the matching file and the system list or picker. No target pane has a verified drop workflow, so the illustration is not a draggable image and no unverified drop target is advertised. Only enable direct dragging of a genuine app file URL after a specific pane and OS version pass acceptance. If the app is absent from a system list, P1 does not request broad access to populate that list.

A future [content picker](https://developer.apple.com/documentation/screencapturekit/sccontentsharingpicker) needs separate cancellation, selection scope, invalidation and revocation paths. Keep new admissions off unless all host requirements are verified. Stopping new admissions must preserve any current guests until explicitly stopped.
