# 02_TASK_DETAILS.md

Implementation specifics. Reference this when working on a task in `01_PHASES.md`.

Each section is anchored by `§NAME` so you can grep.

---

## §VTABLE — the AudioServerPlugInDriverInterface

Reference: `<CoreAudio/AudioServerPlugIn.h>`. The vtable has 23 function pointers. Most are stubs.

| Function | Phase | Implementation |
|---|---|---|
| `QueryInterface` | 1 | Standard COM-ish dance. Return `S_OK` for `IUnknownUUID` and `kAudioServerPlugInDriverInterfaceUUID`, `E_NOINTERFACE` else. |
| `AddRef` / `Release` | 1 | Single global ref count. |
| `Initialize` | 1 | Stash the host ref; allocate the singleton `VirtualDevice`. |
| `CreateDevice` / `DestroyDevice` | 1 | Return `kAudioHardwareUnsupportedOperationError`. We publish a single static device. |
| `AddDeviceClient` / `RemoveDeviceClient` | 1 | Return `noErr`. Used to track which apps are listening; we ignore. |
| `PerformDeviceConfigurationChange` / `Abort...` | 1 | Return `noErr`. We don't change config dynamically. |
| `HasProperty` / `IsPropertySettable` / `GetPropertyDataSize` / `GetPropertyData` / `SetPropertyData` | 1, 4 | Delegate to `VirtualDevice`. |
| `StartIO` / `StopIO` | 1 | Increment/decrement an atomic counter; on transition to >0, anchor the host time clock. |
| `GetZeroTimeStamp` | 1 | Return free-running clock anchored at startIO. See §ZEROTIMESTAMP. |
| `WillDoIOOperation` | 2 | Return `outWillDo = (operationID == kAudioServerPlugInIOOperationWriteMix)`, `outWillDoInPlace = true`. |
| `BeginIOOperation` / `EndIOOperation` | 1 | Return `noErr`. |
| `DoIOOperation` | 2 | Delegate to `VirtualDevice::doWriteMix` only for `WriteMix`; ignore other ops. |

The plugin factory function is exported from the bundle as `ChorusAudioDriverFactory`. Its symbol must match the `CFPlugInFactories` UUID in `Info.plist`.

---

## §ZEROTIMESTAMP — virtual device clock

The HAL polls our driver for a "zero timestamp" pair: `(sampleTime, hostTime)` such that sample `sampleTime` is being played at host time `hostTime`. We synthesize this from `mach_absolute_time`.

```cpp
// Anchor at startIO. Each call to GetZeroTimeStamp returns the most recent
// ring-boundary crossing (a zero timestamp period is one full ring).
UInt64 now = mach_absolute_time();
UInt64 elapsedNs = (now - mAnchorHostTime) * tb.numer / tb.denom;
Float64 elapsedSamples = (elapsedNs / 1e9) * kSampleRate;
Float64 cycles = std::floor(elapsedSamples / kRingFrames);
outSampleTime = cycles * kRingFrames;
outHostTime = mAnchorHostTime + UInt64((outSampleTime / kSampleRate) * 1e9) * tb.denom / tb.numer;
outSeed = mTimestampSeed;  // bump if the relationship between sample & host time changes
```

Bump `mTimestampSeed` whenever the format changes. We pin format in v1, so it stays at 1.

---

## §RING_BUFFER — lock-free SPSC

Single producer (the WriteMix mix thread), single consumer (the per-target IOProc). Lock-free via `std::atomic` indices.

**Constraints:**
- Indices are `uint64_t` and monotonic. Modulo arithmetic is done at access time, not on the indices themselves. This makes wrap-around correctness trivial.
- Producer stores write index with `memory_order_release`, reads read index with `memory_order_acquire`.
- Consumer stores read index with `memory_order_release`, reads write index with `memory_order_acquire`.
- Capacity is a power of two? **No, not required** here — we use `% mCapacity` and the cost is negligible for our buffer size.
- Underrun (consumer reads more than available) zero-fills the remainder. This is critical: never play uninitialized memory.
- Overrun (producer writes when buffer is full) **drops** the new frames. Don't block the mix thread.
- `reset()` is called only from non-RT threads (during open/close). It does an `acquire` on the write index and stores it as the read index — drops all pending samples.

