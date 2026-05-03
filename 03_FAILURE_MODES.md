# 03_FAILURE_MODES.md

When something breaks, look here first before improvising. Each entry has a stable ID (`FM-NNN`) so the spec and code can reference it.

If you hit a failure not covered here, **document it** as a new entry once you understand the cause, before moving on. Future agents will thank you.

`[BLOCKING]` means: stop and ask the user. `[FIXABLE]` means: handle it yourself per the suggested action.

---

## FM-001 [BLOCKING] — "Chorus" doesn't appear in System Settings → Sound after install

**Symptoms:**
- `Scripts/install.sh` reports success.
- `system_profiler SPAudioDataType | grep Chorus` returns nothing.
- `coreaudiod` logs show "system extension blocked" or "denied loading" or no message at all.

**Common causes & fixes:**

1. **Driver isn't signed.** Check with `codesign -dvv build/ChorusAudio.driver`. Should print a Developer ID. If "code object is not signed at all," the build script's signing step failed. Check `$DEVELOPER_ID` env var.

2. **Signature is ad-hoc / unsigned developer cert.** `codesign -dvv` shows `Authority=(unknown)`. macOS 14+ refuses to load HAL plugins without a valid Developer ID. **Action:** Get a real Developer ID Application certificate from `developer.apple.com` and re-run.

3. **System Settings → Privacy & Security has a pending approval banner.** macOS sometimes silently blocks new system audio extensions. Open System Settings, scroll to the bottom of Privacy & Security; if "System software from developer was blocked" appears, click Allow. **Action:** Ask the user to check.

4. **`coreaudiod` cached an earlier broken version.** `sudo killall coreaudiod` (the launchd config will respawn it). If still nothing, full reboot.

5. **Wrong factory UUID.** `Info.plist`'s `CFPlugInFactories` UUID must match exactly what's in `CFPlugInTypes` array, and the symbol exported from the bundle must be named per the value of that key. Verify with `nm -gU build/ChorusAudio.driver/Contents/MacOS/ChorusAudio | grep ChorusAudioDriverFactory`.

6. **Bundle structure is wrong.** Should be `ChorusAudio.driver/Contents/Info.plist` and `ChorusAudio.driver/Contents/MacOS/ChorusAudio`. Anything else and `coreaudiod` won't find it.

**Diagnostic command:**
```bash
log show --predicate 'process == "coreaudiod"' --last 5m --info | grep -i Chorus
```

---

## FM-002 [FIXABLE] — Driver loads but produces no audio

**Symptoms:**
- "Chorus" is selectable.
- Selected as default output, music playing, but silence everywhere.

**Causes & fixes:**

1. **`Plugin_WillDoIOOperation` doesn't return `outWillDo = true` for `WriteMix`.** Check that selector. Without it, `DoIOOperation` is never called.

2. **`StartIO` returned an error.** Add `os_log` at entry/exit to verify it was called and returned `noErr`.

3. **`GetZeroTimeStamp` returns an inconsistent timeline.** If `outSampleTime` jumps backward or `outSeed` flaps without reason, the HAL stops calling `DoIOOperation`. Verify the math in §ZEROTIMESTAMP.

4. **Format mismatch.** The virtual device's published format must match what `DoIOOperation` actually writes. We pin to 48 kHz/stereo/Float32 — verify both ends agree.

5. **No targets in the active set.** Default state is empty; the IOProc has nothing to write to. **This is not a driver bug; it's the app's job to push targets.** Use `Scripts/agent_audio_probe.swift` (or hardcode a target in Phase 2) to verify.

---

## FM-003 [FIXABLE] — Audio is glitchy, full of pops/clicks

**Symptoms:**
- Audio plays but with regular pops, clicks, or a "watery" quality.

**Causes & fixes:**

