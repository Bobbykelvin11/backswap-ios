import AVFoundation
import CoreImage
import Foundation
import ImageIO
import UIKit

extension CIImage {
    /// Moves the image so its extent starts at (0, 0).
    func atOrigin() -> CIImage {
        let e = extent
        if e.origin == .zero { return self }
        return transformed(by: CGAffineTransform(translationX: -e.origin.x, y: -e.origin.y))
    }

    /// Scales/moves the image to exactly cover a rect (Core Image coordinates).
    func placed(in r: CGRect) -> CIImage {
        let e = extent
        guard e.width > 0, e.height > 0 else { return self }
        let t = CGAffineTransform(translationX: -e.origin.x, y: -e.origin.y)
            .concatenating(CGAffineTransform(scaleX: r.width / e.width, y: r.height / e.height))
            .concatenating(CGAffineTransform(translationX: r.origin.x, y: r.origin.y))
        return transformed(by: t)
    }
}

extension Rect {
    var cg: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

/// Draws the backgrounds that don't change over time: solid colour, gradient, presets, photo, AI scene.
enum BackgroundFactory {
    static func ciColor(_ c: RGBColor) -> CIColor { CIColor(red: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b)) }

    static func gradient(top: RGBColor, bottom: RGBColor, radial: Bool, canvas: CGSize) -> CIImage {
        let rect = CGRect(origin: .zero, size: canvas)
        if radial {
            let f = CIFilter(name: "CIRadialGradient")!
            f.setValue(CIVector(x: canvas.width / 2, y: canvas.height * 0.55), forKey: "inputCenter")
            f.setValue(0, forKey: "inputRadius0")
            f.setValue(max(canvas.width, canvas.height) * 0.75, forKey: "inputRadius1")
            f.setValue(ciColor(top), forKey: "inputColor0")
            f.setValue(ciColor(bottom), forKey: "inputColor1")
            return (f.outputImage ?? CIImage(color: ciColor(bottom))).cropped(to: rect)
        }
        let f = CIFilter(name: "CILinearGradient")!
        f.setValue(CIVector(x: 0, y: canvas.height), forKey: "inputPoint0")
        f.setValue(CIVector(x: 0, y: 0), forKey: "inputPoint1")
        f.setValue(ciColor(top), forKey: "inputColor0")
        f.setValue(ciColor(bottom), forKey: "inputColor1")
        return (f.outputImage ?? CIImage(color: ciColor(bottom))).cropped(to: rect)
    }

    /// nil for Blur and Video (those change every frame).
    static func staticImage(settings s: EditSettings, canvas: CGSize, photo: CIImage?, aiScene: CIImage?) -> CIImage? {
        let rect = CGRect(origin: .zero, size: canvas)
        switch s.background {
        case .blur, .video: return nil
        case .color:
            if s.useGradient { return gradient(top: s.color, bottom: s.color2, radial: false, canvas: canvas) }
            return CIImage(color: ciColor(s.color)).cropped(to: rect)
        case .preset:
            let p = BackgroundPreset.find(s.presetID)
            return gradient(top: p.colors[0], bottom: p.colors[1], radial: p.kind == .radial, canvas: canvas)
        case .photo:
            return photo ?? gradient(top: BackgroundPreset.all[0].colors[0], bottom: BackgroundPreset.all[0].colors[1], radial: true, canvas: canvas)
        case .aiScene:
            return aiScene ?? gradient(top: BackgroundPreset.all[0].colors[0], bottom: BackgroundPreset.all[0].colors[1], radial: true, canvas: canvas)
        }
    }

    /// Loads a picture (HEIC/JPEG/PNG/WebP), upright, shrunk to at most maxSide pixels, decoded once into memory.
    static func loadImage(data: Data, maxSide: CGFloat = 2400, context: CIContext) -> CIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxSide]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return CIImage(cgImage: cg)
    }
}

/// Puts the cut-out person on the new background. Used for both the live preview and the export, so they always match.
final class Compositor {
    let context: CIContext

    init(context: CIContext) { self.context = context }