**Capacity:** `kRingFrames = 8192` ≈ 170 ms at 48 kHz. Big enough to absorb scheduling jitter, small enough that latency is acceptable.

**Tests:** see `01_PHASES.md` Phase 2 task 2.6.

---

## §RT_SAFETY — the real-time mix thread

`VirtualDevice::doWriteMix` runs on a real-time priority thread. The IOProc trampoline (per target) also runs on RT threads. **In these contexts:**

**Forbidden:**
- `std::mutex`, `std::lock_guard`, `pthread_mutex_*`, any blocking primitive.
- `new`, `delete`, `malloc`, `free`, anything that can grab the heap lock.
- `std::vector::push_back`, `std::string`, `std::shared_ptr` construction or destruction. (Loading an existing `shared_ptr` is fine — it's atomic and lock-free on modern Apple toolchains.)
- Foundation, Core Foundation, Objective-C runtime calls. No `CFRetain`, `CFArrayCreate`, etc.
- Swift code. No `@_cdecl`-bridged Swift methods. None.
- `printf`, `os_log`, `NSLog`, anything that can take a lock or syscall on a slow path.
- `dispatch_async`, `dispatch_sync` to a non-RT queue.
- `fopen`, `read`, `write`, any file I/O.
- `dlopen`, `dlsym`.

**Allowed:**
- `std::atomic` operations.
- Local stack variables.
- `std::memcpy`, `std::memset`.
- Math.
- `mach_absolute_time` (it's `vDSP`-class fast).
- `AudioConverterFillComplexBuffer` — the converter itself is RT-safe per Apple, but its input proc must also be RT-safe.
- `AudioConverterSetProperty(kAudioConverterSampleRate, ...)` — **suspect.** Apple does not document this as RT-safe. Phase 3 task 3.3 calls for profiling. If it shows up in a `dtrace` allocation trace, move drift updates to a deferred mechanism: write the desired ratio into an atomic, have the IOProc check it once per N cycles, and update the converter only when the change exceeds a threshold.

**How to verify:** run the driver under `dtrace -n 'pid$target::malloc:entry { @[ustack()] = count(); }' -p $(pgrep coreaudiod)` for 30 seconds during playback. Any non-zero count from a frame containing our symbols is an RT violation.

---

## §DRIFT — drift compensation

Every BT device has a slightly different clock. Without correction, two AirPods drift by ~50–200 ppm, audibly out of sync within a minute.

**Algorithm:** PI controller on ring fill level.

```cpp
double error = double(int64_t(targetFill) - int64_t(currentFill));
mIntegral = clamp(mIntegral + error, -1e9, 1e9);   // anti-windup
double adjust = kP * error + kI * mIntegral;
adjust = clamp(adjust, -50e-6, 50e-6);               // ±50 ppm hard cap
double rateRatio = 1.0 + adjust;
```

**Constants:** `kP = 1e-7`, `kI = 1e-9`. Tuned for 5 ms IOProc cycle at 48 kHz with 8192-frame ring. If you change the ring size or expected cycle period, retune.

**Target fill:** `kRingFrames / 2`. We want the ring half-full so we have headroom in both directions.

**Application:** the rate ratio multiplies the converter's *input* sample rate. Faster input rate → consume input faster → ring drains faster (corrects an overflowing ring).

**Reset on:** `OutputTarget::open`, `OutputTarget::close`, format change.

---

## §EDGE_CASES — the canonical edge case table

Every row needs: detection, response, test.

| ID | Trigger | Detection | Response | Test |
|---|---|---|---|---|
| EC-01 | AirPod removed from ear | `kAudioHardwarePropertyDevices` listener fires; `BluetoothMonitor.classify` returns `.temporary` because device is still paired | Hot-remove from driver target list (audio to others continues); keep UID in `memberUIDs`; mark `pendingReconnect` | Mock `BluetoothMonitor.classify` returns `.temporary`; assert UID stays in `memberUIDs`, target dropped from driver |
| EC-02 | AirPod returned to ear | Same listener fires (add); UID is in `memberUIDs` | Debounce 500 ms, check `nominalSampleRate > 0` (format ready), re-add target | Mock device add with rate=0 then rate=48000; assert single re-add after debounce |
| EC-03 | AirPods unpaired | Listener fires; `classify` returns `.permanent` (no longer paired) | Remove from `memberUIDs` permanently | Mock unpair; assert UID gone |
| EC-04 | Two BT devices drift over time | IOProc observes ring fill drifting from target | PI controller adjusts rate ratio | DriftCompensator unit test: feed sustained fill error, assert ratio converges |
| EC-05 | Sample rate mismatch (44.1 vs 48) | `OutputTarget::open` reads device rate, sets up converter | Converter handles silently | Integration test: target with 44.1 device, assert no underruns over 10 s |
| EC-06 | BT device in HFP/SCO mode | `OutputTarget::open` reads rate; if < 22050, return false | Refuse to open; surface warning in app | Mock device with 16 kHz rate; assert `open()` returns false |
| EC-07 | Active device unplugged | Disappear listener | Same as EC-01 but `classify` likely returns `.permanent` for non-BT | Mock USB disconnect; assert clean removal, no crash |
| EC-08 | App quits/crashes | Driver gets `RemoveDeviceClient` (or PID dies) | Driver clears its target list, idles | Kill app process; verify driver still alive in `coreaudiod`, no audio output |
| EC-09 | System sleep | `NSWorkspace.willSleepNotification` | App marks session paused; on wake, refresh after 2 s settle | Manual: sleep + wake; verify session resumes |
| EC-10 | Post-wake BT not ready | Device appears with rate=0 for ~1 s | Retry add with exponential backoff: 200, 400, 800, 1600, 3200 ms; max 5 attempts | Mock with delayed format negotiation; assert success on attempt 3 |
| EC-11 | Media keys (F11/F12) | App observes `kAudioHardwarePropertyDefaultOutputDevice` volume changes on virtual device | Scale all per-target gains proportionally; push to driver | Manual: press F11/F12 with session active; verify all targets scale |
| EC-12 | Driver not installed | App can't find virtual device by UID | Show "Driver not loaded" banner with link to install instructions | Unit test: `DriverBridge.locateDriver` returns false when device absent |
| EC-13 | User selects Chorus in System Settings while app is closed | Default output changes to Chorus but no targets | Driver outputs silence; app on next launch detects state and offers to configure | Manual |
| EC-14 | One target fails to open mid-session | `OutputTarget::open` returns false during reconcile | Skip that target; surface error; reconcile retries on next change | Integration test: mock target that fails first 3 opens, succeeds on 4th |
| EC-15 | All targets removed mid-playback | App pushes empty target list | Driver runs WriteMix into nothing; outputs silence; system audio still flows in (no app crash) | Integration test |
| EC-16 | Format change on a target (rare; some USB DACs do this) | `kAudioDevicePropertyNominalSampleRate` listener on the underlying device | Close + reopen the `OutputTarget` with new format | Mock format change; assert reconnect |

EC-04 and EC-05 are covered by Phase 3. EC-01/02/03/07 are Phase 6 core. The rest are Phase 6 cleanup.

---

## §PROPERTY_PROTOCOL — custom Core Audio properties

All custom selectors live on the virtual device's global scope, main element.

**`kChorusPropertyOutputTargets` ('lbtg')** — get/set, `CFArrayRef`.

Each entry is a `CFDictionary`:

```
{
  "uid"     : CFString  (target device's UID)
  "gain"    : CFNumber  (Float32, 0.0–1.0)
  "isClock" : CFBoolean (exactly one true per array)
  "format"  : CFDictionary {
    "sampleRate" : CFNumber (Float64)
    "channels"   : CFNumber (UInt32)
  }
}
```

On set: driver parses the array, atomically swaps `TargetSet`, bumps `kChorusPropertyTopologyVersion`. Existing `OutputTarget`s are reused if their UID matches. Dropped ones are `close()`'d.

On get: driver echoes back current state.

**`kChorusPropertyMasterVolume` ('lbmv')** — get/set, `CFNumber` (Float32, 0.0–1.0).

**`kChorusPropertyMuteAll` ('lbmu')** — get/set, `CFBoolean`. When true, mix path zeros the ring writes.

**`kChorusPropertyTargetStats` ('lbst')** — get only, `CFArrayRef`.

```
{
  "uid"          : CFString
  "underruns"    : CFNumber (SInt64)
  "driftPpm"     : CFNumber (Float64)
  "lastError"    : CFString (empty if healthy)
}
```

**`kChorusPropertyTopologyVersion` ('lbtv')** — get only, `UInt32`. Monotonic counter. App attaches a property listener to detect driver-side topology changes.

**Memory rules:** when the app calls `AudioObjectGetPropertyData` and we return a `CFArrayRef`/`CFNumberRef`/`CFBooleanRef`, the caller (the HAL on the app's behalf) takes ownership and is responsible for `CFRelease`. We `CFRetain` (or create) before returning. Verify this against the HAL convention; if you find evidence we should not retain, update this section and add a comment in the code.

---

## §FILE_LAYOUT — what goes where

```
Chorus/
├── App.swift                          @main, MenuBarExtra wiring
├── Models/
│   ├── AudioDevice.swift              struct, transport detection
│   ├── Session.swift                  SessionTarget, chooseClock()
│   └── SessionController.swift        ObservableObject, the "brain"
├── Audio/
│   ├── DeviceMonitor.swift            HAL enumeration, hot-plug listener
│   ├── BluetoothMonitor.swift         IOBluetooth, classify()
│   └── DriverBridge.swift             custom property get/set
└── UI/
    ├── MenuContent.swift              top-level menu view
    └── DeviceRow.swift                per-device row
ChorusAudioDriver/
├── Plugin.cpp                         vtable, factory
├── Plugin.h
├── VirtualDevice.cpp                  property registry, mix loop
├── VirtualDevice.h
├── OutputTarget.cpp                   per-device IOProc + converter
├── OutputTarget.h
├── RingBuffer.h                       SPSC, header-only
├── DriftCompensator.h                 PI controller, header-only
├── DriftCompensator.cpp               (linker stub; everything inline)
└── Info.plist
Shared/
└── DriverProtocol.h                   custom selectors (C header, used by both)
```

Do not rearrange this layout without updating `xcodegen`'s `project.yml`.

---

## §HFP_DETECTION

A Bluetooth headset switches to HFP/SCO when an app opens its microphone (FaceTime, Teams, Zoom). In this mode, the audio device's nominal sample rate drops to 8000–16000 Hz mono. We refuse to open targets in this state.

```cpp
bool isHFPMode(AudioObjectID device) {
    double rate = readNominalRate(device);
    return rate > 0 && rate < 22050;
}
```

When `OutputTarget::open` returns false because of HFP, surface a user-visible message: "AirPods are in headset mode. Quit Zoom/Teams/etc. and try again."

A more sophisticated version would query `kAudioDevicePropertyDataSource` and check for `kAudioInputSource_BuiltInMic` patterns, but rate-based detection is correct in 99% of cases and much simpler.

---

## §AIRPOD_DETECTION

```swift
let isAirPods = (transport == .bluetooth || transport == .bluetoothLE)
    && (name.localizedCaseInsensitiveContains("AirPod")
        || name.localizedCaseInsensitiveContains("Beats")
        || name.localizedCaseInsensitiveContains("Powerbeats"))
```

Beats and Powerbeats use the same H1/H2 chip family and behave identically for our purposes. Match them too.

Do **not** match by vendor/product ID — Apple's BT vendor ID is shared with non-AirPods Apple devices (HomePod, Apple TV remote). Name-match is more reliable here.

---

## §LOGGING

Use `os.Logger` in Swift, `os_log` in C++ (via `<os/log.h>`).

```swift
private let log = Logger(subsystem: "so.sync.Chorus", category: "session")
log.info("Reconciling \(targets.count) targets")
```

```cpp
#include <os/log.h>
static os_log_t gLog = os_log_create("so.sync.Chorus", "driver");
os_log_info(gLog, "Driver initialized");
```

**Never `os_log` from the RT mix thread.** Buffer counters atomically; surface them via `kChorusPropertyTargetStats`.
