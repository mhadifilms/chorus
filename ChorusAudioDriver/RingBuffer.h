// ChorusAudioDriver/RingBuffer.h
//
// Lock-free single-producer / single-consumer ring buffer of interleaved
// Float32 stereo frames. The producer is the WriteMix mix thread; the
// consumer is the per-target IOProc.
//
// Invariants:
//   * mReadIdx and mWriteIdx are monotonically-increasing uint64_t; modulo
//     arithmetic happens at access time only.
//   * Producer: store mWriteIdx with release, load mReadIdx with acquire.
//   * Consumer: store mReadIdx with release, load mWriteIdx with acquire.
//   * Underrun (read more than available) zero-fills the tail. Never play
//     uninitialised memory.
//   * Overrun (write while full) drops new frames rather than blocking.
//   * reset() is non-RT (open/close only).

#ifndef CHORUS_RING_BUFFER_H
#define CHORUS_RING_BUFFER_H

#include <atomic>
#include <cstdint>
#include <cstring>
#include <vector>

namespace chorus {

class RingBuffer {
public:
    RingBuffer() = default;

    RingBuffer(const RingBuffer&) = delete;
    RingBuffer& operator=(const RingBuffer&) = delete;

    // Not RT-safe. Allocates mStorage. Call only from open() / close().
    void configure(uint32_t frames, uint32_t channels) {
        mCapacity = frames;
        mChannels = channels;
        mStorage.assign(size_t(frames) * channels, 0.0f);
        reset();
    }

    // Not RT-safe. Call only from open() / close().
    void reset() {
        auto w = mWriteIdx.load(std::memory_order_acquire);
        mReadIdx.store(w, std::memory_order_release);
        mUnderruns.store(0, std::memory_order_relaxed);
    }

    uint32_t capacityFrames() const noexcept { return mCapacity; }
    uint32_t channels() const noexcept { return mChannels; }

    // Available for the consumer (IOProc) to read right now.
    uint64_t readableFrames() const noexcept {
        auto w = mWriteIdx.load(std::memory_order_acquire);
        auto r = mReadIdx.load(std::memory_order_acquire);
        return w - r;
    }

    // Space left for the producer (mix thread) to write right now.
    uint64_t writableFrames() const noexcept {
        auto w = mWriteIdx.load(std::memory_order_acquire);
        auto r = mReadIdx.load(std::memory_order_acquire);
        return mCapacity - (w - r);
    }

    uint64_t underrunCount() const noexcept {
        return mUnderruns.load(std::memory_order_relaxed);
    }

    // RT-safe. Producer side.
    // Returns number of frames actually written. Anything over the available
    // space is dropped.
    uint32_t write(const float* src, uint32_t frames) noexcept {
        if (mCapacity == 0) return 0;
        auto w = mWriteIdx.load(std::memory_order_relaxed);
        auto r = mReadIdx.load(std::memory_order_acquire);
        uint64_t free = mCapacity - (w - r);
        uint32_t toWrite = (free < frames) ? uint32_t(free) : frames;
        if (toWrite == 0) return 0;

        const uint32_t ch = mChannels;
        uint32_t offset = uint32_t(w % mCapacity);
        uint32_t first = toWrite;
        if (offset + first > mCapacity) first = mCapacity - offset;
        std::memcpy(&mStorage[size_t(offset) * ch], src, size_t(first) * ch * sizeof(float));
        if (toWrite > first) {
            std::memcpy(&mStorage[0],
                        src + size_t(first) * ch,
                        size_t(toWrite - first) * ch * sizeof(float));
        }

        mWriteIdx.store(w + toWrite, std::memory_order_release);
        return toWrite;
    }

    // RT-safe. Consumer side. Reads up to `frames` frames into `dst`; on
    // underrun, the tail of `dst` is zero-filled and mUnderruns is bumped.
    // Returns the number of real (non-zero-fill) frames delivered.
    uint32_t read(float* dst, uint32_t frames) noexcept {
        if (mCapacity == 0) {
            std::memset(dst, 0, size_t(frames) * mChannels * sizeof(float));
            return 0;
        }
        auto r = mReadIdx.load(std::memory_order_relaxed);
        auto w = mWriteIdx.load(std::memory_order_acquire);
        uint64_t available = w - r;
        uint32_t toRead = (available < frames) ? uint32_t(available) : frames;

        const uint32_t ch = mChannels;
        if (toRead > 0) {
            uint32_t offset = uint32_t(r % mCapacity);
            uint32_t first = toRead;
            if (offset + first > mCapacity) first = mCapacity - offset;
            std::memcpy(dst, &mStorage[size_t(offset) * ch], size_t(first) * ch * sizeof(float));
            if (toRead > first) {
                std::memcpy(dst + size_t(first) * ch,
                            &mStorage[0],
                            size_t(toRead - first) * ch * sizeof(float));
            }
            mReadIdx.store(r + toRead, std::memory_order_release);
        }

        if (toRead < frames) {
            std::memset(dst + size_t(toRead) * ch,
                        0,
                        size_t(frames - toRead) * ch * sizeof(float));
            mUnderruns.fetch_add(1, std::memory_order_relaxed);
        }
        return toRead;
    }

private:
    std::vector<float> mStorage;
    uint32_t mCapacity = 0;
    uint32_t mChannels = 0;
    std::atomic<uint64_t> mWriteIdx{0};
    std::atomic<uint64_t> mReadIdx{0};
    std::atomic<uint64_t> mUnderruns{0};
};

} // namespace chorus

#endif // CHORUS_RING_BUFFER_H
