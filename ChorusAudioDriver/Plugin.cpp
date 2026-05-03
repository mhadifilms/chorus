// ChorusAudioDriver/Plugin.cpp
//
// AudioServerPlugIn entry point + full vtable. Most members are thin
// wrappers around VirtualDevice. See 02_TASK_DETAILS.md §VTABLE for the
// per-method contract.

#include "Plugin.h"
#include "VirtualDevice.h"

#include <atomic>
#include <cstring>
#include <new>

#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreFoundation/CoreFoundation.h>
#include <os/log.h>

using chorus::VirtualDevice;

namespace {

os_log_t& pluginLog() {
    static os_log_t log = os_log_create("so.sync.Chorus", "plugin");
    return log;
}

// Single global plugin instance with C-style vtable.
struct PluginState {
    AudioServerPlugInDriverInterface interface{};
    AudioServerPlugInDriverInterface* interfacePtr;
    std::atomic<ULONG> refCount{1};
};

PluginState gPlugin;

// Forward declarations for every interface method.
HRESULT      Plugin_QueryInterface(void* driver, REFIID iid, LPVOID* outInterface);
ULONG        Plugin_AddRef(void* driver);
ULONG        Plugin_Release(void* driver);
OSStatus     Plugin_Initialize(AudioServerPlugInDriverRef driver,
                               AudioServerPlugInHostRef host);
OSStatus     Plugin_CreateDevice(AudioServerPlugInDriverRef driver,
                                 CFDictionaryRef description,
                                 const AudioServerPlugInClientInfo* clientInfo,
                                 AudioObjectID* outDeviceObjectID);
OSStatus     Plugin_DestroyDevice(AudioServerPlugInDriverRef driver,
                                  AudioObjectID deviceObjectID);
OSStatus     Plugin_AddDeviceClient(AudioServerPlugInDriverRef driver,
                                    AudioObjectID deviceObjectID,
                                    const AudioServerPlugInClientInfo* clientInfo);
OSStatus     Plugin_RemoveDeviceClient(AudioServerPlugInDriverRef driver,
                                       AudioObjectID deviceObjectID,
                                       const AudioServerPlugInClientInfo* clientInfo);
OSStatus     Plugin_PerformDeviceConfigurationChange(AudioServerPlugInDriverRef driver,
                                                     AudioObjectID deviceObjectID,
                                                     UInt64 changeAction,
                                                     void* changeInfo);
OSStatus     Plugin_AbortDeviceConfigurationChange(AudioServerPlugInDriverRef driver,
                                                   AudioObjectID deviceObjectID,
                                                   UInt64 changeAction,
                                                   void* changeInfo);
Boolean      Plugin_HasProperty(AudioServerPlugInDriverRef driver,
                                AudioObjectID objectID,
                                pid_t clientPID,
                                const AudioObjectPropertyAddress* address);
OSStatus     Plugin_IsPropertySettable(AudioServerPlugInDriverRef driver,
                                       AudioObjectID objectID,
                                       pid_t clientPID,
                                       const AudioObjectPropertyAddress* address,
                                       Boolean* outIsSettable);
OSStatus     Plugin_GetPropertyDataSize(AudioServerPlugInDriverRef driver,
                                        AudioObjectID objectID,
                                        pid_t clientPID,
                                        const AudioObjectPropertyAddress* address,
                                        UInt32 qualifierDataSize,
                                        const void* qualifierData,
                                        UInt32* outDataSize);
OSStatus     Plugin_GetPropertyData(AudioServerPlugInDriverRef driver,
                                    AudioObjectID objectID,
                                    pid_t clientPID,
                                    const AudioObjectPropertyAddress* address,
                                    UInt32 qualifierDataSize,
                                    const void* qualifierData,
                                    UInt32 inDataSize,
                                    UInt32* outDataSize,
                                    void* outData);
OSStatus     Plugin_SetPropertyData(AudioServerPlugInDriverRef driver,
                                    AudioObjectID objectID,
                                    pid_t clientPID,
                                    const AudioObjectPropertyAddress* address,
                                    UInt32 qualifierDataSize,
                                    const void* qualifierData,
                                    UInt32 inDataSize,
                                    const void* inData);
OSStatus     Plugin_StartIO(AudioServerPlugInDriverRef driver,
                            AudioObjectID deviceObjectID,
                            UInt32 clientID);
OSStatus     Plugin_StopIO(AudioServerPlugInDriverRef driver,
                           AudioObjectID deviceObjectID,
                           UInt32 clientID);
OSStatus     Plugin_GetZeroTimeStamp(AudioServerPlugInDriverRef driver,
                                     AudioObjectID deviceObjectID,
                                     UInt32 clientID,
                                     Float64* outSampleTime,
                                     UInt64* outHostTime,
                                     UInt64* outSeed);
OSStatus     Plugin_WillDoIOOperation(AudioServerPlugInDriverRef driver,
                                      AudioObjectID deviceObjectID,
                                      UInt32 clientID,
                                      UInt32 operationID,
                                      Boolean* outWillDo,
                                      Boolean* outWillDoInPlace);
OSStatus     Plugin_BeginIOOperation(AudioServerPlugInDriverRef driver,
                                     AudioObjectID deviceObjectID,
                                     UInt32 clientID,
                                     UInt32 operationID,
                                     UInt32 ioBufferFrameSize,
                                     const AudioServerPlugInIOCycleInfo* ioCycleInfo);
OSStatus     Plugin_DoIOOperation(AudioServerPlugInDriverRef driver,
                                  AudioObjectID deviceObjectID,
                                  AudioObjectID streamObjectID,
                                  UInt32 clientID,
                                  UInt32 operationID,
                                  UInt32 ioBufferFrameSize,
                                  const AudioServerPlugInIOCycleInfo* ioCycleInfo,
                                  void* ioMainBuffer,
                                  void* ioSecondaryBuffer);
OSStatus     Plugin_EndIOOperation(AudioServerPlugInDriverRef driver,
                                   AudioObjectID deviceObjectID,
                                   UInt32 clientID,
                                   UInt32 operationID,
                                   UInt32 ioBufferFrameSize,
                                   const AudioServerPlugInIOCycleInfo* ioCycleInfo);

void buildVtable() {
    auto& vt = gPlugin.interface;
    std::memset(&vt, 0, sizeof(vt));
    vt._reserved = nullptr;
    vt.QueryInterface                    = Plugin_QueryInterface;
    vt.AddRef                            = Plugin_AddRef;
    vt.Release                           = Plugin_Release;
    vt.Initialize                        = Plugin_Initialize;
    vt.CreateDevice                      = Plugin_CreateDevice;
    vt.DestroyDevice                     = Plugin_DestroyDevice;
    vt.AddDeviceClient                   = Plugin_AddDeviceClient;
    vt.RemoveDeviceClient                = Plugin_RemoveDeviceClient;
    vt.PerformDeviceConfigurationChange  = Plugin_PerformDeviceConfigurationChange;
    vt.AbortDeviceConfigurationChange    = Plugin_AbortDeviceConfigurationChange;
    vt.HasProperty                       = Plugin_HasProperty;
    vt.IsPropertySettable                = Plugin_IsPropertySettable;
    vt.GetPropertyDataSize               = Plugin_GetPropertyDataSize;
    vt.GetPropertyData                   = Plugin_GetPropertyData;
    vt.SetPropertyData                   = Plugin_SetPropertyData;
    vt.StartIO                           = Plugin_StartIO;
    vt.StopIO                            = Plugin_StopIO;
    vt.GetZeroTimeStamp                  = Plugin_GetZeroTimeStamp;
    vt.WillDoIOOperation                 = Plugin_WillDoIOOperation;
    vt.BeginIOOperation                  = Plugin_BeginIOOperation;
    vt.DoIOOperation                     = Plugin_DoIOOperation;
    vt.EndIOOperation                    = Plugin_EndIOOperation;
    gPlugin.interfacePtr = &vt;
}

} // namespace

