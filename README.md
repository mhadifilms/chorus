# Chorus

Stream system audio to multiple output devices simultaneously, with per-device software volume.

Chorus is a macOS menu-bar app plus a Core Audio HAL plugin. It does what Apple's Multi-Output Device (Audio MIDI Setup) tries to do, but without the three things that break about the built-in version:

- The system volume slider keeps working — Chorus gives you a master slider and per-device sliders.
- You get a real per-device software volume, not the illusion of one.
- Pulling one AirPod out of your ear no longer collapses the whole aggregate — the surviving devices keep playing.

## Status

Pre-release, local-dev only. No Developer ID distribution signing, notarization, or DMG. You build from source on your own machine with an Apple Development certificate.

## Requirements

- macOS 14 (Sonoma) or later. Built and tested on macOS 26 (Tahoe), Apple Silicon.
- Xcode 16 or later.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) to generate the project (`brew install xcodegen`).
- Apple Development signing certificate. Pass your team ID locally with
  `DEVELOPMENT_TEAM=...`; do not commit personal team IDs.

## Build

```bash
xcodegen generate         # produces Chorus.xcodeproj from project.yml
./Scripts/build.sh        # builds build/Chorus.app and build/ChorusAudio.driver (Apple Development-signed)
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