1. **Underruns.** Check `kChorusPropertyTargetStats`. If `underruns > 0`, the ring buffer is draining faster than it's filling. Possible reasons:
   - Drift compensation is fighting the actual drift direction. Check sign of `error` calculation.
   - Buffer size too small. Increase `kRingFrames` from 8192 to 16384.
   - IOProc cycle period misconfigured.

2. **Format conversion artifacts.** If the source is 48 kHz and target is 44.1 kHz, the converter quality matters. Set `kAudioConverterSampleRateConverterComplexity = kAudioConverterSampleRateConverterComplexity_Mastering` for highest quality (more CPU, but inaudible artifacts).

3. **Memory allocation in the IOProc.** Run dtrace as in §RT_SAFETY. Any malloc on the audio thread = pops.

4. **Two IOProcs racing on shared state.** Each `OutputTarget` should have its own ring, converter, and scratch buffer. No shared mutable state across targets.

---

## FM-004 [FIXABLE] — App crashes on launch

**Symptoms:**
- `Chorus.app` quits immediately, possibly with a crash dialog.

**Causes & fixes:**

1. **`DriverBridge.locateDriver()` is called too eagerly.** If the driver isn't installed, `findDeviceByUID` returns `kAudioObjectUnknown`. That's fine. But trying to set properties on it crashes. Guard every property call with `guard virtualDeviceID != kAudioObjectUnknown`.

2. **`@StateObject` initialization order.** SwiftUI does not guarantee init order across multiple `@StateObject`s in the same scope. If `SessionController` constructor reads from another `@StateObject`'s initial state, that's a race. **Fix:** initialize all dependencies in the `App.init()` and pass them in.

3. **`IOBluetoothDevice.pairedDevices()` returns `NSArray` of `Any`. Force-casting to `[IOBluetoothDevice]` can crash on certain macOS versions.** Use `as? [IOBluetoothDevice]` and handle nil.

---

## FM-005 [FIXABLE] — One AirPod removed from ear collapses both

**Symptoms:**
- AirPods are session members. User pulls one out. Both stop playing.

**Causes & fixes:**

1. **`BluetoothMonitor.classify` returns `.permanent` instead of `.temporary`.** This means `IOBluetoothDevice.pairedDevices` no longer lists the device immediately after the audio disconnect. **Action:** Add a 250 ms delay before classifying — sometimes the BT subsystem hasn't updated when the audio side fires. Verify with logging.

2. **The driver tears down all IOProcs when one target fails.** Every `OutputTarget` is independent; the death of one must not affect siblings. Check that `applyTargetsFromCFArray` does not call `close()` on targets that are still in the new set.

3. **Reconcile fires before classify completes.** The reconcile loop may be racing with `classify`. **Action:** classify synchronously in the same hop as the disappear event.

---

## FM-006 [FIXABLE] — AirPods in HFP/SCO mode, audio is 8 kHz mono

**Symptoms:**
- Audio plays but sounds like a phone call.

**Cause:** Some app (Zoom, FaceTime, Teams, Discord, even Safari with a microphone permission) has opened the AirPods microphone, forcing the link into HFP. Chorus should refuse to open the target in this state.

**Fix:** ensure §HFP_DETECTION is wired in `OutputTarget::open`. If you find a target that's already open and slips into HFP mid-session, you'll see the converter fail or the rate go to 16000. Detect via a `kAudioDevicePropertyNominalSampleRate` listener on the underlying device; on change to <22050, close the `OutputTarget` and surface an error.

---

## FM-007 [FIXABLE] — Drift compensator winds up, audio drifts faster

**Symptoms:**
- After ~30 seconds of playback, audio between two BT devices visibly drifts and the gap widens, even though drift comp is active.

**Causes & fixes:**

1. **PI controller sign is wrong.** If positive `error` means "ring is too empty" but the response is "consume input faster," that makes the ring even emptier. **Fix:** double-check the sign in `update()`.

2. **kI is too high.** Integral term winds up faster than it can correct. Reduce `kI` by 10×.

