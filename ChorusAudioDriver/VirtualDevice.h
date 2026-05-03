// ChorusAudioDriver/VirtualDevice.h
//
// The singleton virtual device "Chorus" that macOS sees in System Settings →
// Sound → Output. Owns the property registry, the mix loop, and the (atomic)
// current set of OutputTargets.

#ifndef CHORUS_VIRTUAL_DEVICE_H
#define CHORUS_VIRTUAL_DEVICE_H

#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

#include <CoreAudio/AudioServerPlugIn.h>

#include "OutputTarget.h"

namespace chorus {

// Fixed AudioObjectIDs for our device tree. These are driver-local and not
// shared with any other plugin.
constexpr AudioObjectID kChorusDeviceID = 2;
constexpr AudioObjectID kChorusStreamID = 3;

struct TargetSet {
    std::vector<std::shared_ptr<OutputTarget>> targets;
};

class VirtualDevice {
public:
    VirtualDevice();
    ~VirtualDevice();

    static VirtualDevice& instance();

    // Lifecycle called from plugin driver-interface functions.
    void setHost(AudioServerPlugInHostRef host) { mHost = host; }
    AudioServerPlugInHostRef host() const { return mHost; }

    // StartIO / StopIO counter. IOProc wiring is inside the plugin entry; the
    // device just tracks whether we're "running".
    UInt32 incrementIOCount();
    UInt32 decrementIOCount();

    // ZeroTimeStamp math. RT-safe.
    OSStatus getZeroTimestamp(Float64& outSampleTime,
                              UInt64& outHostTime,
                              UInt64& outSeed) noexcept;

    // Property registry: handles both standard device/stream properties and
    // the Chorus custom selectors.
    bool     hasProperty(AudioObjectID obj,
                         pid_t client,
                         const AudioObjectPropertyAddress& addr) const;
    OSStatus isPropertySettable(AudioObjectID obj,
                                pid_t client,
                                const AudioObjectPropertyAddress& addr,
                                Boolean& outIsSettable) const;
    OSStatus getPropertyDataSize(AudioObjectID obj,
                                 pid_t client,
                                 const AudioObjectPropertyAddress& addr,
                                 UInt32 qualifierSize,
                                 const void* qualifier,
                                 UInt32& outSize) const;
    OSStatus getPropertyData(AudioObjectID obj,
                             pid_t client,
                             const AudioObjectPropertyAddress& addr,
                             UInt32 qualifierSize,
                             const void* qualifier,
                             UInt32 bufferSize,
                             UInt32& ioSize,
                             void* buffer) const;
    OSStatus setPropertyData(AudioObjectID obj,
                             pid_t client,
                             const AudioObjectPropertyAddress& addr,
                             UInt32 qualifierSize,
                             const void* qualifier,
                             UInt32 bufferSize,
                             const void* buffer);

    // Called from Plugin_DoIOOperation when operationID == WriteMix.
    OSStatus doWriteMix(const AudioServerPlugInIOCycleInfo& cycle,
                        UInt32 frames,
                        const void* buffer) noexcept;

    // Accessors used by Plugin.cpp for DeviceStart/Stop bookkeeping.
    AudioServerPlugInHostRef hostRef() const { return mHost; }

private:
    // Property plumbing.
    bool isKnownObject(AudioObjectID obj) const;
    OSStatus pluginPropertyData(pid_t client,
                                const AudioObjectPropertyAddress& addr,
                                UInt32 bufferSize, UInt32& ioSize, void* buffer) const;
    OSStatus devicePropertyData(pid_t client,
                                const AudioObjectPropertyAddress& addr,
                                UInt32 bufferSize, UInt32& ioSize, void* buffer) const;
    OSStatus streamPropertyData(pid_t client,
                                const AudioObjectPropertyAddress& addr,
                                UInt32 bufferSize, UInt32& ioSize, void* buffer) const;

    // Custom Chorus properties.
    OSStatus getCustomProperty(const AudioObjectPropertyAddress& addr,
                               UInt32 bufferSize, UInt32& ioSize, void* buffer) const;
    OSStatus setCustomProperty(const AudioObjectPropertyAddress& addr,
                               UInt32 bufferSize, const void* buffer);

    void applyTargetsFromCFArray(CFArrayRef array);
    void bumpTopology();
    void notifyTopologyChanged();

    // Only one global driver instance.
    AudioServerPlugInHostRef mHost{nullptr};

    // IO bookkeeping.
    std::atomic<UInt32> mIOCount{0};
    std::atomic<UInt64> mAnchorHostTime{0};
    std::atomic<UInt32> mTimestampSeed{1};

    // Swap of current target set. Accessed via std::atomic_load /
    // std::atomic_store (the C++17 shared_ptr atomic free functions, which
    // are lock-free on Apple's libc++). Both the mix thread and the control
    // thread read this.
    std::shared_ptr<TargetSet> mCurrent;
    // Topology monotonic counter and app-visible mirror.
    std::atomic<UInt32> mTopology{0};
    // Master volume and mute-all.
    std::atomic<float> mMasterVolume{1.0f};
    std::atomic<bool>  mMuted{false};

    // Control path serialisation (never held during RT).
    mutable std::mutex mControlMutex;
};

} // namespace chorus

#endif // CHORUS_VIRTUAL_DEVICE_H
