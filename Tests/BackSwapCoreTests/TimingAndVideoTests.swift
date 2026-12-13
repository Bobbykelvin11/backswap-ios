import XCTest
@testable import BackSwapCore

final class TimingAndVideoTests: XCTestCase {
    func testLoopTiming() {
        XCTAssertEqual(BackgroundTiming.sourceTime(outputTime: 0, duration: 4), 0, accuracy: 1e-9)
        XCTAssertEqual(BackgroundTiming.sourceTime(outputTime: 3.5, duration: 4), 3.5, accuracy: 1e-9)
        XCTAssertEqual(BackgroundTiming.sourceTime(outputTime: 5, duration: 4), 1, accuracy: 1e-9)
        XCTAssertEqual(BackgroundTiming.sourceTime(outputTime: 9, duration: 4), 1, accuracy: 1e-9)
        XCTAssertEqual(BackgroundTiming.loopIndex(outputTime: 9, duration: 4), 2)
        XCTAssertEqual(BackgroundTiming.loopsNeeded(outputDuration: 9, duration: 4), 3)
        XCTAssertEqual(BackgroundTiming.loopsNeeded(outputDuration: 3, duration: 4), 1)
    }

    func testLoopWithTrim() {
        // Use 2 s ... 5 s of a 10 s clip.
        XCTAssertEqual(BackgroundTiming.sourceTime(outputTime: 0, duration: 10, trimStart: 2, trimEnd: 5), 2, accuracy: 1e-9)
        XCTAssertEqual(BackgroundTiming.sourceTime(outputTime: 4, duration: 10, trimStart: 2, trimEnd: 5), 3, accuracy: 1e-9)
        XCTAssertEqual(BackgroundTiming.loopIndex(outputTime: 4, duration: 10, trimStart: 2, trimEnd: 5), 1)
    }

    func testLongBackgroundJustPlays() {
        XCTAssertEqual(BackgroundTiming.sourceTime(outputTime: 12, duration: 60, trimStart: 5), 17, accuracy: 1e-9)
        XCTAssertEqual(BackgroundTiming.loopIndex(outputTime: 12, duration: 60, trimStart: 5), 0)
    }

    func testBadTrimIsClamped() {
        let w = BackgroundTiming.window(duration: 3, trimStart: 10, trimEnd: nil)
        XCTAssertEqual(w.start, 2.9, accuracy: 1e-9)
        XCTAssertEqual(w.length, 0.1, accuracy: 1e-9)
        XCTAssertEqual(BackgroundTiming.sourceTime(outputTime: -5, duration: 4), 0, accuracy: 1e-9)
        XCTAssertEqual(BackgroundTiming.sourceTime(outputTime: 5, duration: 0), 0, accuracy: 1e-9)
    }

    func testOrientation() {
        XCTAssertEqual(VideoMath.orientation(a: 1, b: 0, c: 0, d: 1), 1)
        XCTAssertEqual(VideoMath.orientation(a: 0, b: 1, c: -1, d: 0), 6)
        XCTAssertEqual(VideoMath.orientation(a: 0, b: -1, c: 1, d: 0), 8)
        XCTAssertEqual(VideoMath.orientation(a: -1, b: 0, c: 0, d: -1), 3)
        XCTAssertEqual(VideoMath.orientation(a: -1, b: 0, c: 0, d: 1), 2)
        XCTAssertEqual(VideoMath.orientation(a: 0.0000001, b: 1, c: -0.9999999, d: 0), 6)
        XCTAssertTrue(VideoMath.swapsSides(6)); XCTAssertFalse(VideoMath.swapsSides(3))
    }

    func testBitrate() {
        let h264 = VideoMath.bitrate(width: 1080, height: 1920, fps: 30, hevc: false)
        let hevc = VideoMath.bitrate(width: 1080, height: 1920, fps: 30, hevc: true)
        XCTAssertEqual(h264, Int(1080.0 * 1920 * 30 * 0.2))
        XCTAssertLessThan(hevc, h264)
        XCTAssertEqual(VideoMath.bitrate(width: 100, height: 100, fps: 30, hevc: true), 3_000_000)
        XCTAssertEqual(VideoMath.bitrate(width: 3840, height: 2160, fps: 60, hevc: false), 80_000_000)
        XCTAssertEqual(VideoMath.bitrate(width: 1080, height: 1920, fps: .nan, hevc: false), h264)
    }

    func testBlurEtaClock() {
        XCTAssertLessThan(VideoMath.blurRadius(strength: 0.2, canvasShortSide: 1080), VideoMath.blurRadius(strength: 0.9, canvasShortSide: 1080))
        XCTAssertEqual(VideoMath.blurRadius(strength: 2, canvasShortSide: 1000), 54, accuracy: 1e-9)
        XCTAssertNil(VideoMath.eta(elapsed: 10, progress: 0))
        XCTAssertEqual(VideoMath.eta(elapsed: 10, progress: 0.5)!, 10, accuracy: 1e-9)
        XCTAssertEqual(VideoMath.clock(75.9), "1:15")
        XCTAssertEqual(VideoMath.clock(3725), "1:02:05")
    }

    func testToneMatch() {
        let same = ToneMatch.gains(subject: RGBColor(r: 0.5, g: 0.5, b: 0.5), background: RGBColor(r: 0.5, g: 0.5, b: 0.5))
        XCTAssertEqual(same.r, 1, accuracy: 1e-9); XCTAssertEqual(same.exposure, 0, accuracy: 1e-9)
        let warm = ToneMatch.gains(subject: RGBColor(r: 0.5, g: 0.5, b: 0.5), background: RGBColor(r: 0.9, g: 0.5, b: 0.2))
        XCTAssertGreaterThan(warm.r, 1); XCTAssertLessThan(warm.b, 1)
        XCTAssertLessThanOrEqual(warm.r, 1.15); XCTAssertGreaterThanOrEqual(warm.b, 0.85)
        let dark = ToneMatch.gains(subject: RGBColor(r: 0.8, g: 0.8, b: 0.8), background: RGBColor(r: 0.02, g: 0.02, b: 0.02), strength: 1)
        XCTAssertEqual(dark.exposure, -0.5, accuracy: 1e-9)
        let half = ToneMatch.blend(ToneMatch.identity, ToneMatch.Gains(r: 1.1, g: 1, b: 0.9, exposure: 0.4), amount: 0.5)
        XCTAssertEqual(half.r, 1.05, accuracy: 1e-9); XCTAssertEqual(half.exposure, 0.2, accuracy: 1e-9)
    }
}