3. **Anti-windup clamp is wrong.** If integral is bounded too tightly, it can't accumulate enough authority to overcome a real drift. The current `±1e9` is reasonable; only adjust with profiling data.

4. **Rate ratio isn't actually being applied.** `AudioConverterSetProperty(kAudioConverterSampleRate, ...)` must be called between cycles. Verify by logging the effective rate every N cycles.

---

## FM-008 [BLOCKING] — Build fails: "code signing is required for product type 'Bundle'"

**Symptoms:**
- `Scripts/build.sh` errors out at the codesign step.
- Or: Xcode reports "Signing for ChorusAudioDriver requires a development team."

**Cause:** `xcodegen` doesn't set a `DEVELOPMENT_TEAM` by default, and HAL plugin bundles have stricter signing requirements than typical macOS apps.

**Fix:** edit `project.yml` to include:

```yaml
settings:
  base:
    DEVELOPMENT_TEAM: $(TEAM_ID)
    CODE_SIGN_STYLE: Manual
    CODE_SIGN_IDENTITY: "Developer ID Application"
```

Then export `TEAM_ID` before regenerating the project. If `$TEAM_ID` is unset, ask the user.

---

## FM-009 [FIXABLE] — `topology version` listener doesn't fire in the app

**Symptoms:**
- Driver bumps `kChorusPropertyTopologyVersion`.
- App's listener callback is never invoked.

**Causes & fixes:**

1. **App registered the listener on the wrong AudioObjectID.** Must be on the virtual device's ID, not `kAudioObjectSystemObject`.

2. **Property scope/element mismatch.** Use `kAudioObjectPropertyScopeGlobal` and `kAudioObjectPropertyElementMain` consistently on both ends.

3. **Driver calls `mHost->PropertiesChanged` with wrong arguments.** First arg is host, second is the AudioObjectID, third is the count of changed addresses, fourth is the address array. Easy to mis-order.

4. **Listener trampoline captured `self` by Unmanaged.passUnretained` and the controller deallocated.** Use `passRetained` for long-lived listeners and balance with a `release` in `deinit`.

---

## FM-010 [FIXABLE] — Notarization fails: "The signature does not include a secure timestamp"

**Symptoms:**
- `notarytool submit` rejects the DMG.

**Fix:** add `--timestamp` to every `codesign` call in `build.sh`. We already do this for the driver; double-check the app gets it too. Without secure timestamps, notarization always rejects.

---

## FM-011 [FIXABLE] — IOBluetooth APIs deprecated in macOS 14

**Symptoms:**
- Compiler warns: `IOBluetoothDevice.pairedDevices is deprecated`.

**Cause:** Apple is migrating BT APIs to CoreBluetooth-only. IOBluetooth still works but is on the way out.

**Fix:** for v1, accept the deprecation warning — IOBluetooth gives us paired-but-disconnected state which CoreBluetooth doesn't. File `Chorus-NNN: migrate to CoreBluetooth + private framework when public API supports paired-disconnected query`. Suppress the warning locally:

```swift
@available(macOS, deprecated: 14.0)
func pairedBluetoothDevices() -> [IOBluetoothDevice] { ... }
```

---

## FM-012 [BLOCKING] — User can't approve driver in Privacy & Security

**Symptoms:**
- After install, no approval banner appears in Privacy & Security.
- Driver remains unloaded.

**Cause:** macOS sometimes requires booting into Reduced Security mode (T2/Apple Silicon) to allow third-party kernel/audio extensions.

**Fix:** ask the user to check `Reduced Security` setting in Recovery Mode → Startup Security Utility. This is a one-time setup. If the user is uncomfortable, document the limitation in the README and offer a "Chorus requires Reduced Security on Apple Silicon" warning in the install flow.

Note: HAL plugins are **user-space** and shouldn't normally need this. If you hit FM-012 during development, double-check you're really building a HAL plugin (`AudioServerPlugIn`) and not a kernel extension.
