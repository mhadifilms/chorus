# 00_CONTEXT.md

## What Chorus is

A macOS menu bar app + Core Audio HAL driver that does what Apple's iOS "Share Audio" feature does: route a single system audio stream to N output devices simultaneously, with independent per-device software volume.

Think of it as a Multi-Output Device (Audio MIDI Setup) replacement that fixes the three things wrong with Apple's built-in version:

1. The system volume slider stops working — Chorus gives you a master and per-device sliders.
2. There's no per-device volume control — Chorus applies gain in software per output target.
3. Pulling one AirPod out of an ear collapses the whole aggregate — Chorus hot-removes the affected target without disturbing audio to the survivors.

## How it works architecturally

Two binaries:

```
┌─────────────────────────────────┐
│  Chorus.app  (Swift, menu bar)    │  Discovery, UI, session orchestration,
│                                 │  edge-case classification
└──────────────┬──────────────────┘
               │ Custom Core Audio properties (lock-free)
               ▼
┌─────────────────────────────────┐
│  ChorusAudioDriver  (C++, HAL)    │  Virtual output device
│   /Library/Audio/Plug-Ins/HAL/  │  Mix → fan out → resample → drift-compensate
└──────────────┬──────────────────┘
               │ Core Audio HAL (one IOProc per target)
               ▼
   AirPods · Speakers · USB DAC · …
```

### Data flow at runtime

1. User picks devices in the menu bar app.
2. App writes a CFArray of target descriptors to a custom Core Audio property (`kChorusPropertyOutputTargets`) on the virtual device.
3. Driver swaps its routing table via atomic `shared_ptr` store.
4. macOS sends mixed audio into the driver's `WriteMix` IOOperation.
5. Driver writes that audio (with combined master×per-target gain) into N lock-free SPSC ring buffers — one per target.
6. Each target has its own `AudioDeviceIOProc` running on the real device. The IOProc drains its ring through an `AudioConverter` (handles sample rate mismatch) and writes to the device.
7. Drift compensation: each IOProc nudges its `AudioConverter`'s effective input rate via a PI controller on ring fill level. Keeps two AirPods in sync over hours.

### Why a HAL plugin instead of an Aggregate Device

Aggregate Devices (`AudioHardwareCreateAggregateDevice`) cannot do per-subdevice software volume. They also disable the system volume slider entirely. We need a real virtual driver that owns the mix loop. SimpleAudioDriver is Apple's reference sample for this; we are conceptually forking that.

## Target environment

- macOS 14.0 or later (for `MenuBarExtra` and modern HAL APIs).
- Both Apple Silicon and Intel — universal binary.
- App and driver are signed with Developer ID Application. Driver will not load otherwise on modern macOS.
- App is sandboxed; driver is not (HAL plugins live in system scope).

## Allowed dependencies

**Driver (C++):**
- C++17 standard library
- Apple frameworks: `CoreAudio`, `AudioToolbox`, `CoreFoundation`
- That's it. No Boost, no third-party C++ libs.

**App (Swift):**
- Swift 5.9+
- Apple frameworks: `SwiftUI`, `Combine`, `AppKit`, `CoreAudio`, `AudioToolbox`, `IOBluetooth`, `os.log`
- That's it. No SPM packages, no CocoaPods, no Carthage.

**Build/test tooling:**
- `xcodegen` (project generation from yaml)
- `swiftformat`, `clang-format` (formatting)
- `xcodebuild`, `xctest` (build, test)

If you believe a new dependency is required, stop and ask.

## Personnel & sign-off

- Code owner: M Hadi (sync.so)
- Reviewer for driver code: same
- Reviewer for UI: same
- License: Apache 2.0

The user is technically deep on Core Audio, C++, and Swift. Do not over-explain; do leave good comments at non-obvious points. The user prefers concise, direct copy. Avoid horizontal rule dividers in any prose deliverables.

## Glossary

- **HAL**: Hardware Abstraction Layer (Core Audio's). The layer where AudioServerPlugIn lives.
- **IOProc**: A real-time callback Core Audio invokes to read/write audio for a device.
- **AudioServerPlugIn**: Apple's plugin format for user-space audio drivers.
- **HFP/SCO**: Bluetooth profiles. When mic input is active on a BT headset, the link drops to 8–16 kHz mono and audio quality cratters. We refuse to open targets in this mode.
- **PI controller**: Proportional-Integral controller. Used in our drift compensator.
- **SPSC ring**: Single-producer single-consumer ring buffer. Lock-free with atomic indices.
- **Drift**: Tiny clock rate differences between devices. ~50–200 ppm typical for Bluetooth. Without compensation, two AirPods skew by a full audio frame in ~30s.
- **Topology version**: A monotonic counter the driver bumps when its target list changes, so the app can observe driver-side state without polling.
