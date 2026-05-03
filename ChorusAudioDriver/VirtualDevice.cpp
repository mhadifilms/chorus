// ChorusAudioDriver/VirtualDevice.cpp
//
// Property registry, topology, and the WriteMix fan-out. Control path; RT
// safety applies to doWriteMix only.

#include "VirtualDevice.h"
#include "../Shared/DriverProtocol.h"

#include <algorithm>
#include <cstring>
#include <mach/mach_time.h>

#include <CoreFoundation/CoreFoundation.h>
#include <os/log.h>

namespace chorus {

namespace {

constexpr double   kFixedSampleRate = 48000.0;
constexpr uint32_t kMixChannels = 2;
constexpr uint32_t kRingFramesVD = 8192;

os_log_t& vdLog() {
    static os_log_t log = os_log_create("so.sync.Chorus", "virtualdev");
    return log;
}

const AudioObjectID kPluginID = kAudioObjectPlugInObject;

OSStatus returnCFStringCopy(CFStringRef src, UInt32 bufferSize, UInt32& ioSize, void* buffer) {
    if (bufferSize < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError;
    CFStringRef copy = src ? CFStringCreateCopy(kCFAllocatorDefault, src) : nullptr;
    *static_cast<CFStringRef*>(buffer) = copy;
    ioSize = sizeof(CFStringRef);
    return noErr;
}

OSStatus returnUInt32(UInt32 v, UInt32 bufferSize, UInt32& ioSize, void* buffer) {
    if (bufferSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
    *static_cast<UInt32*>(buffer) = v;
    ioSize = sizeof(UInt32);
    return noErr;
}

OSStatus returnFloat32(Float32 v, UInt32 bufferSize, UInt32& ioSize, void* buffer) {
    if (bufferSize < sizeof(Float32)) return kAudioHardwareBadPropertySizeError;
    *static_cast<Float32*>(buffer) = v;
    ioSize = sizeof(Float32);
    return noErr;
}

OSStatus returnFloat64(Float64 v, UInt32 bufferSize, UInt32& ioSize, void* buffer) {
    if (bufferSize < sizeof(Float64)) return kAudioHardwareBadPropertySizeError;
    *static_cast<Float64*>(buffer) = v;
    ioSize = sizeof(Float64);
    return noErr;
}

} // namespace

VirtualDevice& VirtualDevice::instance() {
    static VirtualDevice inst;
    return inst;
}

VirtualDevice::VirtualDevice() {
    auto empty = std::make_shared<TargetSet>();
    std::atomic_store_explicit(&mCurrent, empty, std::memory_order_release);
}

VirtualDevice::~VirtualDevice() {
    // Release any still-open targets.
    auto cur = std::atomic_load_explicit(&mCurrent, std::memory_order_acquire);
    std::atomic_store_explicit(&mCurrent,
                               std::shared_ptr<TargetSet>{},
                               std::memory_order_release);
    if (cur) {
        for (auto& t : cur->targets) t->close();
    }
}

UInt32 VirtualDevice::incrementIOCount() {
    auto prev = mIOCount.fetch_add(1, std::memory_order_acq_rel);
    if (prev == 0) {
        mAnchorHostTime.store(mach_absolute_time(), std::memory_order_release);
    }
    return prev + 1;
}

UInt32 VirtualDevice::decrementIOCount() {
    auto prev = mIOCount.fetch_sub(1, std::memory_order_acq_rel);
    if (prev == 0) {
        mIOCount.store(0, std::memory_order_release);
        return 0;
    }
    return prev - 1;
}

OSStatus VirtualDevice::getZeroTimestamp(Float64& outSampleTime,
                                         UInt64& outHostTime,
                                         UInt64& outSeed) noexcept {
    static mach_timebase_info_data_t tb = []{
        mach_timebase_info_data_t info{};
        mach_timebase_info(&info);
        return info;
    }();

    UInt64 anchor = mAnchorHostTime.load(std::memory_order_acquire);
    UInt64 now = mach_absolute_time();
    if (now < anchor) now = anchor;
    UInt64 elapsedNs = (now - anchor) * tb.numer / tb.denom;
    double elapsedSamples = (double(elapsedNs) / 1e9) * kFixedSampleRate;
    double cycles = std::floor(elapsedSamples / double(kRingFramesVD));
    double sampleTime = cycles * double(kRingFramesVD);
    UInt64 hostTime = anchor;
    if (sampleTime > 0.0) {
        double ns = (sampleTime / kFixedSampleRate) * 1e9;
        hostTime = anchor + UInt64(ns) * tb.denom / tb.numer;
    }
    outSampleTime = sampleTime;
    outHostTime = hostTime;
    outSeed = mTimestampSeed.load(std::memory_order_acquire);
    return noErr;
}

// --- Property registry ---

bool VirtualDevice::isKnownObject(AudioObjectID obj) const {
    return obj == kPluginID || obj == kChorusDeviceID || obj == kChorusStreamID;
}

bool VirtualDevice::hasProperty(AudioObjectID obj,
                                pid_t /*client*/,
                                const AudioObjectPropertyAddress& addr) const {
    if (!isKnownObject(obj)) return false;

    // Global to all objects.
    switch (addr.mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
        case kAudioObjectPropertyOwner:
        case kAudioObjectPropertyName:
        case kAudioObjectPropertyManufacturer:
        case kAudioObjectPropertyOwnedObjects:
            return true;
    }

    if (obj == kPluginID) {
        switch (addr.mSelector) {
            case kAudioPlugInPropertyDeviceList:
            case kAudioPlugInPropertyTranslateUIDToDevice:
            case kAudioPlugInPropertyResourceBundle:
                return true;
        }
    }

    if (obj == kChorusDeviceID) {
        switch (addr.mSelector) {
            case kAudioDevicePropertyDeviceUID:
            case kAudioDevicePropertyModelUID:
            case kAudioDevicePropertyTransportType:
            case kAudioObjectPropertyIdentify:
            case kAudioDevicePropertyDeviceIsAlive:
            case kAudioDevicePropertyDeviceIsRunning:
            case kAudioDevicePropertyLatency:
            case kAudioDevicePropertySafetyOffset:
            case kAudioDevicePropertyZeroTimeStampPeriod:
            case kAudioDevicePropertyIsHidden:
            case kAudioDevicePropertyStreams:
            case kAudioDevicePropertyNominalSampleRate:
            case kAudioDevicePropertyAvailableNominalSampleRates:
            case kAudioDevicePropertyPreferredChannelsForStereo:
            case kAudioDevicePropertyPreferredChannelLayout:
            case kAudioObjectPropertyControlList:
            case kChorusPropertyOutputTargets:
            case kChorusPropertyMasterVolume:
            case kChorusPropertyMuteAll:
            case kChorusPropertyTargetStats:
            case kChorusPropertyTopologyVersion:
                return true;
        }
    }

    if (obj == kChorusStreamID) {
        switch (addr.mSelector) {
            case kAudioStreamPropertyIsActive:
            case kAudioStreamPropertyDirection:
            case kAudioStreamPropertyTerminalType:
            case kAudioStreamPropertyStartingChannel:
            case kAudioStreamPropertyLatency:
            case kAudioStreamPropertyVirtualFormat:
            case kAudioStreamPropertyPhysicalFormat:
            case kAudioStreamPropertyAvailableVirtualFormats:
            case kAudioStreamPropertyAvailablePhysicalFormats:
                return true;
        }
    }
    return false;
}

OSStatus VirtualDevice::isPropertySettable(AudioObjectID obj,
                                           pid_t client,
                                           const AudioObjectPropertyAddress& addr,
                                           Boolean& outIsSettable) const {
    outIsSettable = false;
    if (!hasProperty(obj, client, addr)) return kAudioHardwareUnknownPropertyError;

    switch (addr.mSelector) {
        case kChorusPropertyOutputTargets:
        case kChorusPropertyMasterVolume:
        case kChorusPropertyMuteAll:
            outIsSettable = true;
            break;
        default:
            outIsSettable = false;
            break;
    }
    return noErr;
}

OSStatus VirtualDevice::getPropertyDataSize(AudioObjectID obj,
                                            pid_t client,
                                            const AudioObjectPropertyAddress& addr,
                                            UInt32 /*qs*/,
                                            const void* /*q*/,
                                            UInt32& outSize) const {
    if (!hasProperty(obj, client, addr)) return kAudioHardwareUnknownPropertyError;

    switch (addr.mSelector) {
        case kAudioObjectPropertyBaseClass:
        case kAudioObjectPropertyClass:
        case kAudioObjectPropertyOwner:
        case kAudioDevicePropertyTransportType:
        case kAudioDevicePropertyDeviceIsAlive:
        case kAudioDevicePropertyDeviceIsRunning:
        case kAudioDevicePropertyIsHidden:
        case kAudioDevicePropertyLatency:
        case kAudioDevicePropertySafetyOffset:
        case kAudioDevicePropertyZeroTimeStampPeriod:
        case kAudioObjectPropertyIdentify:
        case kAudioStreamPropertyIsActive:
        case kAudioStreamPropertyDirection:
        case kAudioStreamPropertyTerminalType:
        case kAudioStreamPropertyStartingChannel:
        // kAudioStreamPropertyLatency shares the same FourCC ('ltnc') as
        // kAudioDevicePropertyLatency; only list the latter once.
        case kChorusPropertyTopologyVersion:
        case kChorusPropertyMuteAll:
            outSize = sizeof(UInt32);
            return noErr;

        case kChorusPropertyMasterVolume:
            outSize = sizeof(Float32);
            return noErr;

        case kAudioDevicePropertyNominalSampleRate:
            outSize = sizeof(Float64);
            return noErr;

        case kAudioDevicePropertyAvailableNominalSampleRates:
            outSize = sizeof(AudioValueRange);
            return noErr;

        case kAudioObjectPropertyName:
        case kAudioObjectPropertyManufacturer:
        case kAudioDevicePropertyDeviceUID:
        case kAudioDevicePropertyModelUID:
            outSize = sizeof(CFStringRef);
            return noErr;

        case kAudioPlugInPropertyDeviceList:
            outSize = sizeof(AudioObjectID);
            return noErr;

        case kAudioPlugInPropertyTranslateUIDToDevice:
            outSize = sizeof(AudioObjectID);
            return noErr;

        case kAudioPlugInPropertyResourceBundle:
            outSize = sizeof(CFStringRef);
            return noErr;

        case kAudioDevicePropertyStreams:
            outSize = sizeof(AudioObjectID);
            return noErr;

        case kAudioObjectPropertyOwnedObjects:
            outSize = (obj == kChorusDeviceID) ? sizeof(AudioObjectID) : 0;
            return noErr;

        case kAudioObjectPropertyControlList:
            outSize = 0;
            return noErr;

        case kAudioDevicePropertyPreferredChannelsForStereo:
            outSize = 2 * sizeof(UInt32);
            return noErr;

        case kAudioDevicePropertyPreferredChannelLayout:
            outSize = offsetof(AudioChannelLayout, mChannelDescriptions) +
                      kMixChannels * sizeof(AudioChannelDescription);
            return noErr;

        case kAudioStreamPropertyVirtualFormat:
        case kAudioStreamPropertyPhysicalFormat:
            outSize = sizeof(AudioStreamBasicDescription);
            return noErr;

        case kAudioStreamPropertyAvailableVirtualFormats:
        case kAudioStreamPropertyAvailablePhysicalFormats:
            outSize = sizeof(AudioStreamRangedDescription);
            return noErr;

        case kChorusPropertyOutputTargets:
        case kChorusPropertyTargetStats:
            outSize = sizeof(CFArrayRef);
            return noErr;

        default:
            return kAudioHardwareUnknownPropertyError;
    }
}

OSStatus VirtualDevice::getPropertyData(AudioObjectID obj,
                                        pid_t client,
                                        const AudioObjectPropertyAddress& addr,
                                        UInt32 qualifierSize,
                                        const void* qualifier,
                                        UInt32 bufferSize,
                                        UInt32& ioSize,
                                        void* buffer) const {
    if (!hasProperty(obj, client, addr)) return kAudioHardwareUnknownPropertyError;

    // Plugin-level properties.
    if (obj == kPluginID) {
        switch (addr.mSelector) {
            case kAudioObjectPropertyBaseClass:
                return returnUInt32(kAudioObjectClassID, bufferSize, ioSize, buffer);
            case kAudioObjectPropertyClass:
                return returnUInt32(kAudioPlugInClassID, bufferSize, ioSize, buffer);
            case kAudioObjectPropertyOwner:
                return returnUInt32(kAudioObjectUnknown, bufferSize, ioSize, buffer);
            case kAudioObjectPropertyName:
                return returnCFStringCopy(CFSTR("ChorusAudioDriver"), bufferSize, ioSize, buffer);
            case kAudioObjectPropertyManufacturer:
                return returnCFStringCopy(kChorusManufacturer, bufferSize, ioSize, buffer);
            case kAudioObjectPropertyOwnedObjects: {
                if (bufferSize < sizeof(AudioObjectID)) {
                    ioSize = 0;
                    return noErr;
                }
                *static_cast<AudioObjectID*>(buffer) = kChorusDeviceID;
                ioSize = sizeof(AudioObjectID);
                return noErr;
            }
            case kAudioPlugInPropertyDeviceList: {
                if (bufferSize < sizeof(AudioObjectID)) {
                    ioSize = 0;
                    return noErr;
                }
                *static_cast<AudioObjectID*>(buffer) = kChorusDeviceID;
                ioSize = sizeof(AudioObjectID);
                return noErr;
            }
            case kAudioPlugInPropertyTranslateUIDToDevice: {
                if (qualifierSize != sizeof(CFStringRef) || qualifier == nullptr) {
                    return kAudioHardwareBadPropertySizeError;
                }
                CFStringRef requested = *reinterpret_cast<const CFStringRef*>(qualifier);
                AudioObjectID result = kAudioObjectUnknown;
                if (requested && CFStringCompare(requested, kChorusVirtualDeviceUID, 0) == kCFCompareEqualTo) {
                    result = kChorusDeviceID;
                }
                return returnUInt32(result, bufferSize, ioSize, buffer);
            }
            case kAudioPlugInPropertyResourceBundle:
                return returnCFStringCopy(CFSTR(""), bufferSize, ioSize, buffer);
        }
        return kAudioHardwareUnknownPropertyError;
    }

    // Device-level properties.
    if (obj == kChorusDeviceID) {
        switch (addr.mSelector) {
            case kAudioObjectPropertyBaseClass:
                return returnUInt32(kAudioObjectClassID, bufferSize, ioSize, buffer);
            case kAudioObjectPropertyClass:
                return returnUInt32(kAudioDeviceClassID, bufferSize, ioSize, buffer);
            case kAudioObjectPropertyOwner:
                return returnUInt32(kPluginID, bufferSize, ioSize, buffer);
            case kAudioObjectPropertyName:
                return returnCFStringCopy(kChorusVirtualDeviceName, bufferSize, ioSize, buffer);
            case kAudioObjectPropertyManufacturer:
                return returnCFStringCopy(kChorusManufacturer, bufferSize, ioSize, buffer);
            case kAudioDevicePropertyDeviceUID:
                return returnCFStringCopy(kChorusVirtualDeviceUID, bufferSize, ioSize, buffer);
            case kAudioDevicePropertyModelUID:
                return returnCFStringCopy(CFSTR("ChorusVirtualDeviceModel_v1"), bufferSize, ioSize, buffer);
            case kAudioDevicePropertyTransportType:
                return returnUInt32(kAudioDeviceTransportTypeVirtual, bufferSize, ioSize, buffer);
            case kAudioDevicePropertyDeviceIsAlive:
                return returnUInt32(1, bufferSize, ioSize, buffer);
            case kAudioDevicePropertyDeviceIsRunning:
                return returnUInt32(mIOCount.load() > 0 ? 1 : 0, bufferSize, ioSize, buffer);
            case kAudioDevicePropertyIsHidden:
                return returnUInt32(0, bufferSize, ioSize, buffer);
            case kAudioDevicePropertyLatency:
                return returnUInt32(0, bufferSize, ioSize, buffer);
            case kAudioDevicePropertySafetyOffset:
                return returnUInt32(0, bufferSize, ioSize, buffer);
            case kAudioDevicePropertyZeroTimeStampPeriod:
                return returnUInt32(kRingFramesVD, bufferSize, ioSize, buffer);
            case kAudioObjectPropertyIdentify:
                return returnUInt32(0, bufferSize, ioSize, buffer);
            case kAudioDevicePropertyNominalSampleRate:
                return returnFloat64(kFixedSampleRate, bufferSize, ioSize, buffer);
            case kAudioDevicePropertyAvailableNominalSampleRates: {
                if (bufferSize < sizeof(AudioValueRange)) {
                    ioSize = 0;
                    return noErr;
                }
                AudioValueRange r{kFixedSampleRate, kFixedSampleRate};
                std::memcpy(buffer, &r, sizeof(r));
                ioSize = sizeof(r);
                return noErr;
            }
            case kAudioDevicePropertyStreams: {
                if (bufferSize < sizeof(AudioObjectID)) {
                    ioSize = 0;
                    return noErr;
                }
                *static_cast<AudioObjectID*>(buffer) = kChorusStreamID;
                ioSize = sizeof(AudioObjectID);
                return noErr;
            }
            case kAudioObjectPropertyOwnedObjects: {
                if (bufferSize < sizeof(AudioObjectID)) {
                    ioSize = 0;
                    return noErr;
                }
                *static_cast<AudioObjectID*>(buffer) = kChorusStreamID;
                ioSize = sizeof(AudioObjectID);
                return noErr;
            }
            case kAudioObjectPropertyControlList:
                ioSize = 0;
                return noErr;
            case kAudioDevicePropertyPreferredChannelsForStereo: {
                if (bufferSize < 2 * sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
                UInt32* p = static_cast<UInt32*>(buffer);
                p[0] = 1; p[1] = 2;
                ioSize = 2 * sizeof(UInt32);
                return noErr;
            }
            case kAudioDevicePropertyPreferredChannelLayout: {
                size_t expected = offsetof(AudioChannelLayout, mChannelDescriptions) +
                                  kMixChannels * sizeof(AudioChannelDescription);
                if (bufferSize < expected) return kAudioHardwareBadPropertySizeError;
                auto* layout = static_cast<AudioChannelLayout*>(buffer);
                std::memset(layout, 0, expected);
                layout->mChannelLayoutTag = kAudioChannelLayoutTag_UseChannelDescriptions;
                layout->mNumberChannelDescriptions = kMixChannels;
                layout->mChannelDescriptions[0].mChannelLabel = kAudioChannelLabel_Left;
                layout->mChannelDescriptions[1].mChannelLabel = kAudioChannelLabel_Right;
                ioSize = UInt32(expected);
                return noErr;
            }
            case kChorusPropertyOutputTargets:
            case kChorusPropertyMasterVolume:
            case kChorusPropertyMuteAll:
            case kChorusPropertyTargetStats:
            case kChorusPropertyTopologyVersion:
                return getCustomProperty(addr, bufferSize, ioSize, buffer);
        }
        return kAudioHardwareUnknownPropertyError;
    }

    // Stream-level properties.
    if (obj == kChorusStreamID) {
        switch (addr.mSelector) {
            case kAudioObjectPropertyBaseClass:
                return returnUInt32(kAudioObjectClassID, bufferSize, ioSize, buffer);
            case kAudioObjectPropertyClass:
                return returnUInt32(kAudioStreamClassID, bufferSize, ioSize, buffer);
            case kAudioObjectPropertyOwner:
                return returnUInt32(kChorusDeviceID, bufferSize, ioSize, buffer);
            case kAudioObjectPropertyName:
                return returnCFStringCopy(CFSTR("Chorus Output"), bufferSize, ioSize, buffer);
            case kAudioObjectPropertyManufacturer:
                return returnCFStringCopy(kChorusManufacturer, bufferSize, ioSize, buffer);
            case kAudioStreamPropertyIsActive:
                return returnUInt32(1, bufferSize, ioSize, buffer);
            case kAudioStreamPropertyDirection:
                return returnUInt32(0, bufferSize, ioSize, buffer); // 0 = output
            case kAudioStreamPropertyTerminalType:
                return returnUInt32(kAudioStreamTerminalTypeSpeaker, bufferSize, ioSize, buffer);
            case kAudioStreamPropertyStartingChannel:
                return returnUInt32(1, bufferSize, ioSize, buffer);
            case kAudioStreamPropertyLatency:
                return returnUInt32(0, bufferSize, ioSize, buffer);
            case kAudioStreamPropertyVirtualFormat:
            case kAudioStreamPropertyPhysicalFormat: {
                if (bufferSize < sizeof(AudioStreamBasicDescription))
                    return kAudioHardwareBadPropertySizeError;
                auto* a = static_cast<AudioStreamBasicDescription*>(buffer);
                std::memset(a, 0, sizeof(*a));
                a->mSampleRate = kFixedSampleRate;
                a->mFormatID = kAudioFormatLinearPCM;
                a->mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagsNativeEndian |
                                  kAudioFormatFlagIsPacked;
                a->mBytesPerPacket = kMixChannels * sizeof(Float32);
                a->mFramesPerPacket = 1;
                a->mBytesPerFrame = a->mBytesPerPacket;
                a->mChannelsPerFrame = kMixChannels;
                a->mBitsPerChannel = 32;
                ioSize = sizeof(AudioStreamBasicDescription);
                return noErr;
            }
            case kAudioStreamPropertyAvailableVirtualFormats:
            case kAudioStreamPropertyAvailablePhysicalFormats: {
                if (bufferSize < sizeof(AudioStreamRangedDescription))
                    return kAudioHardwareBadPropertySizeError;
                auto* r = static_cast<AudioStreamRangedDescription*>(buffer);
                std::memset(r, 0, sizeof(*r));
                r->mFormat.mSampleRate = kFixedSampleRate;
                r->mFormat.mFormatID = kAudioFormatLinearPCM;
                r->mFormat.mFormatFlags = kAudioFormatFlagIsFloat |
                                          kAudioFormatFlagsNativeEndian |
                                          kAudioFormatFlagIsPacked;
                r->mFormat.mBytesPerPacket = kMixChannels * sizeof(Float32);
                r->mFormat.mFramesPerPacket = 1;
                r->mFormat.mBytesPerFrame = r->mFormat.mBytesPerPacket;
                r->mFormat.mChannelsPerFrame = kMixChannels;
                r->mFormat.mBitsPerChannel = 32;
                r->mSampleRateRange.mMinimum = kFixedSampleRate;
                r->mSampleRateRange.mMaximum = kFixedSampleRate;
                ioSize = sizeof(AudioStreamRangedDescription);
                return noErr;
            }
        }
        return kAudioHardwareUnknownPropertyError;
    }

    return kAudioHardwareUnknownPropertyError;
}

OSStatus VirtualDevice::setPropertyData(AudioObjectID obj,
                                        pid_t client,
                                        const AudioObjectPropertyAddress& addr,
                                        UInt32 /*qs*/,
                                        const void* /*q*/,
                                        UInt32 bufferSize,
                                        const void* buffer) {
    if (!hasProperty(obj, client, addr)) return kAudioHardwareUnknownPropertyError;
    if (obj != kChorusDeviceID) return kAudioHardwareUnsupportedOperationError;
    switch (addr.mSelector) {
        case kChorusPropertyOutputTargets:
        case kChorusPropertyMasterVolume:
        case kChorusPropertyMuteAll:
            return setCustomProperty(addr, bufferSize, buffer);
        default:
            return kAudioHardwareUnsupportedOperationError;
    }
}

// --- Custom properties ---

OSStatus VirtualDevice::getCustomProperty(const AudioObjectPropertyAddress& addr,
                                          UInt32 bufferSize,
                                          UInt32& ioSize,
                                          void* buffer) const {
    switch (addr.mSelector) {
        case kChorusPropertyMasterVolume:
            return returnFloat32(mMasterVolume.load(std::memory_order_relaxed),
                                 bufferSize, ioSize, buffer);
        case kChorusPropertyMuteAll:
            return returnUInt32(mMuted.load(std::memory_order_relaxed) ? 1 : 0,
                                bufferSize, ioSize, buffer);
        case kChorusPropertyTopologyVersion:
            return returnUInt32(mTopology.load(std::memory_order_acquire),
                                bufferSize, ioSize, buffer);
        case kChorusPropertyOutputTargets: {
            if (bufferSize < sizeof(CFArrayRef)) return kAudioHardwareBadPropertySizeError;
            CFMutableArrayRef arr = CFArrayCreateMutable(
                kCFAllocatorDefault, 0, &kCFTypeArrayCallBacks);
            auto cur = std::atomic_load_explicit(&mCurrent, std::memory_order_acquire);
            if (cur) {
                for (auto& t : cur->targets) {
                    CFMutableDictionaryRef d = CFDictionaryCreateMutable(
                        kCFAllocatorDefault, 4,
                        &kCFTypeDictionaryKeyCallBacks,
                        &kCFTypeDictionaryValueCallBacks);
                    CFStringRef uid = CFStringCreateWithCString(
                        kCFAllocatorDefault, t->uid().c_str(), kCFStringEncodingUTF8);
                    CFDictionarySetValue(d, kChorusTargetKeyUID, uid);
                    if (uid) CFRelease(uid);
                    Float32 g = t->gain();
                    CFNumberRef gn = CFNumberCreate(kCFAllocatorDefault, kCFNumberFloat32Type, &g);
                    CFDictionarySetValue(d, kChorusTargetKeyGain, gn);
                    if (gn) CFRelease(gn);
                    CFArrayAppendValue(arr, d);
                    CFRelease(d);
                }
            }
            *static_cast<CFArrayRef*>(buffer) = arr;
            ioSize = sizeof(CFArrayRef);
            return noErr;
        }
        case kChorusPropertyTargetStats: {
            if (bufferSize < sizeof(CFArrayRef)) return kAudioHardwareBadPropertySizeError;
            CFMutableArrayRef arr = CFArrayCreateMutable(
                kCFAllocatorDefault, 0, &kCFTypeArrayCallBacks);
            auto cur = std::atomic_load_explicit(&mCurrent, std::memory_order_acquire);
            if (cur) {
                for (auto& t : cur->targets) {
                    CFMutableDictionaryRef d = CFDictionaryCreateMutable(
                        kCFAllocatorDefault, 4,
                        &kCFTypeDictionaryKeyCallBacks,
                        &kCFTypeDictionaryValueCallBacks);
                    CFStringRef uid = CFStringCreateWithCString(
                        kCFAllocatorDefault, t->uid().c_str(), kCFStringEncodingUTF8);
                    CFDictionarySetValue(d, kChorusStatsKeyUID, uid);
                    if (uid) CFRelease(uid);
                    SInt64 under = SInt64(t->underruns());
                    CFNumberRef un = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt64Type, &under);
                    CFDictionarySetValue(d, kChorusStatsKeyUnderruns, un);
                    if (un) CFRelease(un);
                    Float64 drift = t->driftPpm();
                    CFNumberRef dp = CFNumberCreate(kCFAllocatorDefault, kCFNumberFloat64Type, &drift);
                    CFDictionarySetValue(d, kChorusStatsKeyDriftPpm, dp);
                    if (dp) CFRelease(dp);
                    CFStringRef err = CFStringCreateWithCString(
                        kCFAllocatorDefault, t->lastError().c_str(), kCFStringEncodingUTF8);
                    CFDictionarySetValue(d, kChorusStatsKeyLastError, err);
                    if (err) CFRelease(err);
                    CFArrayAppendValue(arr, d);
                    CFRelease(d);
                }
            }
            *static_cast<CFArrayRef*>(buffer) = arr;
            ioSize = sizeof(CFArrayRef);
            return noErr;
        }
    }
    return kAudioHardwareUnknownPropertyError;
}

OSStatus VirtualDevice::setCustomProperty(const AudioObjectPropertyAddress& addr,
                                          UInt32 bufferSize,
                                          const void* buffer) {
    switch (addr.mSelector) {
        case kChorusPropertyMasterVolume: {
            if (bufferSize < sizeof(Float32)) return kAudioHardwareBadPropertySizeError;
            Float32 v = *static_cast<const Float32*>(buffer);
            if (v < 0.0f) v = 0.0f;
            if (v > 1.0f) v = 1.0f;
            mMasterVolume.store(v, std::memory_order_release);
            return noErr;
        }
        case kChorusPropertyMuteAll: {
            if (bufferSize < sizeof(UInt32)) return kAudioHardwareBadPropertySizeError;
            UInt32 v = *static_cast<const UInt32*>(buffer);
            mMuted.store(v != 0, std::memory_order_release);
            return noErr;
        }
        case kChorusPropertyOutputTargets: {
            if (bufferSize < sizeof(CFArrayRef)) return kAudioHardwareBadPropertySizeError;
            CFArrayRef arr = *static_cast<const CFArrayRef*>(buffer);
            if (!arr) return kAudioHardwareIllegalOperationError;
            applyTargetsFromCFArray(arr);
            return noErr;
        }
    }
    return kAudioHardwareUnknownPropertyError;
}

void VirtualDevice::applyTargetsFromCFArray(CFArrayRef array) {
    std::lock_guard<std::mutex> lock(mControlMutex);

    auto cur = std::atomic_load_explicit(&mCurrent, std::memory_order_acquire);
    auto next = std::make_shared<TargetSet>();

    CFIndex count = CFArrayGetCount(array);
    next->targets.reserve(size_t(count));

    // We reuse OutputTarget objects when UIDs match between the old and new
    // set, so a no-op routing change doesn't audibly glitch. See
    // §PROPERTY_PROTOCOL.
    auto findExisting = [&](const std::string& uid) -> std::shared_ptr<OutputTarget> {
        if (!cur) return nullptr;
        for (auto& t : cur->targets) {
            if (t->uid() == uid) return t;
        }
        return nullptr;
    };

    for (CFIndex i = 0; i < count; ++i) {
        CFDictionaryRef d = CFDictionaryRef(CFArrayGetValueAtIndex(array, i));
        if (!d || CFGetTypeID(d) != CFDictionaryGetTypeID()) continue;
        CFStringRef uidStr = CFStringRef(CFDictionaryGetValue(d, kChorusTargetKeyUID));
        if (!uidStr || CFGetTypeID(uidStr) != CFStringGetTypeID()) continue;
        char buf[256];
        if (!CFStringGetCString(uidStr, buf, sizeof(buf), kCFStringEncodingUTF8)) continue;
        std::string uid(buf);

        float gain = 1.0f;
        if (CFNumberRef g = (CFNumberRef)CFDictionaryGetValue(d, kChorusTargetKeyGain)) {
            Float32 fg = 1.0f;
            if (CFNumberGetValue(g, kCFNumberFloat32Type, &fg)) gain = fg;
        }

        auto t = findExisting(uid);
        if (!t) {
            t = std::make_shared<OutputTarget>();
            t->setUID(uid);
            t->setSourceFormat(kFixedSampleRate, kMixChannels);
            t->setGain(gain);
            if (!t->open()) {
                os_log_error(vdLog(),
                             "applyTargetsFromCFArray: open failed for %{public}s: %{public}s",
                             uid.c_str(), t->lastError().c_str());
                // Skip this target; surface via stats.
                continue;
            }
        } else {
            t->setGain(gain);
        }
        next->targets.push_back(t);
    }

    // Close any previous target not carried forward.
    if (cur) {
        for (auto& old : cur->targets) {
            bool kept = false;
            for (auto& n : next->targets) {
                if (n.get() == old.get()) { kept = true; break; }
            }
            if (!kept) old->close();
        }
    }

    std::atomic_store_explicit(&mCurrent, next, std::memory_order_release);
    bumpTopology();
    notifyTopologyChanged();
}

void VirtualDevice::bumpTopology() {
    mTopology.fetch_add(1, std::memory_order_acq_rel);
}

void VirtualDevice::notifyTopologyChanged() {
    if (!mHost) return;
    AudioObjectPropertyAddress addr{
        kChorusPropertyTopologyVersion,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    mHost->PropertiesChanged(mHost, kChorusDeviceID, 1, &addr);
}

// --- WriteMix (RT) ---

OSStatus VirtualDevice::doWriteMix(const AudioServerPlugInIOCycleInfo& /*cycle*/,
                                   UInt32 frames,
                                   const void* buffer) noexcept {
    // Load the current target set. std::atomic_load on shared_ptr is
    // lock-free on Apple's libc++ (AArch64/x86_64). Deprecated in C++20 but
    // still supported; upgrade when we bump the driver to C++20.
    auto cur = std::atomic_load_explicit(&mCurrent, std::memory_order_acquire);
    if (!cur || cur->targets.empty()) return noErr;

    float master = mMasterVolume.load(std::memory_order_relaxed);
    if (mMuted.load(std::memory_order_relaxed)) master = 0.0f;
    const float* interleaved = static_cast<const float*>(buffer);

    for (auto& t : cur->targets) {
        t->writeMixFrames(interleaved, frames, master);
    }
    return noErr;
}

} // namespace chorus
