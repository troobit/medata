# Console lines on iOS 27: system noise and lines that point at the app

Read with an Xcode run on the phone. The framework that writes each line was found in the iOS 27.3 simulator runtime (method at the end).

## Written by Apple's frameworks whatever the app does

| Line | Framework | Seen when |
| --- | --- | --- |
| `cannot add handler to 0 from 0 - dropping` | QuartzCore | Any SwiftUI app on iOS 27; a bare `NavigationStack` prints it (Apple Developer Forums thread 857415) |
| `Conversion error! {{0, 572}, {402, 302}} was converted to {…}` | TextInputUI | The keyboard appearing or going away over a number field |
| `Unable to simultaneously satisfy constraints` naming `TUIKeyplane` or `TUIPredictionViewCell` | TextInputUI | The keyboard's own key plane and prediction bar |
| `… may only be set for UIKBDynamicRenderFactory, changes not saved` | The keyboard | Each keyboard appearance |
| `Client not entitled` (`RBSServiceErrorDomain`), `elapsedCPUTimeForFrontBoard couldn't generate a task port` | RunningBoard | Runs under the debugger |
| `[ERROR] Took 1.47s to get the token` | CloudDocs | iCloud Drive work in the system, not Medata's |

## Lines that point at Medata's code

| Line | Framework | What it means here |
| --- | --- | --- |
| `Rendering a window (…, UIWindow) requires it to be in a foreground scene.` (also `Snapshotting a window …`) | UIKitCore | Something drew while the scene was not in the foreground. Seen when the small widget opened Capture; the capture page had started its camera without waiting for the scene to be active, which [estimation 1.9](../../specs/estimation/requirements.md#1.9) rules out |
| `[Scene:<id>] delegate not invoked, but no scene captured` | `_AppIntents_UIKit` | A foreground App Intent was not handed to a scene; the launcher intents are scene-directed ([platform design](../../specs/platform/design.md), Launchers) |
| `Throwing unknown NSError The operation was cancelled.` | AppIntents | The same intent run ended without completing |
| `-[UIApplication statusBarOrientation] API has been deprecated and is a no-op on 27.0 and later.` (also `isStatusBarHidden`) | UIKitCore | Some code in the process called a removed API. Medata's sources do not; a symbolic breakpoint on the selector gives the caller. SceneKit's `ARSCNView`, deprecated from iOS 26, was in the process when it was seen |
| `event=dose_read ms=7807` | Medata (`dosing`) | 26 times the 300 ms that dosing 6.6 allows; seen once, between two keyboard lines, on variant 1 of the estimation build, while other builds were running, which may be the whole cause. One reading is not a pattern: look into it only if it comes up again with nothing else running |

## Finding the framework behind a line

The simulator runtime holds every system framework in one dyld shared cache, with a text map of each library's address ranges:

- `xcrun simctl runtime list -j` gives the runtime bundle; the cache is `Contents/Resources/RuntimeRoot/System/Library/Caches/com.apple.dyld/dyld_sim_shared_cache_arm64` (and `.01`), with `dyld_sim_shared_cache_arm64.map`.
- Search the cache files for a fixed part of the message (format specifiers such as `%@` stand in for values). Turn the file offset into an address with the cache header's mapping table (at offset `0x10`: mapping offset and count; each mapping is address, size, file offset as three 64-bit values and two 32-bit protections), then find the library whose `__TEXT` range in the map holds the address.
- The strings around a message in the same library give its context: `_AppIntents_UIKit` holds `AppIntentSceneDelegate`, `UISceneAppIntent` and `applying blur to nonconforming delegate` beside the scene message.
- Web searches for new iOS 27 messages found nothing; the cache did.
