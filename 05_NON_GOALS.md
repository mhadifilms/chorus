# 05_NON_GOALS.md

**Read this carefully. You may not edit it.**

Agents over-engineer. Without an explicit list of non-goals, you will spend time building features that aren't wanted, complicating the code, and missing the actual deadline. Every item below is a thing you might be tempted to add — don't.

---

## Not in v1

### Audio features

- **Multichannel beyond stereo.** v1 is 2 channels. No 5.1, no 7.1, no Atmos. The virtual device pins `kChannels = 2`. If a target device has more, downmix. If it has fewer (mono speakers), upmix.
- **Per-target sample rate negotiation.** v1 pins the virtual device at 48 kHz. Targets resample to their native rate. Do not try to negotiate "highest common rate" or "match source."
- **Input audio.** Chorus is output-only. No microphone capture, no aggregate input device, no loopback monitoring.
- **Sample rate switching.** The virtual device's `AvailableNominalSampleRates` returns a single value (48000). Don't expose 44.1 / 88.2 / 96 / etc. even if you know how.
- **Bit depth switching.** Pinned at Float32. No 16-bit, no 24-bit, no Int variants.
- **EQ, DSP, effects, room correction.** None of it.
- **Auto-leveling, loudness normalization.** No.
- **Audio recording or capture.** No.

### Bluetooth

- **Custom BT pairing flow.** Chorus doesn't pair anything. If a device isn't paired in System Settings, Chorus doesn't see it.
- **Direct AirPods firmware integration.** No reading battery, no querying which ear is in, no L+R individual control. macOS doesn't expose this anyway.
- **Apple Find My / spatial audio metadata.** Out of scope.

### Networking

- **AirPlay output.** AirPlay devices appear as Core Audio outputs and Chorus will treat them as such, but we don't add AirPlay-specific features.
- **Network audio (Dante, AVB, NDI).** Out of scope.
- **Cloud sync of user preferences.** No iCloud, no anything. Preferences live in `UserDefaults`.
- **Telemetry, analytics, crash reporting (third-party).** No Sentry, no Firebase, no anything. Local logs only.
- **Auto-update / Sparkle.** v1 ships as a DMG. Users update by downloading a new DMG.

### UI

- **Custom themes / dark mode toggle.** Use the system appearance.
- **Localization.** v1 is English-only. Hardcode strings; don't set up `.strings` files.
- **A "main window" or preferences window.** v1 is menu bar only.
- **Onboarding tutorial / first-run wizard.** A single banner saying "Driver not loaded, click here" is the entire onboarding.
- **Keyboard shortcuts beyond F11/F12.** No global hotkeys.
- **Dock icon.** App is `LSUIElement = true`. Menu bar only.

### Distribution

- **Mac App Store.** Sandboxed app + system audio extension is incompatible with App Store rules. Ship as Developer ID DMG only.
- **Homebrew formula.** Maybe in v2. Not now.
- **Multiple build flavors.** One build, one DMG.
- **Free trial / paid tier / license server.** Chorus is open source. No commercial dance.

### Code organization

- **Microservices.** It's two binaries. They communicate via Core Audio properties. That's it.
- **A plugin architecture for third-party extensions.** No.
- **Scriptability via AppleScript or shortcuts.** No.
- **A CLI tool that wraps the app.** No.

### Code quality theater

- **100% test coverage.** Test what's risky and what's regression-prone. Don't write tests for `enum` raw value mappings.
- **Property-based testing frameworks.** Use XCTest. That's the standard.
- **Custom assertion DSLs.** Use XCTest.
- **Code generation for boilerplate.** Write the boilerplate. It's not that much.
- **Abstracting Core Audio behind a "driver-agnostic" protocol.** We are the driver. There is no other driver. Don't pretend there might be one day.

---

## What "minimal" looks like

- **Total Swift lines:** target < 2,000.
- **Total C++ lines:** target < 2,500.
- **Total dependencies:** zero outside the Apple frameworks listed in `00_CONTEXT.md`.
- **Number of test files:** ~10. Not 50.
- **Number of files in the Models/ directory:** 3. AudioDevice, Session, SessionController. Don't add `DeviceCollection`, `SessionState`, `SessionConfiguration`, etc.

---

## When you think you need to violate this

You probably don't.

If you genuinely do:
1. Stop coding.
2. Write a one-paragraph case for the user.
3. Wait for explicit approval.
4. Add the new feature to v2 backlog if approved; otherwise, drop it.

The user is paying for time-to-shipping, not for completeness.