    struct Layers {
        var frame: CIImage            // upright video frame, extent at (0,0)
        var mask: CIImage?            // Vision mask (any size); nil = no cutout (shows only the background)
        var staticBackground: CIImage?
        var videoBackground: CIImage?
        var gains: ToneMatch.Gains?
    }

    func compose(_ l: Layers, settings s: EditSettings, canvas: CGSize) -> CIImage {
        let cw = Int(canvas.width.rounded()), ch = Int(canvas.height.rounded())
        let canvasRect = CGRect(origin: .zero, size: canvas)
        let frame = l.frame.atOrigin()
        let fw = frame.extent.width, fh = frame.extent.height

        // 1. Background, filling the canvas.
        var bg: CIImage
        if s.background == .blur {
            let fill = FramingMath.aspectFill(content: Double(fw), Double(fh), in: Double(cw), Double(ch))
            let r = FramingMath.blurRadius(strength: s.blurStrength, canvasShortSide: min(cw, ch))
            bg = frame.placed(in: FramingMath.flipped(fill, canvasHeight: ch).cg)
                .clampedToExtent().applyingGaussianBlur(sigma: r).cropped(to: canvasRect)
        } else if let img = (s.background == .video ? l.videoBackground : l.staticBackground) {
            let e = img.extent
            let fill = FramingMath.aspectFill(content: Double(e.width), Double(e.height), in: Double(cw), Double(ch))
            bg = img.atOrigin().placed(in: FramingMath.flipped(fill, canvasHeight: ch).cg).cropped(to: canvasRect)
        } else {
            let p = BackgroundPreset.all[0]
            bg = BackgroundFactory.gradient(top: p.colors[0], bottom: p.colors[1], radial: true, canvas: canvas)
        }
        if abs(s.backgroundBrightness) > 0.001 {
            bg = bg.applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: s.backgroundBrightness * 0.6])
        }
        if s.backgroundDim > 0.001 {
            let k = CGFloat(1 - s.backgroundDim)
            bg = bg.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: k, y: 0, z: 0, w: 0),
                                                                  "inputGVector": CIVector(x: 0, y: k, z: 0, w: 0),
                                                                  "inputBVector": CIVector(x: 0, y: 0, z: k, w: 0)])
        }
        bg = bg.cropped(to: canvasRect)

        guard let rawMask = l.mask, rawMask.extent.width > 0 else { return bg }

        // 2. Mask: scaled up to the frame, feathered.
        let me = rawMask.extent
        var mask = rawMask.atOrigin().transformed(by: CGAffineTransform(scaleX: fw / me.width, y: fh / me.height))
        let sigma = MaskMath.featherSigma(slider: s.feather, frameShortSide: Int(min(fw, fh)))
        mask = mask.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: frame.extent)

        // 3. Person: optional colour match, then placed (framing + move/scale).
        var person = frame
        if let g = l.gains, s.colorMatch {
            person = person.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: CGFloat(g.r), y: 0, z: 0, w: 0),
                                                                          "inputGVector": CIVector(x: 0, y: CGFloat(g.g), z: 0, w: 0),
                                                                          "inputBVector": CIVector(x: 0, y: 0, z: CGFloat(g.b), w: 0)])
            if abs(g.exposure) > 0.01 { person = person.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: g.exposure]) }
        }
        let video = FramingMath.videoRect(sourceWidth: Int(fw), sourceHeight: Int(fh), canvasWidth: cw, canvasHeight: ch, framing: s.framing)
        let subject = FramingMath.subjectRect(videoRect: video, canvasWidth: cw, canvasHeight: ch,
                                              scale: s.subjectScale, offsetX: s.subjectOffsetX, offsetY: s.subjectOffsetY)
        let target = FramingMath.flipped(subject, canvasHeight: ch).cg
        let placedPerson = person.placed(in: target)
        let placedMask = mask.placed(in: target)

        return placedPerson.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: bg, kCIInputMaskImageKey: placedMask])
            .cropped(to: canvasRect)
    }

    // MARK: Colour match measuring

    /// Average colour of the person (frame weighted by mask) and of the background, for "Match subject colour".
    func measureGains(frame: CIImage, mask: CIImage, background: CIImage?) -> ToneMatch.Gains? {
        guard let bg = background else { return nil }
        let f = frame.atOrigin()
        let me = mask.extent
        let m = mask.atOrigin().transformed(by: CGAffineTransform(scaleX: f.extent.width / me.width, y: f.extent.height / me.height))
        let black = CIImage(color: .black).cropped(to: f.extent)
        let masked = f.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: black, kCIInputMaskImageKey: m])
        guard let personAvg = average(masked), let maskAvg = average(m), maskAvg.r > 0.03, let bgAvg = average(bg) else { return nil }
        let person = RGBColor(r: personAvg.r / maskAvg.r, g: personAvg.g / maskAvg.r, b: personAvg.b / maskAvg.r)
        return ToneMatch.gains(subject: person, background: bgAvg)
    }

    func average(_ image: CIImage) -> RGBColor? {
        let e = image.extent
        guard e.width > 0, e.height > 0, e.width.isFinite else { return nil }
        let avg = image.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: e)])
        var px = [Float](repeating: 0, count: 4)
        context.render(avg, toBitmap: &px, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBAf, colorSpace: nil)
        return RGBColor(r: Double(px[0]), g: Double(px[1]), b: Double(px[2]))
    }
}

