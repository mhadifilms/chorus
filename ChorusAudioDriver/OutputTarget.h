// ChorusAudioDriver/OutputTarget.h
//
// One OutputTarget per real downstream device. Owns:
//   * the underlying AudioDeviceID resolved from a UID,
//   * an AudioConverter sized to the device's native rate,
//   * a per-target SPSC RingBuffer,
//   * an AudioDeviceIOProc draining the ring through the converter,
//   * a DriftCompensator nudging the converter's effective input rate.
//
// Thread model:
//   * open() / close() run on the driver's control path (property setter).
//     Not RT-safe; allocations allowed here.
//   * writeMixFrames() is called from the WriteMix mix thread (RT).
//   * runIO() (the IOProc body) runs on the device's own RT thread.

#ifndef CHORUS_OUTPUT_TARGET_H
#define CHORUS_OUTPUT_TARGET_H

#include <atomic>
#include <cstdint>
#include <string>
#include <vector>

#include <CoreAudio/AudioServerPlugIn.h>
#include <CoreAudio/CoreAudio.h>
#include <AudioToolbox/AudioConverter.h>

#include "DriftCompensator.h"
#include "RingBuffer.h"

namespace chorus {

struct TargetFormat {
    double   sampleRate;
    uint32_t channels;
};

class OutputTarget {
public:
    OutputTarget();
    ~OutputTarget();

    OutputTarget(const OutputTarget&) = delete;
    OutputTarget& operator=(const OutputTarget&) = delete;

    // Configure intent; call before open().
    void setUID(std::string uid) { mUID = std::move(uid); }
    void setGain(float g) noexcept { mGain.store(g, std::memory_order_relaxed); }
    void setSourceFormat(double sampleRate, uint32_t channels) noexcept {
        mSourceFormat = {sampleRate, channels};
    }

    const std::string& uid() const noexcept { return mUID; }
    float gain() const noexcept { return mGain.load(std::memory_order_relaxed); }

    // Not RT. Resolves the device by UID, rejects HFP/SCO, builds the
    // converter, installs the IOProc, starts the device.
    bool open();

    // Not RT. Stops the device, tears down the IOProc and converter.
    void close();

    bool isOpen() const noexcept { return mIsOpen.load(std::memory_order_acquire); }

    // RT-safe. Called from WriteMix once per mix cycle for this target.
    // Applies combined master*per-target gain and pushes frames into the ring.
    void writeMixFrames(const float* interleaved, uint32_t frames, float masterGain) noexcept;

    // Stats surfaced via kChorusPropertyTargetStats.
    uint64_t underruns() const noexcept { return mRing.underrunCount(); }
    double   driftPpm() const noexcept { return mDrift.ppm(); }
    const std::string& lastError() const noexcept { return mLastError; }

private:
    static OSStatus sIOProc(AudioObjectID device,
                            const AudioTimeStamp* now,
                            const AudioBufferList* inputData,
                            const AudioTimeStamp* inputTime,
                            AudioBufferList* outputData,
                            const AudioTimeStamp* outputTime,
                            void* refcon);

    static OSStatus sConverterInputProc(AudioConverterRef converter,
                                        UInt32* ioNumberDataPackets,
                                        AudioBufferList* ioData,
                                        AudioStreamPacketDescription** outDataPacketDescription,
                                        void* refcon);

    // RT-safe body of the IOProc.
    OSStatus runIO(AudioBufferList* outputData, uint32_t outputFrames) noexcept;

    bool resolveDevice();
    bool queryDeviceFormat();
    bool buildConverter();

    std::string mUID;
    std::string mLastError;
    AudioObjectID mDeviceID{kAudioObjectUnknown};
    AudioDeviceIOProcID mProcID{nullptr};
    AudioConverterRef mConverter{nullptr};
    TargetFormat mSourceFormat{48000.0, 2};
    TargetFormat mDeviceFormat{48000.0, 2};

    std::atomic<float> mGain{1.0f};
    std::atomic<bool>  mIsOpen{false};
    std::atomic<bool>  mStopped{true};

    RingBuffer mRing;
    DriftCompensator mDrift;

    // Scratch buffer populated by sConverterInputProc from the ring.
    std::vector<float> mConverterScratch;
    // Drift update throttling.
    uint64_t mDriftCycleCounter = 0;
};

} // namespace chorus

#endif // CHORUS_OUTPUT_TARGET_H
