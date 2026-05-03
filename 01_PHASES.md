# 01_PHASES.md

Eight phases. Each has a **Definition of Done (DoD)**. Do not advance until DoD is verified.

When a phase says "verified by `command`", you must run the command and capture output. If the command does not exist yet, your first task in that phase is to create it.

---

## Phase 0 — Environment & scaffolding

**Goal:** A repo that builds an empty app and an empty driver bundle, both signed.

**Tasks:**
- 0.1 Create the repo structure from `AGENT_SPEC.md` "Repo layout".
- 0.2 Write `Scripts/agent_check_env.sh` that prints versions of every required tool and exits non-zero if any is missing.
- 0.3 Write `project.yml` for `xcodegen`. Two targets: `Chorus` (macOS app, SwiftUI lifecycle, MenuBarExtra) and `ChorusAudioDriver` (Bundle, C++17, no LSUIElement). Universal binary, deployment target macOS 14.0.
- 0.4 Generate `Chorus.xcodeproj` via `xcodegen generate`.
- 0.5 Write `Scripts/build.sh` that builds both targets via `xcodebuild` and signs each.
- 0.6 Add an empty `App.swift` with `@main` and a `MenuBarExtra { Text("Chorus") }`. Add a stub `Plugin.cpp` exporting `ChorusAudioDriverFactory` returning `nullptr`.
- 0.7 Wire the placeholder factory UUID via `uuidgen` (do this once and commit). Update `ChorusAudioDriver/Info.plist`.
- 0.8 Write `.gitignore` (build/, DerivedData/, xcuserdata/, .DS_Store).
- 0.9 Conventional commits enabled. First commit: `chore: scaffold repo`.

