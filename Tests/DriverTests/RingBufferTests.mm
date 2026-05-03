// Tests/DriverTests/RingBufferTests.mm
//
// Unit tests for the SPSC RingBuffer. Covered:
//   * roundtrip: write N frames, read N frames, compare.
//   * wraparound: writes that cross the capacity boundary.
//   * underrun zero-fill: read more than available zeros the tail and counts.
//   * overrun write rejection: writing when full drops frames without blocking.

#import <XCTest/XCTest.h>
#import <vector>

#import "../../ChorusAudioDriver/RingBuffer.h"

using chorus::RingBuffer;

@interface RingBufferTests : XCTestCase
@end

@implementation RingBufferTests {
    RingBuffer ring;
}

- (void)setUp {
    ring.configure(64, 2);
}

- (void)testRoundtrip {
    std::vector<float> src(16 * 2);
    for (size_t i = 0; i < src.size(); ++i) src[i] = float(i);

    uint32_t wrote = ring.write(src.data(), 16);
    XCTAssertEqual(wrote, 16u);

    std::vector<float> dst(16 * 2, -1.0f);
    uint32_t read = ring.read(dst.data(), 16);
    XCTAssertEqual(read, 16u);
    XCTAssertEqual(dst, src);
    XCTAssertEqual(ring.underrunCount(), 0u);
}

- (void)testWraparound {
    // Put the indices near the end first.
    std::vector<float> pad(60 * 2, 0.5f);
    (void)ring.write(pad.data(), 60);
    std::vector<float> drain(60 * 2);
    (void)ring.read(drain.data(), 60);

    // Now write 16 frames, which forces wrap.
    std::vector<float> src(16 * 2);
    for (size_t i = 0; i < src.size(); ++i) src[i] = float(100 + i);
    uint32_t wrote = ring.write(src.data(), 16);
    XCTAssertEqual(wrote, 16u);

    std::vector<float> dst(16 * 2, -1.0f);
    uint32_t read = ring.read(dst.data(), 16);
    XCTAssertEqual(read, 16u);
    XCTAssertEqual(dst, src);
}

- (void)testUnderrunZeroFill {
    std::vector<float> src(4 * 2, 3.0f);
    ring.write(src.data(), 4);

    std::vector<float> dst(8 * 2, -1.0f);
    uint32_t read = ring.read(dst.data(), 8);
    XCTAssertEqual(read, 4u);

    // First 4 frames carry the data, last 4 are zero.
    for (size_t i = 0; i < 4 * 2; ++i) XCTAssertEqual(dst[i], 3.0f);
    for (size_t i = 4 * 2; i < 8 * 2; ++i) XCTAssertEqual(dst[i], 0.0f);
    XCTAssertEqual(ring.underrunCount(), 1u);
}

- (void)testOverrunDrops {
    // Capacity is 64 frames.
    std::vector<float> src(70 * 2, 1.0f);
    uint32_t wrote = ring.write(src.data(), 70);
    XCTAssertEqual(wrote, 64u); // capped at capacity.

    // Next write must drop entirely (no space left).
    uint32_t second = ring.write(src.data(), 4);
    XCTAssertEqual(second, 0u);
}

- (void)testResetClearsContents {
    std::vector<float> src(10 * 2, 0.25f);
    ring.write(src.data(), 10);
    ring.reset();
    XCTAssertEqual(ring.readableFrames(), 0u);
}

@end