// --- Factory, exported per Info.plist / CFPlugInFactories key ---

extern "C" void* ChorusAudioDriverFactory(CFAllocatorRef /*allocator*/,
                                          CFUUIDRef typeUUID) {
    if (!typeUUID) return nullptr;
    CFUUIDRef audioServerUUID = CFUUIDGetConstantUUIDWithBytes(
        nullptr,
        0x44, 0x3A, 0xBA, 0xB8, 0xE7, 0xB3, 0x49, 0x1A,
        0xB9, 0x85, 0xBE, 0xB9, 0x18, 0x70, 0x30, 0xDB);
    if (!CFEqual(typeUUID, audioServerUUID)) {
        return nullptr;
    }
    static std::atomic<bool> built{false};
    bool expected = false;
    if (built.compare_exchange_strong(expected, true)) {
        buildVtable();
    }
    gPlugin.refCount.fetch_add(1, std::memory_order_acq_rel);
    // What we return is a pointer to a pointer to the interface (CoreFoundation
    // plugin convention). Give them &interfacePtr.
    return &gPlugin.interfacePtr;
}

namespace {

HRESULT Plugin_QueryInterface(void* /*driver*/, REFIID iid, LPVOID* outInterface) {
    if (!outInterface) return E_POINTER;
    CFUUIDRef requested = CFUUIDCreateFromUUIDBytes(kCFAllocatorDefault, iid);
    CFUUIDRef iunknown = CFUUIDCreateFromString(
        kCFAllocatorDefault, CFSTR("00000000-0000-0000-C000-000000000046"));
    CFUUIDRef pluginIf = kAudioServerPlugInDriverInterfaceUUID
        ? kAudioServerPlugInDriverInterfaceUUID
        : nullptr;

    HRESULT status = E_NOINTERFACE;
    if (requested && iunknown && CFEqual(requested, iunknown)) status = S_OK;
    if (requested && pluginIf && CFEqual(requested, pluginIf)) status = S_OK;

    if (requested) CFRelease(requested);
    if (iunknown) CFRelease(iunknown);

    if (status == S_OK) {
        gPlugin.refCount.fetch_add(1, std::memory_order_acq_rel);
        *outInterface = &gPlugin.interfacePtr;
    } else {
        *outInterface = nullptr;
    }
    return status;
}

ULONG Plugin_AddRef(void* /*driver*/) {
    return gPlugin.refCount.fetch_add(1, std::memory_order_acq_rel) + 1;
}

ULONG Plugin_Release(void* /*driver*/) {
    auto prev = gPlugin.refCount.fetch_sub(1, std::memory_order_acq_rel);
    return prev - 1;
}

OSStatus Plugin_Initialize(AudioServerPlugInDriverRef /*driver*/,
                           AudioServerPlugInHostRef host) {
    os_log_info(pluginLog(), "Plugin_Initialize");
    VirtualDevice::instance().setHost(host);
    return noErr;
}

OSStatus Plugin_CreateDevice(AudioServerPlugInDriverRef,
                             CFDictionaryRef,
                             const AudioServerPlugInClientInfo*,
                             AudioObjectID*) {
    return kAudioHardwareUnsupportedOperationError;
}

OSStatus Plugin_DestroyDevice(AudioServerPlugInDriverRef, AudioObjectID) {
    return kAudioHardwareUnsupportedOperationError;
}

OSStatus Plugin_AddDeviceClient(AudioServerPlugInDriverRef,
                                AudioObjectID,
                                const AudioServerPlugInClientInfo*) {
    return noErr;
}

OSStatus Plugin_RemoveDeviceClient(AudioServerPlugInDriverRef,
                                   AudioObjectID,
                                   const AudioServerPlugInClientInfo*) {
    return noErr;
}

OSStatus Plugin_PerformDeviceConfigurationChange(AudioServerPlugInDriverRef,
                                                 AudioObjectID,
                                                 UInt64,
                                                 void*) {
    return noErr;
}

OSStatus Plugin_AbortDeviceConfigurationChange(AudioServerPlugInDriverRef,
                                               AudioObjectID,
                                               UInt64,
                                               void*) {
    return noErr;
}

Boolean Plugin_HasProperty(AudioServerPlugInDriverRef /*driver*/,
                           AudioObjectID objectID,
                           pid_t clientPID,
                           const AudioObjectPropertyAddress* address) {
    if (!address) return false;
    return VirtualDevice::instance().hasProperty(objectID, clientPID, *address);
}

OSStatus Plugin_IsPropertySettable(AudioServerPlugInDriverRef /*driver*/,
                                   AudioObjectID objectID,
                                   pid_t clientPID,
                                   const AudioObjectPropertyAddress* address,
                                   Boolean* outIsSettable) {
    if (!address || !outIsSettable) return kAudioHardwareIllegalOperationError;
    return VirtualDevice::instance().isPropertySettable(objectID, clientPID, *address,
                                                        *outIsSettable);
}

OSStatus Plugin_GetPropertyDataSize(AudioServerPlugInDriverRef /*driver*/,
                                    AudioObjectID objectID,
                                    pid_t clientPID,
                                    const AudioObjectPropertyAddress* address,
                                    UInt32 qualifierDataSize,
                                    const void* qualifierData,
                                    UInt32* outDataSize) {
    if (!address || !outDataSize) return kAudioHardwareIllegalOperationError;
    return VirtualDevice::instance().getPropertyDataSize(
        objectID, clientPID, *address, qualifierDataSize, qualifierData, *outDataSize);
}

OSStatus Plugin_GetPropertyData(AudioServerPlugInDriverRef /*driver*/,
                                AudioObjectID objectID,
                                pid_t clientPID,
                                const AudioObjectPropertyAddress* address,
                                UInt32 qualifierDataSize,
                                const void* qualifierData,
                                UInt32 inDataSize,
                                UInt32* outDataSize,
                                void* outData) {
    if (!address || !outDataSize) return kAudioHardwareIllegalOperationError;
    return VirtualDevice::instance().getPropertyData(
        objectID, clientPID, *address, qualifierDataSize, qualifierData,
        inDataSize, *outDataSize, outData);
}

OSStatus Plugin_SetPropertyData(AudioServerPlugInDriverRef /*driver*/,
                                AudioObjectID objectID,
                                pid_t clientPID,
                                const AudioObjectPropertyAddress* address,
                                UInt32 qualifierDataSize,
                                const void* qualifierData,
                                UInt32 inDataSize,
                                const void* inData) {
    if (!address) return kAudioHardwareIllegalOperationError;
    return VirtualDevice::instance().setPropertyData(
        objectID, clientPID, *address, qualifierDataSize, qualifierData,
        inDataSize, inData);
}

OSStatus Plugin_StartIO(AudioServerPlugInDriverRef /*driver*/,
                        AudioObjectID /*deviceObjectID*/,
                        UInt32 /*clientID*/) {
    os_log_info(pluginLog(), "Plugin_StartIO");
    VirtualDevice::instance().incrementIOCount();
    return noErr;
}

OSStatus Plugin_StopIO(AudioServerPlugInDriverRef /*driver*/,
                       AudioObjectID /*deviceObjectID*/,
                       UInt32 /*clientID*/) {
    os_log_info(pluginLog(), "Plugin_StopIO");
    VirtualDevice::instance().decrementIOCount();
    return noErr;
}

OSStatus Plugin_GetZeroTimeStamp(AudioServerPlugInDriverRef /*driver*/,
                                 AudioObjectID /*deviceObjectID*/,
                                 UInt32 /*clientID*/,
                                 Float64* outSampleTime,
                                 UInt64* outHostTime,
                                 UInt64* outSeed) {
    if (!outSampleTime || !outHostTime || !outSeed) {
        return kAudioHardwareIllegalOperationError;
    }
    return VirtualDevice::instance().getZeroTimestamp(*outSampleTime, *outHostTime, *outSeed);
}

OSStatus Plugin_WillDoIOOperation(AudioServerPlugInDriverRef /*driver*/,
                                  AudioObjectID /*deviceObjectID*/,
                                  UInt32 /*clientID*/,
                                  UInt32 operationID,
                                  Boolean* outWillDo,
                                  Boolean* outWillDoInPlace) {
    if (outWillDo)        *outWillDo = (operationID == kAudioServerPlugInIOOperationWriteMix);
    if (outWillDoInPlace) *outWillDoInPlace = true;
    return noErr;
}

OSStatus Plugin_BeginIOOperation(AudioServerPlugInDriverRef,
                                 AudioObjectID,
                                 UInt32,
                                 UInt32,
                                 UInt32,
                                 const AudioServerPlugInIOCycleInfo*) {
    return noErr;
}

OSStatus Plugin_DoIOOperation(AudioServerPlugInDriverRef /*driver*/,
                              AudioObjectID /*deviceObjectID*/,
                              AudioObjectID /*streamObjectID*/,
                              UInt32 /*clientID*/,
                              UInt32 operationID,
                              UInt32 ioBufferFrameSize,
                              const AudioServerPlugInIOCycleInfo* ioCycleInfo,
                              void* ioMainBuffer,
                              void* /*ioSecondaryBuffer*/) {
    if (operationID != kAudioServerPlugInIOOperationWriteMix) return noErr;
    if (!ioCycleInfo || !ioMainBuffer) return noErr;
    return VirtualDevice::instance().doWriteMix(*ioCycleInfo, ioBufferFrameSize, ioMainBuffer);
}

OSStatus Plugin_EndIOOperation(AudioServerPlugInDriverRef,
                               AudioObjectID,
                               UInt32,
                               UInt32,
                               UInt32,
                               const AudioServerPlugInIOCycleInfo*) {
    return noErr;
}

} // namespace
