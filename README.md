# Chorus

Stream system audio to multiple output devices simultaneously, with per-device software volume.

Chorus is a macOS menu-bar app plus a Core Audio HAL plugin. It does what Apple's Multi-Output Device (Audio MIDI Setup) tries to do, but without the three things that break about the built-in version:

- The system volume slider keeps working — Chorus gives you a master slider and per-device sliders.
- You get a real per-device software volume, not the illusion of one.
- Pulling one AirPod out of your ear no longer collapses the whole aggregate — the surviving devices keep playing.

## Status

Pre-release. See `01_PHASES.md` for the phase-by-phase implementation roadmap. The architecture and contract are locked; see `AGENT_SPEC.md` and the `00_*`–`05_*` docs in this repo.

## Requirements

- macOS 14 (Sonoma) or later, Apple Silicon or Intel.
- Developer ID Application certificate is required to distribute the driver bundle. For local development, ad-hoc signing is enough to compile, but `coreaudiod` will refuse to load the driver without a real Developer ID signature.

## Build

```bash
./Scripts/agent_check_env.sh     # verify toolchain
xcodegen generate                # produce Chorus.xcodeproj from project.yml
./Scripts/build.sh               # builds build/Chorus.app and build/ChorusAudio.driver
```

Override signing identity and team by exporting `DEVELOPER_ID` and `TEAM_ID` before running either `xcodegen` or `build.sh`.

## Install (local dev)

```bash
./Scripts/install.sh             # sudo-copies driver into /Library/Audio/Plug-Ins/HAL and kicks coreaudiod
./Scripts/uninstall.sh           # the inverse
```

After install, "Chorus" appears as an output device in System Settings → Sound.

## Layout

```
Chorus/                  Swift menu-bar app
ChorusAudioDriver/       C++17 AudioServerPlugIn (HAL plugin)
Shared/                  Headers used by both
Scripts/                 build / install / agent helpers
Tests/                   XCTest targets for driver and app
```

## License

Apache 2.0. See `LICENSE`.
