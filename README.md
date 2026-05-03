# Chorus

Stream system audio to multiple output devices simultaneously, with per-device software volume.

Chorus is a macOS menu-bar app plus a Core Audio HAL plugin. It does what Apple's Multi-Output Device (Audio MIDI Setup) tries to do, but without the three things that break about the built-in version:

- The system volume slider keeps working — Chorus gives you a master slider and per-device sliders.
- You get a real per-device software volume, not the illusion of one.
- Pulling one AirPod out of your ear no longer collapses the whole aggregate — the surviving devices keep playing.

## Status

Pre-release, local-dev only. No distribution signing, no notarization, no DMG. You build from source on your own machine with ad-hoc signing and run it against a SIP-disabled kernel.

## Requirements

- macOS 14 (Sonoma) or later. Built and tested on macOS 26 (Tahoe), Apple Silicon.
- Xcode 16 or later.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) to generate the project (`brew install xcodegen`).
- **SIP disabled.** macOS's AMFI kernel subsystem refuses to load ad-hoc signed HAL plugins when SIP is on. This is a one-time step (see below).

## One-time: disable SIP

This is Apple's documented local-dev path for unsigned HAL plugins ("Sign to Run Locally" + SIP off). Do it once on your development machine.

1. Reboot into Recovery.
   - **Apple Silicon**: hold the power button until "Loading startup options…" appears, then select **Options**.
   - **Intel**: hold ⌘R while booting.
2. From the menu bar pick **Utilities → Terminal** and run:
   ```bash
   csrutil disable
   ```
3. Reboot normally.
4. Verify:
   ```bash
   csrutil status
   # → System Integrity Protection status: disabled.
   ```

If you ever ship a Developer-ID-signed driver later, `csrutil enable` restores full system security — nothing in Chorus depends on SIP being off at runtime.

## Build

```bash
xcodegen generate         # produces Chorus.xcodeproj from project.yml
./Scripts/build.sh        # builds build/Chorus.app and build/ChorusAudio.driver (ad-hoc)
```

## Install

```bash
sudo ./Scripts/install.sh     # copies driver into /Library/Audio/Plug-Ins/HAL + kicks coreaudiod
sudo ./Scripts/uninstall.sh   # the inverse
```

`install.sh` verifies that `coreaudiod` actually picked the driver up. If it didn't, the first thing it tells you to check is SIP status — 95% of the time that's what's going on.

After install, launch the app:

```bash
open build/Chorus.app
```

Chorus lives in the menu bar (no Dock icon). The popover lists every output device on the system — tick the ones you want to play to, hit **Start Session**, and macOS's system output is routed through Chorus to all of them with independent software volumes.

## Layout

```
Chorus/                  Swift menu-bar app (SwiftUI)
ChorusAudioDriver/       C++17 AudioServerPlugIn (HAL plugin)
Shared/                  Headers used by both
Scripts/                 build / install / uninstall
Tests/                   XCTest targets (driver + app)
```

## Running the test suite

```bash
# 14 driver unit tests (ring buffer, drift compensator, drift application)
xcodebuild -project Chorus.xcodeproj -scheme DriverTests -destination 'platform=macOS' test

# 14 app unit tests (+5 integration tests that run once the driver is installed)
xcodebuild -project Chorus.xcodeproj -scheme AppTests -destination 'platform=macOS' test
```

## License

Apache 2.0. See `LICENSE`.