**DoD:**
- `Scripts/agent_check_env.sh` exits 0.
- `Scripts/build.sh` produces `build/Chorus.app` and `build/ChorusAudio.driver`, both code-signed (verify with `codesign -dvv build/Chorus.app` and `codesign -dvv build/ChorusAudio.driver`).
- `xcrun stapler validate build/Chorus.app` passes (or "not stapled" — that's fine pre-notarization).
- App launches and shows a menu bar icon (manually verified by user; if you cannot launch GUI apps, ask the user to verify).
- No warnings in the build log.

---

## Phase 1 — Driver shell

**Goal:** Driver loads into `coreaudiod`. A virtual device named "Chorus" appears in System Settings → Sound. It produces silence; nothing else works yet.

**Tasks:**
- 1.1 Implement `Plugin.cpp` with the full `AudioServerPlugInDriverInterface` vtable. Most methods are stubs that return `noErr` or `kAudioHardwareUnsupportedOperationError` — see `02_TASK_DETAILS.md §VTABLE`.
- 1.2 Implement `VirtualDevice` with the property registry only (no audio yet). Properties to publish: `BaseClass`, `Class`, `Owner`, `Name`, `Manufacturer`, `DeviceUID`, `ModelUID`, `TransportType`, `DeviceIsAlive`, `DeviceIsRunning`, `IsHidden`, `Latency`, `SafetyOffset`, `ZeroTimeStampPeriod`, `Streams`, `NominalSampleRate`, `AvailableNominalSampleRates`. Pin sample rate to 48 kHz, channels to 2.
- 1.3 Implement `Scripts/install.sh` (sudo cp to `/Library/Audio/Plug-Ins/HAL/`, `launchctl kickstart -kp system/com.apple.audio.coreaudiod`).
- 1.4 Write `Scripts/agent_smoke_test.sh` that runs install, then `system_profiler SPAudioDataType` and greps for "Chorus", and finally `Scripts/uninstall.sh`.
- 1.5 Write `Scripts/uninstall.sh` (sudo rm + kickstart).

**DoD:**
- `Scripts/agent_smoke_test.sh` exits 0.
- After install, "Chorus" is selectable in System Settings → Sound → Output (manual; ask user to confirm if you can't observe).
- Selecting "Chorus" as default output and playing audio results in **silence** (expected — no IOProc yet).
- No `coreaudiod` crashes (`log show --predicate 'process == "coreaudiod"' --last 5m` shows no faults).
- Driver passes `Scripts/uninstall.sh` cleanly (device disappears).

**[BLOCKING] common Phase 1 failure:** "Chorus" doesn't appear after install. See `03_FAILURE_MODES.md §FM-001`.

---

## Phase 2 — Single-target audio passthrough

**Goal:** With "Chorus" selected as system output, a hard-coded single target (built-in speakers) plays audio. No app UI yet — the target list is hardcoded in the driver for this phase.

**Tasks:**
- 2.1 Implement `RingBuffer.h` (lock-free SPSC). See `02_TASK_DETAILS.md §RING_BUFFER`.
- 2.2 Implement `OutputTarget`. `open()` resolves the device by UID, queries its rate, sets up an `AudioConverter` and an `AudioDeviceIOProc`. `close()` is the inverse.
- 2.3 Implement `VirtualDevice::doWriteMix`. Single fixed target for now: built-in speakers (find by `kAudioHardwareTransportTypeBuiltIn`). Push frames to its ring.
- 2.4 Implement the IOProc trampoline that drains the ring through the converter and writes to the device.
- 2.5 Add `kAudioServerPlugInIOOperationWriteMix` to `Plugin_WillDoIOOperation`.
- 2.6 Add unit tests in `Tests/DriverTests/` for `RingBuffer`: roundtrip, wraparound, underrun zero-fill, full-buffer write rejection.

**DoD:**
- Unit tests pass: `xcodebuild test -scheme DriverTests`.
- Manual: with "Chorus" as default, playing music produces audible sound on built-in speakers.
- No glitches over a 60-second test (manual; user confirms).
- `Scripts/agent_audio_probe.swift` writes a 1 kHz sine for 5s through Chorus and verifies the IOProc was invoked at least 100 times (instrumentation: log a counter, then grep `log show`).

---

## Phase 3 — Multi-target with per-device gain

**Goal:** Driver fans out to N hardcoded targets with per-target gain. Resampling works across mismatched rates. Drift compensation kicks in.

**Tasks:**
- 3.1 Lift the single-target restriction. `VirtualDevice` holds a `std::vector<std::shared_ptr<OutputTarget>>` swapped via `std::atomic<std::shared_ptr<TargetSet>>`.
- 3.2 Implement `DriftCompensator.h` (PI controller, ±50 ppm clamp). See `02_TASK_DETAILS.md §DRIFT`.
- 3.3 Wire drift comp into `OutputTarget::runIO`: every cycle, update the controller with current ring fill, get the rate ratio, apply via `AudioConverterSetProperty(kAudioConverterSampleRate)`. **NOTE:** This call is RT-suspect; profile it. If it allocates, move to a deferred-update model. See `02_TASK_DETAILS.md §RT_SAFETY`.
- 3.4 Hardcode two targets (built-in + AirPods if present, else built-in twice — accept the redundancy for testing). Each with a different gain (1.0 and 0.5).
- 3.5 Unit tests for `DriftCompensator`: zero error → ratio 1.0; sustained positive error → ratio < 1.0 within bounds; integral wind-up clamped; reset clears state.

**DoD:**
- Drift comp tests pass.
- Manual: gains audibly differ between the two targets.
- Manual: 5-minute playback through built-in + AirPods stays in sync (no audible echo). User confirms.
- IOProc CPU usage on M1 is < 5% per target (verify via `top -pid $(pgrep coreaudiod)` during playback).

---

## Phase 4 — App ↔ driver protocol

**Goal:** The app can configure the driver's target list at runtime via custom Core Audio properties.

**Tasks:**
- 4.1 Define `Shared/DriverProtocol.h` with the four custom property selectors: `kChorusPropertyOutputTargets` ('lbtg'), `kChorusPropertyMasterVolume` ('lbmv'), `kChorusPropertyMuteAll` ('lbmu'), `kChorusPropertyTargetStats` ('lbst'), `kChorusPropertyTopologyVersion` ('lbtv').
- 4.2 Driver: implement `hasProperty`, `isPropertySettable`, `getPropertyDataSize`, `getPropertyData`, `setPropertyData` for all five.
- 4.3 Driver: `applyTargetsFromCFArray` parses the CFArray and atomically swaps the `TargetSet`. Reuses existing `OutputTarget` objects when UIDs match (preserves state across reconfigurations — avoids audible glitch on no-op routing changes).
- 4.4 App: implement `DriverBridge.swift` — locate driver by UID, get/set custom properties.
- 4.5 Remove all hardcoded targets from the driver. Default state is empty target list.
- 4.6 Integration test in `Tests/AppTests/`: install driver, write a target list via property, read it back, verify roundtrip.

**DoD:**
- Integration test passes.
- Manual: from a Swift REPL or test harness, the user can write a target list and hear audio fan out.
- Driver bumps `kChorusPropertyTopologyVersion` on every routing change; app receives the property-listener callback.

---

## Phase 5 — App device discovery & basic UI

**Goal:** The app enumerates output devices, identifies AirPods, presents a menu bar UI with toggle + per-device gain slider + master volume.

**Tasks:**
- 5.1 Implement `DeviceMonitor.swift`: enumerate via `kAudioHardwarePropertyDevices`, build `[AudioDevice]`. Listener for hot-plug. Sleep/wake observers (NSWorkspace).
- 5.2 Implement `AudioDevice` model with transport-based AirPods detection.
- 5.3 Implement `Session` and `SessionController`. Reconcile loop pushes targets to driver on every change.
- 5.4 Implement `MenuContent.swift` and `DeviceRow.swift`.
- 5.5 On session start: save current default output, switch system to Chorus virtual device. On stop: restore.
- 5.6 Unit tests for `Session.chooseClock`: prefers wired over BT; handles all-BT case; handles empty case.

**DoD:**
- All unit tests pass.
- Manual: user can open the menu bar, toggle two devices on, hear audio on both, adjust per-device sliders, adjust master.
- Session restoration works: quit Chorus → previous default output is restored.

---

## Phase 6 — Edge case handling

**Goal:** Every edge case in `02_TASK_DETAILS.md §EDGE_CASES` is handled with code paths AND tests.

**Tasks:** One per edge case. See the table in `02_TASK_DETAILS.md` for the full list. For each:
- Implement detection.
- Implement response.
- Add a test that simulates the trigger and asserts the correct response.
- Manual smoke test the trigger if possible.

**DoD:**
- Every row of the edge case table has a passing test.
- Manual smoke tests that require hardware (e.g., AirPod-out-of-ear) are signed off by the user in `Tests/manual_signoff.md`.

---

## Phase 7 — Polish, packaging, docs

**Goal:** App is a notarizable, distributable artifact.

**Tasks:**
- 7.1 Hardened runtime entitlements on the app. Audio entitlement only; no microphone, no network.
- 7.2 Notarization workflow: `Scripts/notarize.sh` using `notarytool`.
- 7.3 DMG packaging: `Scripts/make_dmg.sh`.
- 7.4 README.md with screenshots, install instructions, FAQ.
- 7.5 Crash log handling: logging via `os.Logger` with subsystem `so.sync.Chorus`.
- 7.6 First-launch flow: detect missing driver, link to System Settings → Privacy & Security.

**DoD:**
- `Scripts/notarize.sh` produces a notarized DMG.
- Installing the DMG on a fresh Mac (or VM) works end-to-end.
- README has the four screenshots: idle menu, active session, settings page, install banner.

---

## Acceptance: when Chorus is "done"

The product is shippable when:

1. All phase DoDs are met.
2. All `Chorus-NNN` issues are either resolved or explicitly deferred to v2 with the user's sign-off.
3. The user has personally used Chorus to share audio between AirPods and at least one other device for a movie-length session (>90 min) with no glitches.
4. The repo is publishable: clean history, Apache 2.0 license, no committed secrets, no `.DS_Store`.
