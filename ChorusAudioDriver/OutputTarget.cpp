// ChorusAudioDriver/OutputTarget.cpp
//
// See OutputTarget.h for thread model and contract.

#include "OutputTarget.h"

#include <algorithm>
#include <cmath>
#include <cstring>

#include <os/log.h>

namespace chorus {

namespace {

constexpr uint32_t kRingFrames = 8192;
constexpr uint32_t kMixChannels = 2;
constexpr double   kMinAcceptableRate = 22050.0; // below this we treat as HFP/SCO.
constexpr uint64_t kDriftUpdatePeriod = 8;       // update rate ratio every N IOProc cycles.

// Single driver-wide logger. Safe on control paths only; never called from
// runIO().
os_log_t& driverLog() {
    static os_log_t log = os_log_create("so.sync.Chorus", "driver");
    return log;
}

AudioStreamBasicDescription makeFloat32StereoASBD(double rate) {
    AudioStreamBasicDescription asbd{};
    asbd.mSampleRate = rate;
    asbd.mFormatID = kAudioFormatLinearPCM;
    asbd.mFormatFlags = kAudioFormatFlagIsFloat |
                        kAudioFormatFlagIsPacked |
                        kAudioFormatFlagsNativeEndian;
    asbd.mFramesPerPacket = 1;
    asbd.mChannelsPerFrame = kMixChannels;
    asbd.mBitsPerChannel = 32;
    asbd.mBytesPerFrame = asbd.mChannelsPerFrame * sizeof(Float32);
    asbd.mBytesPerPacket = asbd.mBytesPerFrame;
    return asbd;
}

double readNominalRate(AudioObjectID dev) {
    AudioObjectPropertyAddress addr{
        kAudioDevicePropertyNominalSampleRate,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    Float64 rate = 0.0;
    UInt32 size = sizeof(rate);
    OSStatus s = AudioObjectGetPropertyData(dev, &addr, 0, nullptr, &size, &rate);
    return s == noErr ? rate : 0.0;
}

AudioObjectID findDeviceByUID(const std::string& uid) {
    if (uid.empty()) return kAudioObjectUnknown;
    CFStringRef cfUID = CFStringCreateWithBytes(
        kCFAllocatorDefault,
        reinterpret_cast<const UInt8*>(uid.data()),
        CFIndex(uid.size()),
        kCFStringEncodingUTF8,
        false);
    if (!cfUID) return kAudioObjectUnknown;

    AudioValueTranslation trans{};
    AudioObjectID devID = kAudioObjectUnknown;
    trans.mInputData = &cfUID;
    trans.mInputDataSize = sizeof(cfUID);
    trans.mOutputData = &devID;
    trans.mOutputDataSize = sizeof(devID);

    AudioObjectPropertyAddress addr{
        kAudioHardwarePropertyDeviceForUID,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    UInt32 size = sizeof(trans);
    OSStatus s = AudioObjectGetPropertyData(
        kAudioObjectSystemObject, &addr, 0, nullptr, &size, &trans);
    CFRelease(cfUID);
    if (s != noErr) return kAudioObjectUnknown;
    return devID;
}

} // namespace

OutputTarget::OutputTarget() {
    mRing.configure(kRingFrames, kMixChannels);
    mDrift.configure(kRingFrames / 2);
    mConverterScratch.reserve(size_t(kRingFrames) * kMixChannels);
}

OutputTarget::~OutputTarget() {
    close();
}

bool OutputTarget::open() {
    if (mIsOpen.load(std::memory_order_acquire)) return true;

    if (!resolveDevice()) {
        mLastError = "Device not found for UID " + mUID;
        os_log_error(driverLog(), "OutputTarget::open - %{public}s", mLastError.c_str());
        return false;
    }
    if (!queryDeviceFormat()) {
        mLastError = "Device in HFP/SCO mode or rate unreadable";
        os_log_error(driverLog(), "OutputTarget::open - %{public}s", mLastError.c_str());
        return false;
    }
    if (!buildConverter()) {
        mLastError = "AudioConverterNew failed";
        return false;
    }

    mRing.reset();
    mDrift.reset();
    mDriftCycleCounter = 0;

    OSStatus s = AudioDeviceCreateIOProcID(mDeviceID, &OutputTarget::sIOProc, this, &mProcID);
    if (s != noErr || !mProcID) {
        mLastError = "AudioDeviceCreateIOProcID failed: " + std::to_string(s);
        os_log_error(driverLog(), "%{public}s", mLastError.c_str());
        if (mConverter) { AudioConverterDispose(mConverter); mConverter = nullptr; }
        return false;
    }

    s = AudioDeviceStart(mDeviceID, mProcID);
    if (s != noErr) {
        mLastError = "AudioDeviceStart failed: " + std::to_string(s);
        os_log_error(driverLog(), "%{public}s", mLastError.c_str());
        AudioDeviceDestroyIOProcID(mDeviceID, mProcID);
        mProcID = nullptr;
        AudioConverterDispose(mConverter);
        mConverter = nullptr;
        return false;
    }

    mStopped.store(false, std::memory_order_release);
    mIsOpen.store(true, std::memory_order_release);
    mLastError.clear();
    os_log_info(driverLog(),
                "OutputTarget opened uid=%{public}s rate=%f",
                mUID.c_str(), mDeviceFormat.sampleRate);
    return true;
}

void OutputTarget::close() {
    if (!mIsOpen.exchange(false, std::memory_order_acq_rel)) return;
    mStopped.store(true, std::memory_order_release);
    if (mProcID && mDeviceID != kAudioObjectUnknown) {
        AudioDeviceStop(mDeviceID, mProcID);
        AudioDeviceDestroyIOProcID(mDeviceID, mProcID);
    }
    mProcID = nullptr;
    if (mConverter) {
        AudioConverterDispose(mConverter);
        mConverter = nullptr;
    }
    mRing.reset();
    mDrift.reset();
}

bool OutputTarget::resolveDevice() {
    mDeviceID = findDeviceByUID(mUID);
    return mDeviceID != kAudioObjectUnknown;
}

bool OutputTarget::queryDeviceFormat() {
    double rate = readNominalRate(mDeviceID);
    if (rate <= 0.0) return false;
    if (rate < kMinAcceptableRate) return false; // §HFP_DETECTION
    mDeviceFormat.sampleRate = rate;
    mDeviceFormat.channels = kMixChannels;
    return true;
}

bool OutputTarget::buildConverter() {
    AudioStreamBasicDescription src = makeFloat32StereoASBD(mSourceFormat.sampleRate);
    AudioStreamBasicDescription dst = makeFloat32StereoASBD(mDeviceFormat.sampleRate);
    OSStatus s = AudioConverterNew(&src, &dst, &mConverter);
    if (s != noErr || !mConverter) return false;
    UInt32 complexity = kAudioConverterSampleRateConverterComplexity_Mastering;
    AudioConverterSetProperty(mConverter,
                              kAudioConverterSampleRateConverterComplexity,
                              sizeof(complexity),
                              &complexity);
    UInt32 quality = kAudioConverterQuality_High;
    AudioConverterSetProperty(mConverter,
                              kAudioConverterSampleRateConverterQuality,
                              sizeof(quality),
                              &quality);
    return true;
}

void OutputTarget::writeMixFrames(const float* interleaved,
                                  uint32_t frames,
                                  float masterGain) noexcept {
    if (!mIsOpen.load(std::memory_order_acquire)) return;
    float g = masterGain * mGain.load(std::memory_order_relaxed);
    if (g == 1.0f) {
        mRing.write(interleaved, frames);
        return;
    }
    if (g == 0.0f) {
        // Push silence so the consumer keeps a steady fill level.
        const uint32_t chunk = 512;
        float zeros[chunk * kMixChannels] = {};
        uint32_t remaining = frames;
        while (remaining > 0) {
            uint32_t n = std::min(remaining, chunk);
            mRing.write(zeros, n);
            remaining -= n;
        }
        return;
    }
    // Small-buffer scaled write. kMaxStackFrames tuned so the stack frame is
    // well under the RT stack budget (< 8 KB).
    constexpr uint32_t kMaxStackFrames = 512;
    float scaled[kMaxStackFrames * kMixChannels];
    uint32_t i = 0;
    while (i < frames) {
        uint32_t n = std::min(frames - i, kMaxStackFrames);
        for (uint32_t f = 0; f < n; ++f) {
            scaled[f * kMixChannels + 0] = interleaved[(i + f) * kMixChannels + 0] * g;
            scaled[f * kMixChannels + 1] = interleaved[(i + f) * kMixChannels + 1] * g;
        }
        mRing.write(scaled, n);
        i += n;
    }
}

// ---- IOProc / converter input plumbing ----

OSStatus OutputTarget::sIOProc(AudioObjectID /*device*/,
                               const AudioTimeStamp* /*now*/,
                               const AudioBufferList* /*inputData*/,
                               const AudioTimeStamp* /*inputTime*/,
                               AudioBufferList* outputData,
                               const AudioTimeStamp* /*outputTime*/,
                               void* refcon) {
    auto* self = static_cast<OutputTarget*>(refcon);
    if (!self || !outputData || outputData->mNumberBuffers == 0) return noErr;
    // Compute frames from first output buffer.
    AudioBuffer* b = &outputData->mBuffers[0];
    uint32_t channels = b->mNumberChannels > 0 ? b->mNumberChannels : kMixChannels;
    uint32_t bytesPerFrame = channels * sizeof(Float32);
    if (bytesPerFrame == 0) return noErr;
    uint32_t frames = b->mDataByteSize / bytesPerFrame;
    return self->runIO(outputData, frames);
}

OSStatus OutputTarget::runIO(AudioBufferList* outputData, uint32_t outputFrames) noexcept {
    if (mStopped.load(std::memory_order_acquire) || !mConverter) {
        // Zero-fill output to avoid playing garbage.
        for (UInt32 i = 0; i < outputData->mNumberBuffers; ++i) {
            std::memset(outputData->mBuffers[i].mData, 0, outputData->mBuffers[i].mDataByteSize);
        }
        return noErr;
    }

    // Drift update — throttle to once per kDriftUpdatePeriod cycles.
    //
    // Chorus-003: Apple does not expose a documented runtime-settable input
    // sample rate on AudioConverterRef (kAudioConverterCurrentInputSampleRate
    // is get-only). Applying the ratio requires either a periodic converter
    // rebuild or HAL-level clock-source controls. For now we run the PI
    // controller for observability (stats are surfaced via
    // kChorusPropertyTargetStats.driftPpm) but defer the actual rate-ratio
    // application. The spec's Phase-3 DoD ("5-minute playback stays in sync")
    // will require this to be implemented before Chorus is shippable.
    if ((mDriftCycleCounter++ & (kDriftUpdatePeriod - 1)) == 0) {
        uint64_t fill = mRing.readableFrames();
        (void)mDrift.update(fill);
    }

    // Drive the converter. It will call back sConverterInputProc to pull
    // source frames from our ring.
    UInt32 packets = outputFrames;
    OSStatus s = AudioConverterFillComplexBuffer(
        mConverter, &OutputTarget::sConverterInputProc, this,
        &packets, outputData, nullptr);
    if (s != noErr) {
        for (UInt32 i = 0; i < outputData->mNumberBuffers; ++i) {
            std::memset(outputData->mBuffers[i].mData, 0, outputData->mBuffers[i].mDataByteSize);
        }
    }
    return noErr;
}

OSStatus OutputTarget::sConverterInputProc(AudioConverterRef /*converter*/,
                                           UInt32* ioNumberDataPackets,
                                           AudioBufferList* ioData,
                                           AudioStreamPacketDescription** /*outDataPacketDescription*/,
                                           void* refcon) {
    auto* self = static_cast<OutputTarget*>(refcon);
    if (!self || !ioNumberDataPackets || !ioData) {
        if (ioNumberDataPackets) *ioNumberDataPackets = 0;
        return noErr;
    }
    UInt32 requested = *ioNumberDataPackets;
    // Cap by scratch capacity (configured in configure()).
    uint32_t cap = uint32_t(self->mConverterScratch.capacity()) / kMixChannels;
    if (cap == 0) {
        // Defensive; should never hit during normal op.
        *ioNumberDataPackets = 0;
        return noErr;
    }
    if (requested > cap) requested = cap;

    self->mConverterScratch.resize(size_t(requested) * kMixChannels);
    // RingBuffer::read always produces `requested` frames; on underrun the
    // tail is zero-filled and underrun counter incremented.
    self->mRing.read(self->mConverterScratch.data(), requested);

    ioData->mNumberBuffers = 1;
    ioData->mBuffers[0].mNumberChannels = kMixChannels;
    ioData->mBuffers[0].mDataByteSize = requested * kMixChannels * sizeof(float);
    ioData->mBuffers[0].mData = self->mConverterScratch.data();
    *ioNumberDataPackets = requested;
    return noErr;
}

} // namespace chorus