/// Reads a background video frame by frame for export, looping it (from the trim point) to the main video's length.
final class BackgroundVideoReader {
    private let asset: AVURLAsset
    private let track: AVAssetTrack
    private let orientation: CGImagePropertyOrientation
    let duration: Double
    private let trimStart: Double
    private var reader: AVAssetReader?
    private var output: AVAssetReaderTrackOutput?
    private var loop = -1
    private var current: CIImage?
    private var currentTime = -1.0
    private var pending: CMSampleBuffer?

    init?(url: URL, trimStart: Double) async {
        let a = AVURLAsset(url: url)
        guard let t = try? await a.loadTracks(withMediaType: .video).first,
              let d = try? await a.load(.duration), let tr = try? await t.load(.preferredTransform) else { return nil }
        asset = a; track = t
        duration = CMTimeGetSeconds(d)
        self.trimStart = trimStart
        orientation = CGImagePropertyOrientation(rawValue: VideoMath.orientation(a: Double(tr.a), b: Double(tr.b), c: Double(tr.c), d: Double(tr.d))) ?? .up
        guard duration.isFinite, duration > 0.05 else { return nil }
    }

    private func restart() {
        reader?.cancelReading()
        pending = nil; current = nil; currentTime = -1
        guard let r = try? AVAssetReader(asset: asset) else { reader = nil; return }
        let w = BackgroundTiming.window(duration: duration, trimStart: trimStart, trimEnd: nil)
        r.timeRange = CMTimeRange(start: CMTime(seconds: w.start, preferredTimescale: 600), duration: CMTime(seconds: w.length + 0.05, preferredTimescale: 600))
        let o = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        o.alwaysCopiesSampleData = false
        guard r.canAdd(o) else { reader = nil; return }
        r.add(o)
        guard r.startReading() else { reader = nil; return }
        reader = r; output = o
    }

    /// The background frame to show at this time of the output video.
    func frame(at outputTime: Double) -> CIImage? {
        let idx = BackgroundTiming.loopIndex(outputTime: outputTime, duration: duration, trimStart: trimStart)
        let target = BackgroundTiming.sourceTime(outputTime: outputTime, duration: duration, trimStart: trimStart)
        if idx != loop || reader == nil { loop = idx; restart() }
        guard let o = output else { return current }
        while true {
            let sb: CMSampleBuffer
            if let p = pending { sb = p; pending = nil } else if let n = o.copyNextSampleBuffer() { sb = n } else { break }
            let t = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sb))
            if t > target + 0.001 && current != nil { pending = sb; break }
            if let pb = CMSampleBufferGetImageBuffer(sb) {
                current = CIImage(cvPixelBuffer: pb).oriented(orientation).atOrigin()
                currentTime = t
            }
            if t > target + 0.001 { break }
        }
        return current
    }

    func close() { reader?.cancelReading(); reader = nil; pending = nil }
}
