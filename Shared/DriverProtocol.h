// Shared/DriverProtocol.h
//
// Custom Core Audio property selectors used between the Chorus app and the
// ChorusAudio HAL plugin. Pure C so both Swift (bridged) and C++ can consume
// it.
//
// All selectors live on the virtual device's global scope, main element.

#ifndef CHORUS_DRIVER_PROTOCOL_H
#define CHORUS_DRIVER_PROTOCOL_H

#include <CoreAudio/AudioHardwareBase.h>

#ifdef __cplusplus
extern "C" {
#endif

// The published UID of our virtual device. The app locates the driver by
// looking up a device with this UID via kAudioHardwarePropertyTranslateUIDToDevice.
#define kChorusVirtualDeviceUID CFSTR("ChorusVirtualDevice_v1")
#define kChorusVirtualDeviceName CFSTR("Chorus")
#define kChorusManufacturer CFSTR("sync.so")

// Custom selectors. FourCC codes chosen to start with "lb" so they never
// collide with any Apple selector.
//
// kChorusPropertyOutputTargets    CFArrayRef  (array of target descriptor dicts)
// kChorusPropertyMasterVolume     Float32     (0.0 - 1.0)
// kChorusPropertyMuteAll          UInt32      (0 or 1, boolean-ish per HAL convention)
// kChorusPropertyTargetStats      CFArrayRef  (array of stats dicts, read-only)
// kChorusPropertyTopologyVersion  UInt32      (monotonic, read-only)
//
// Declared as `static const UInt32` rather than an enum so Swift imports them
// as AudioObjectPropertySelector-compatible UInt32 constants.

static const AudioObjectPropertySelector kChorusPropertyOutputTargets   = 'lbtg';
static const AudioObjectPropertySelector kChorusPropertyMasterVolume    = 'lbmv';
static const AudioObjectPropertySelector kChorusPropertyMuteAll         = 'lbmu';
static const AudioObjectPropertySelector kChorusPropertyTargetStats     = 'lbst';
static const AudioObjectPropertySelector kChorusPropertyTopologyVersion = 'lbtv';

// Target descriptor keys (CFDictionary contents passed via kChorusPropertyOutputTargets).
#define kChorusTargetKeyUID      CFSTR("uid")
#define kChorusTargetKeyGain     CFSTR("gain")
#define kChorusTargetKeyIsClock  CFSTR("isClock")
#define kChorusTargetKeyFormat   CFSTR("format")
#define kChorusFormatKeyRate     CFSTR("sampleRate")
#define kChorusFormatKeyChannels CFSTR("channels")

// Stats dictionary keys (read back via kChorusPropertyTargetStats).
#define kChorusStatsKeyUID       CFSTR("uid")
#define kChorusStatsKeyUnderruns CFSTR("underruns")
#define kChorusStatsKeyDriftPpm  CFSTR("driftPpm")
#define kChorusStatsKeyLastError CFSTR("lastError")

#ifdef __cplusplus
}
#endif

#endif // CHORUS_DRIVER_PROTOCOL_H
