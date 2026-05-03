# 04_VALIDATION.md

Per-phase verification commands. The output of these is the evidence that a DoD has been met. Paste the relevant chunk into your phase-completion commit message.

If a command doesn't exist yet (e.g., a script you need to write), creating it is part of that phase's tasks. Don't skip the validation — write the script.

---

## Phase 0 — Environment & scaffolding

```bash
# Tools present
./Scripts/agent_check_env.sh
echo "exit=$?"

# Project generates
xcodegen generate
test -d Chorus.xcodeproj && echo "xcodeproj OK"

# Both targets build
./Scripts/build.sh
test -d build/Chorus.app && echo "app built"
test -d build/ChorusAudio.driver && echo "driver built"

# Both signed
codesign -dvv build/Chorus.app 2>&1 | grep "Authority=Developer ID"
codesign -dvv build/ChorusAudio.driver 2>&1 | grep "Authority=Developer ID"

# Bundle structure
test -f build/ChorusAudio.driver/Contents/Info.plist && echo "plist ok"
test -f build/ChorusAudio.driver/Contents/MacOS/ChorusAudio && echo "binary ok"

# Symbol export
nm -gU build/ChorusAudio.driver/Contents/MacOS/ChorusAudio | grep ChorusAudioDriverFactory
```

**Pass criteria:** every line above prints OK / matches the grep.

---

## Phase 1 — Driver shell

```bash
# Smoke test: install, verify visible, uninstall
./Scripts/agent_smoke_test.sh
echo "smoke exit=$?"

# Manual visibility
system_profiler SPAudioDataType | grep -A 5 "Chorus"

# coreaudiod healthy
log show --predicate 'process == "coreaudiod" and messageType == fault' --last 5m | wc -l
# expect 0

# Property roundtrip via osascript or a helper Swift one-liner
swift Scripts/agent_get_device_uid.swift "Chorus"
# expect: ChorusVirtualDevice_v1
```

**Pass criteria:** smoke test exits 0, device visible, no faults, UID matches.

---

## Phase 2 — Single-target audio passthrough

```bash
# Unit tests
xcodebuild test -scheme DriverTests -destination 'platform=macOS' \
  | tail -20

# Probe
./Scripts/agent_audio_probe.swift --duration 5 --target builtin
# expect: "IOProc invocations: NNNN" where NNNN > 100
```

**Manual checklist (user signs off):**
- [ ] Set Chorus as default output, play music, audio comes out built-in speakers.
- [ ] No audible glitches over 60 seconds.

---

## Phase 3 — Multi-target with per-device gain

```bash
# Drift comp tests
xcodebuild test -scheme DriverTests -destination 'platform=macOS' \
  -only-testing DriverTests/DriftCompensatorTests | tail -20

# CPU usage during playback
./Scripts/agent_audio_probe.swift --duration 30 --targets 2 &
sleep 5
top -l 5 -pid $(pgrep coreaudiod) -stats cpu | tail -10
wait
# expect: < 5% CPU per target on M1
```

**Manual checklist:**
- [ ] Two targets configured (built-in + AirPods if available).
- [ ] Gains audibly differ.
- [ ] 5 minute playback session in sync (no audible echo).

---

## Phase 4 — App ↔ driver protocol

```bash
xcodebuild test -scheme AppTests -destination 'platform=macOS' \
  -only-testing AppTests/DriverBridgeTests | tail -20

# Topology version increments on every change
swift Scripts/agent_property_roundtrip.swift
# expect: "topology before set: N, after set: N+1"
```

**Manual checklist:**
- [ ] No hardcoded targets remain in the driver.
- [ ] App can write a CFArray, hear audio fan out.

---

## Phase 5 — App device discovery & basic UI

```bash
# Session unit tests
xcodebuild test -scheme AppTests -destination 'platform=macOS' \
  -only-testing AppTests/SessionTests | tail -20
```

**Manual checklist:**
- [ ] Menu bar icon appears.
- [ ] All output devices listed.
- [ ] Toggle two devices on; audio fans out.
- [ ] Master volume slider works.
- [ ] Per-device sliders work.
- [ ] Quitting Chorus restores previous default output.

---

## Phase 6 — Edge case handling

```bash
# Run all edge case tests (one per row of §EDGE_CASES)
xcodebuild test -scheme EdgeCaseTests -destination 'platform=macOS' | tail -50
```

**Manual signoff in `Tests/manual_signoff.md`:**

For each EC-NN that requires hardware:
- [ ] EC-01 AirPod removed from ear → audio continues on the surviving target
- [ ] EC-02 AirPod returned → re-joins within 1 s
- [ ] EC-03 AirPods unpaired in BT settings → removed permanently
- [ ] EC-06 HFP/SCO mode (start a Zoom call) → Chorus shows warning, doesn't garble audio
- [ ] EC-09 Sleep + wake → session resumes
- [ ] EC-11 Press F11/F12 → all targets scale together

User initials & date for each.

---

## Phase 7 — Polish, packaging, docs

```bash
./Scripts/notarize.sh
test -f build/Chorus.dmg && echo "dmg built"

# Notarization
xcrun notarytool history --keychain-profile Chorus-profile | head -3
# expect: most recent submission status "Accepted"

# Stapler
xcrun stapler validate build/Chorus.dmg
```

**Manual checklist:**
- [ ] DMG opens cleanly on a fresh Mac.
- [ ] Drag-to-Applications install works.
- [ ] First launch shows driver-install banner if driver missing.
- [ ] All four README screenshots are current.

---

## Final acceptance

The user (M Hadi) personally:
- [ ] Used Chorus to share audio between AirPods and one wired output for >90 minutes with no glitches.
- [ ] Reviewed the source for any committed secrets.
- [ ] Confirmed the repo is publishable.

Sign off in `ACCEPTANCE.md` with date.
