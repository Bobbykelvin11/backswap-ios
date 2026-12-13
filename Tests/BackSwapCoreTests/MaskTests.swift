import XCTest
@testable import BackSwapCore

final class MaskTests: XCTestCase {
    func testFeatherSigmaRange() {
        XCTAssertEqual(MaskMath.featherSigma(slider: 0, frameShortSide: 1080), 0.6, accuracy: 1e-9)
        XCTAssertEqual(MaskMath.featherSigma(slider: 1, frameShortSide: 1080), 1080 * 0.012, accuracy: 1e-9)
        XCTAssertLessThan(MaskMath.featherSigma(slider: 0.3, frameShortSide: 1080), MaskMath.featherSigma(slider: 0.6, frameShortSide: 1080))
        XCTAssertEqual(MaskMath.featherSigma(slider: 5, frameShortSide: 1080), MaskMath.featherSigma(slider: 1, frameShortSide: 1080))
        XCTAssertEqual(MaskMath.featherSigma(slider: -1, frameShortSide: 1080), 0.6, accuracy: 1e-9)
        // Tiny frames still get a usable soft edge.
        XCTAssertEqual(MaskMath.featherSigma(slider: 1, frameShortSide: 50), 2.0, accuracy: 1e-9)
    }

    func testRefineCurve() {
        XCTAssertEqual(MaskMath.refine(0), 0)
        XCTAssertEqual(MaskMath.refine(30), 0)
        XCTAssertEqual(MaskMath.refine(255), 255)
        XCTAssertEqual(MaskMath.refine(230), 255)
        XCTAssertEqual(Int(MaskMath.refine(128)), 128, accuracy: 1, "midpoint stays put")
        let t = MaskMath.refineTable()
        XCTAssertEqual(t.count, 256)
        for i in 1..<256 { XCTAssertGreaterThanOrEqual(t[i], t[i - 1], "monotonic") }
    }

    func testFollowIsMotionAdaptive() {
        let base = MaskMath.baseFollow(smoothing: 0.5)
        XCTAssertEqual(base, 0.6, accuracy: 1e-9)
        XCTAssertEqual(MaskMath.baseFollow(smoothing: 0), 1, accuracy: 1e-9)
        XCTAssertEqual(MaskMath.baseFollow(smoothing: 1), 0.2, accuracy: 1e-9)
        XCTAssertEqual(MaskMath.follow(base: base, difference: 0), base, accuracy: 1e-9)
        XCTAssertEqual(MaskMath.follow(base: base, difference: 200), 1, accuracy: 1e-9)
        XCTAssertLessThan(MaskMath.follow(base: base, difference: 10), MaskMath.follow(base: base, difference: 60))
    }

    func testSmootherFirstFramePassesThrough() {
        var s = MaskSmoother(smoothing: 0.8, refineEdges: false)
        var m: [UInt8] = [0, 100, 200, 255]
        s.process(&m, width: 2, height: 2)
        XCTAssertEqual(m, [0, 100, 200, 255])
        XCTAssertEqual(s.previous, m)
    }

    func testSmootherDampsFlicker() {
        var s = MaskSmoother(smoothing: 1, refineEdges: false)
        var a = [UInt8](repeating: 200, count: 4)
        s.process(&a, width: 2, height: 2)
        var b = [UInt8](repeating: 220, count: 4)   // small flicker of +20
        s.process(&b, width: 2, height: 2)
        XCTAssertGreaterThan(b[0], 200)
        XCTAssertLessThan(b[0], 210, "a small change is mostly damped")
    }

    func testSmootherFollowsBigMovementQuickly() {
        var s = MaskSmoother(smoothing: 1, refineEdges: false)
        var a = [UInt8](repeating: 0, count: 4)
        s.process(&a, width: 2, height: 2)
        var b = [UInt8](repeating: 255, count: 4)   // person moved in
        s.process(&b, width: 2, height: 2)
        XCTAssertGreaterThan(b[0], 245, "real movement is not lagged")
        var c = [UInt8](repeating: 0, count: 4)
        s.process(&c, width: 2, height: 2)
        XCTAssertLessThan(c[0], 10)
    }

    func testSmootherOffMeansNoChange() {
        var s = MaskSmoother(smoothing: 0, refineEdges: false)
        var a: [UInt8] = [10, 20, 30, 40]
        s.process(&a, width: 2, height: 2)
        var b: [UInt8] = [50, 0, 31, 255]
        s.process(&b, width: 2, height: 2)
        XCTAssertEqual(b, [50, 0, 31, 255])
    }

    func testSmootherConvergesAndResetsOnSizeChange() {
        var s = MaskSmoother(smoothing: 0.9, refineEdges: false)
        var a = [UInt8](repeating: 100, count: 9)
        s.process(&a, width: 3, height: 3)
        var last: UInt8 = 100
        for _ in 0..<40 { var b = [UInt8](repeating: 140, count: 9); s.process(&b, width: 3, height: 3); last = b[4] }
        XCTAssertGreaterThanOrEqual(last, 138)
        var big = [UInt8](repeating: 7, count: 16)
        s.process(&big, width: 4, height: 4)
        XCTAssertEqual(big, [UInt8](repeating: 7, count: 16), "new size restarts smoothing")
        s.reset()
        XCTAssertTrue(s.previous.isEmpty)
    }

    func testSmootherRefinesEdges() {
        var s = MaskSmoother(smoothing: 0.5, refineEdges: true)
        var m: [UInt8] = [20, 128, 240, 255]
        s.process(&m, width: 2, height: 2)
        XCTAssertEqual(m[0], 0); XCTAssertEqual(Int(m[1]), 128, accuracy: 1); XCTAssertEqual(m[2], 255); XCTAssertEqual(m[3], 255)
    }

    func testSmootherIgnoresShortBuffer() {
        var s = MaskSmoother()
        var m: [UInt8] = [1, 2]
        s.process(&m, width: 2, height: 2)
        XCTAssertEqual(m, [1, 2])
        XCTAssertTrue(s.previous.isEmpty)
    }

    func testSetSmoothingChangesFollow() {
        var s = MaskSmoother(smoothing: 1, refineEdges: false)
        s.setSmoothing(0)
        var a: [UInt8] = [0]
        s.process(&a, width: 1, height: 1)
        var b: [UInt8] = [40]
        s.process(&b, width: 1, height: 1)
        XCTAssertEqual(b, [40])
    }
}
