// Tests/DriverTests/DriftCompensatorTests.mm

#import <XCTest/XCTest.h>
#import <vector>
#import "../../ChorusAudioDriver/DriftCompensator.h"
#import "../../ChorusAudioDriver/OutputTarget.h"

using chorus::DriftCompensator;
using chorus::OutputTarget;

@interface DriftCompensatorTests : XCTestCase
@end

@implementation DriftCompensatorTests

- (void)testZeroErrorRatioOne {
    DriftCompensator d;
    d.configure(4096); // target half-fill
    double r = d.update(4096);
    XCTAssertEqualWithAccuracy(r, 1.0, 1e-9);
}

- (void)testPositiveErrorRaisesRatio {
    DriftCompensator d;
    d.configure(4096);
    // currentFill = 5000 -> error positive -> ratio > 1.0 -> converter
    // consumes input faster (drains ring).
    double r = d.update(5000);
    XCTAssertGreaterThan(r, 1.0);
    XCTAssertLessThanOrEqual(r, 1.0 + DriftCompensator::kMaxPpm + 1e-9);
}

- (void)testClampToMaxPpm {
    DriftCompensator d;
    d.configure(4096);
    // Massively-positive error should clamp to +50 ppm.
    double r = 1.0;
    for (int i = 0; i < 10; ++i) r = d.update(1ULL << 30);
    XCTAssertEqualWithAccuracy(r, 1.0 + DriftCompensator::kMaxPpm, 1e-12);
}

- (void)testClampToMinPpm {
    DriftCompensator d;
    d.configure(4096);
    // Hugely-negative error should clamp to -50 ppm.
    double r = 1.0;
    for (int i = 0; i < 10; ++i) r = d.update(0);
    XCTAssertEqualWithAccuracy(r, 1.0 - DriftCompensator::kMaxPpm, 1e-12);
}

- (void)testIntegralWindupClamped {
    DriftCompensator d;
    d.configure(4096);
    // Sustain a big error for many cycles. Ratio should stay within +-50 ppm.
    for (int i = 0; i < 100000; ++i) {
        double r = d.update(8192);
        XCTAssertLessThanOrEqual(r, 1.0 + DriftCompensator::kMaxPpm + 1e-12);
    }
}

- (void)testResetClearsState {
    DriftCompensator d;
    d.configure(4096);
    for (int i = 0; i < 10000; ++i) (void)d.update(8192);
    d.reset();
    double r = d.update(4096);
    XCTAssertEqualWithAccuracy(r, 1.0, 1e-9);
}

// --- Chorus-003: drift compensation is actually applied at the ring boundary

- (void)testDriftAppliesViaSkipWhenRingTooFull {
    OutputTarget t;
    constexpr uint32_t kCap = 1024;
    t._testOnlyConfigureRing(kCap, 2);
    t._testOnlySetSourceRate(48000.0);

    // Fill the ring with nonzero data so read returns real frames.
    std::vector<float> src(size_t(kCap) * 2, 0.25f);
    t._testOnlyRing().write(src.data(), kCap);

    // Force the PI controller to report a large positive ratio (+50 ppm
    // clamp) by updating it with a sustained fill far above target.
    for (int i = 0; i < 50; ++i) (void)t._testOnlyDrift().update(kCap - 1);
    double ratio = t._testOnlyDrift().lastRatio();
    XCTAssertGreaterThan(ratio, 1.0);

    // Pull many cycles through readWithDrift. Accumulated drift should cause
    // at least one frame-skip event.
    constexpr uint32_t kChunk = 512;
    std::vector<float> out(size_t(kChunk) * 2);
    for (int i = 0; i < 200; ++i) {
        // Refill the ring so we don't underrun — this isolates skip behaviour.
        t._testOnlyRing().write(src.data(), kChunk);
        (void)t.readWithDrift(out.data(), kChunk);
    }
    XCTAssertGreaterThan(t.skippedFrames(), 0u,
                         "positive drift should have caused at least one skip");
    XCTAssertEqual(t.duplicatedFrames(), 0u);
}

- (void)testDriftAppliesViaDuplicateWhenRingTooEmpty {
    OutputTarget t;
    constexpr uint32_t kCap = 1024;
    t._testOnlyConfigureRing(kCap, 2);
    t._testOnlySetSourceRate(48000.0);

    // Drive the PI controller with a sustained low fill — ratio < 1.0.
    for (int i = 0; i < 50; ++i) (void)t._testOnlyDrift().update(1);
    double ratio = t._testOnlyDrift().lastRatio();
    XCTAssertLessThan(ratio, 1.0);

    std::vector<float> src(size_t(kCap) * 2, 0.25f);
    constexpr uint32_t kChunk = 512;
    std::vector<float> out(size_t(kChunk) * 2);
    for (int i = 0; i < 200; ++i) {
        t._testOnlyRing().write(src.data(), kChunk);
        (void)t.readWithDrift(out.data(), kChunk);
    }
    XCTAssertGreaterThan(t.duplicatedFrames(), 0u,
                         "negative drift should have caused at least one duplicate");
    XCTAssertEqual(t.skippedFrames(), 0u);
}

- (void)testZeroDriftProducesNoSkipOrDup {
    OutputTarget t;
    constexpr uint32_t kCap = 1024;
    t._testOnlyConfigureRing(kCap, 2);
    t._testOnlySetSourceRate(48000.0);

    // Hold ratio at exactly 1.0 by keeping fill at target.
    for (int i = 0; i < 10; ++i) (void)t._testOnlyDrift().update(kCap / 2);
    XCTAssertEqualWithAccuracy(t._testOnlyDrift().lastRatio(), 1.0, 1e-9);

    std::vector<float> src(size_t(kCap) * 2, 0.25f);
    constexpr uint32_t kChunk = 256;
    std::vector<float> out(size_t(kChunk) * 2);
    for (int i = 0; i < 500; ++i) {
        t._testOnlyRing().write(src.data(), kChunk);
        (void)t.readWithDrift(out.data(), kChunk);
    }
    XCTAssertEqual(t.skippedFrames(), 0u);
    XCTAssertEqual(t.duplicatedFrames(), 0u);
}

@end
