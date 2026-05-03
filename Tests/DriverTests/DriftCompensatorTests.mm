// Tests/DriverTests/DriftCompensatorTests.mm

#import <XCTest/XCTest.h>
#import "../../ChorusAudioDriver/DriftCompensator.h"

using chorus::DriftCompensator;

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

@end
