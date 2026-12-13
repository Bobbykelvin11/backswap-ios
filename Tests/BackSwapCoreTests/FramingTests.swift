import XCTest
@testable import BackSwapCore

final class FramingTests: XCTestCase {
    func testCanvasOriginalKeepsSizeEven() {
        let c = FramingMath.canvasSize(sourceWidth: 1080, sourceHeight: 1920, framing: .original)
        XCTAssertEqual(c.width, 1080); XCTAssertEqual(c.height, 1920)
        let odd = FramingMath.canvasSize(sourceWidth: 641, sourceHeight: 359, framing: .original)
        XCTAssertEqual(odd.width % 2, 0); XCTAssertEqual(odd.height % 2, 0)
    }

    func testCanvasOriginalCaps4KPlus() {
        let c = FramingMath.canvasSize(sourceWidth: 7680, sourceHeight: 4320, framing: .original)
        XCTAssertEqual(c.width, 3840); XCTAssertEqual(c.height, 2160)
    }

    func testCanvasVertical() {
        let hd = FramingMath.canvasSize(sourceWidth: 1920, sourceHeight: 1080, framing: .verticalFill)
        XCTAssertEqual(hd.width, 1080); XCTAssertEqual(hd.height, 1920)
        let sd = FramingMath.canvasSize(sourceWidth: 854, sourceHeight: 480, framing: .verticalFit)
        XCTAssertEqual(sd.width, 720); XCTAssertEqual(sd.height, 1280)
        XCTAssertEqual(Double(hd.width) / Double(hd.height), 9.0 / 16.0, accuracy: 1e-9)
    }

    func testFillLandscapeInto916() {
        let r = FramingMath.videoRect(sourceWidth: 1920, sourceHeight: 1080, canvasWidth: 1080, canvasHeight: 1920, framing: .verticalFill)
        XCTAssertEqual(r.height, 1920, accuracy: 1e-6)
        XCTAssertEqual(r.width, 1920 * 1920 / 1080, accuracy: 1e-6)
        XCTAssertEqual(r.midX, 540, accuracy: 1e-6)
        XCTAssertLessThan(r.x, 0, "edges are cropped")
    }

    func testFitLandscapeInto916() {
        let r = FramingMath.videoRect(sourceWidth: 1920, sourceHeight: 1080, canvasWidth: 1080, canvasHeight: 1920, framing: .verticalFit)
        XCTAssertEqual(r.width, 1080, accuracy: 1e-6)
        XCTAssertEqual(r.height, 607.5, accuracy: 1e-6)
        XCTAssertEqual(r.y, (1920 - 607.5) / 2, accuracy: 1e-6)
        XCTAssertEqual(r.x, 0, accuracy: 1e-6)
    }

    func testPortraitInto916IsExact() {
        for f in [OutputFraming.verticalFill, .verticalFit] {
            let r = FramingMath.videoRect(sourceWidth: 1080, sourceHeight: 1920, canvasWidth: 1080, canvasHeight: 1920, framing: f)
            XCTAssertEqual(r, Rect(x: 0, y: 0, width: 1080, height: 1920))
        }
    }

    func testOriginalFramingFillsCanvas() {
        let c = FramingMath.canvasSize(sourceWidth: 1280, sourceHeight: 720, framing: .original)
        let r = FramingMath.videoRect(sourceWidth: 1280, sourceHeight: 720, canvasWidth: c.width, canvasHeight: c.height, framing: .original)
        XCTAssertEqual(r, Rect(x: 0, y: 0, width: 1280, height: 720))
    }

    func testSubjectRectScaleAndMove() {
        let v = Rect(x: 0, y: 0, width: 1080, height: 1920)
        XCTAssertEqual(FramingMath.subjectRect(videoRect: v, canvasWidth: 1080, canvasHeight: 1920, scale: 1, offsetX: 0, offsetY: 0), v)
        let half = FramingMath.subjectRect(videoRect: v, canvasWidth: 1080, canvasHeight: 1920, scale: 0.5, offsetX: 0, offsetY: 0)
        XCTAssertEqual(half, Rect(x: 270, y: 480, width: 540, height: 960))
        let moved = FramingMath.subjectRect(videoRect: v, canvasWidth: 1080, canvasHeight: 1920, scale: 0.5, offsetX: 0.1, offsetY: 0.25)
        XCTAssertEqual(moved.x, 270 + 108, accuracy: 1e-9)
        XCTAssertEqual(moved.y, 480 + 480, accuracy: 1e-9)
    }

    func testFlipForCoreImage() {
        let r = Rect(x: 10, y: 20, width: 100, height: 50)
        XCTAssertEqual(FramingMath.flipped(r, canvasHeight: 200), Rect(x: 10, y: 130, width: 100, height: 50))
    }

    func testAspectFitFillDegenerate() {
        XCTAssertEqual(FramingMath.aspectFill(content: 0, 0, in: 10, 20), Rect(x: 0, y: 0, width: 10, height: 20))
        XCTAssertEqual(FramingMath.aspectFit(content: 0, 5, in: 10, 20), Rect(x: 0, y: 0, width: 10, height: 20))
        XCTAssertEqual(FramingMath.even(1079), 1080)
        XCTAssertEqual(FramingMath.even(0.4), 2)
    }
}
