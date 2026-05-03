// ChorusAudioDriver/DriftCompensator.h
//
// PI controller on ring fill level. One instance per OutputTarget. Updated
// from that target's IOProc; the resulting rate ratio is applied to the
// AudioConverter's effective input sample rate to pull the clock toward the
// target fill.
//
// See 02_TASK_DETAILS.md §DRIFT for the math derivation.
//
// Constants are tuned for a ~5 ms IOProc cycle at 48 kHz with an 8192-frame
// ring. Retune if any of those change.

#ifndef CHORUS_DRIFT_COMPENSATOR_H
#define CHORUS_DRIFT_COMPENSATOR_H

#include <algorithm>
#include <cstdint>

namespace chorus {

class DriftCompensator {
public:
    // ratio returned is (1.0 + adjust), where adjust is clamped to +-50 ppm.
    // targetFill is the fill level we're trying to hold (kRingFrames / 2).
    static constexpr double kP         = 1.0e-7;
    static constexpr double kI         = 1.0e-9;
    static constexpr double kMaxPpm    = 50.0e-6;  // +-50 ppm hard cap
    static constexpr double kIntegralClamp = 1.0e9;

    void configure(uint32_t targetFill) noexcept {
        mTargetFill = double(targetFill);
        reset();
    }

    void reset() noexcept {
        mIntegral = 0.0;
        mLastRatio = 1.0;
    }

    // RT-safe. Feed in the currently-observed ring fill level and receive the
    // rate ratio to apply. Positive error (target - current) means the ring
    // is too empty, so we want input to slow down (ratio < 1.0), which we
    // achieve by *decreasing* the converter's effective input sample rate
    // relative to the source. See §DRIFT for the sign derivation.
    double update(uint64_t currentFill) noexcept {
        double error = double(int64_t(currentFill)) - mTargetFill;
        mIntegral = std::clamp(mIntegral + error, -kIntegralClamp, kIntegralClamp);
        double adjust = kP * error + kI * mIntegral;
        adjust = std::clamp(adjust, -kMaxPpm, kMaxPpm);
        mLastRatio = 1.0 + adjust;
        return mLastRatio;
    }

    double lastRatio() const noexcept { return mLastRatio; }
    double ppm() const noexcept { return (mLastRatio - 1.0) * 1.0e6; }

private:
    double mTargetFill = 0.0;
    double mIntegral   = 0.0;
    double mLastRatio  = 1.0;
};

} // namespace chorus

#endif // CHORUS_DRIFT_COMPENSATOR_H
