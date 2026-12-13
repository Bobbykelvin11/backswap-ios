import Foundation

/// A rectangle in TOP-LEFT pixel coordinates (UIKit style). The app flips it for Core Image.
public struct Rect: Equatable, Codable {
    public var x: Double, y: Double, width: Double, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) { self.x = x; self.y = y; self.width = width; self.height = height }
    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
}

public enum OutputFraming: String, Codable, CaseIterable, Identifiable {
    /// Same shape as the video.
    case original
    /// 9:16, video fills the whole frame (edges cropped).
    case verticalFill
    /// 9:16, whole video fits inside; the new background fills the rest.
    case verticalFit

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .original: return "Original"
        case .verticalFill: return "9:16 Fill"
        case .verticalFit: return "9:16 Fit"
        }
    }
}

public enum FramingMath {
    /// Output canvas size (even numbers, as video encoders need).
    /// Original: the video's own size (long side capped at 3840). 9:16: 1080x1920 for HD+ sources, 720x1280 for smaller ones.
    public static func canvasSize(sourceWidth: Int, sourceHeight: Int, framing: OutputFraming) -> (width: Int, height: Int) {
        let sw = max(2, sourceWidth), sh = max(2, sourceHeight)
        switch framing {
        case .original:
            let long = max(sw, sh)
            let s = long > 3840 ? 3840.0 / Double(long) : 1.0
            return (even(Double(sw) * s), even(Double(sh) * s))
        case .verticalFill, .verticalFit:
            return min(sw, sh) >= 1000 ? (1080, 1920) : (720, 1280)
        }
    }

    public static func even(_ v: Double) -> Int { max(2, Int((v / 2).rounded()) * 2) }

    /// Scale-to-fill: covers the whole canvas (crops edges), centred.
    public static func aspectFill(content w: Double, _ h: Double, in cw: Double, _ ch: Double) -> Rect {
        guard w > 0, h > 0 else { return Rect(x: 0, y: 0, width: cw, height: ch) }
        let s = max(cw / w, ch / h)
        return Rect(x: (cw - w * s) / 2, y: (ch - h * s) / 2, width: w * s, height: h * s)
    }

    /// Scale-to-fit: the whole content is visible, centred.
    public static func aspectFit(content w: Double, _ h: Double, in cw: Double, _ ch: Double) -> Rect {
        guard w > 0, h > 0 else { return Rect(x: 0, y: 0, width: cw, height: ch) }
        let s = min(cw / w, ch / h)
        return Rect(x: (cw - w * s) / 2, y: (ch - h * s) / 2, width: w * s, height: h * s)
    }

    /// Where the video frame (and so the person) lands on the canvas, before the person's own move/scale.
    public static func videoRect(sourceWidth: Int, sourceHeight: Int, canvasWidth: Int, canvasHeight: Int, framing: OutputFraming) -> Rect {
        let w = Double(sourceWidth), h = Double(sourceHeight), cw = Double(canvasWidth), ch = Double(canvasHeight)
        switch framing {
        case .original, .verticalFill: return aspectFill(content: w, h, in: cw, ch)
        case .verticalFit: return aspectFit(content: w, h, in: cw, ch)
        }
    }

    /// The person layer after "move the person": scale around the canvas centre, then offset by fractions of the canvas
    /// (offsetX +0.1 = 10% of the width to the right, offsetY +0.1 = 10% of the height down).
    public static func subjectRect(videoRect r: Rect, canvasWidth: Int, canvasHeight: Int, scale: Double, offsetX: Double, offsetY: Double) -> Rect {
        let s = min(max(scale, 0.2), 3)
        let cx = Double(canvasWidth) / 2, cy = Double(canvasHeight) / 2
        let x = cx + (r.x - cx) * s + offsetX * Double(canvasWidth)
        let y = cy + (r.y - cy) * s + offsetY * Double(canvasHeight)
        return Rect(x: x, y: y, width: r.width * s, height: r.height * s)
    }

    /// Flip a top-left rect into Core Image's bottom-left coordinates.
    public static func flipped(_ r: Rect, canvasHeight: Int) -> Rect {
        Rect(x: r.x, y: Double(canvasHeight) - r.y - r.height, width: r.width, height: r.height)
    }
}
