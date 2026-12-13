import AVFoundation
import CoreImage
import UIKit

/// Live preview: grabs the frame at the scrub position, cuts the person out (Vision, balanced quality) and composites it.
/// The frame + mask are cached, so moving any slider only re-composites (fast) and never re-runs Vision.
actor PreviewRenderer {
    private let context = CIContext(options: [.cacheIntermediates: false])
    private lazy var compositor = Compositor(context: context)
    private var generator: AVAssetImageGenerator?
    private var bgGenerator: AVAssetImageGenerator?
    private var bgDuration: Double = 0
    private var bgURL: URL?
    private let segmenter = Segmenter(quality: .balanced, smoothing: 0)
    private var frame: CIImage?
    private var mask: CIImage?
    private var frameTime: Double = -1
    private var bgFrame: CIImage?
    private var bgFrameKey = ""
    private(set) var personFound = true

    func setVideo(_ url: URL?) {
        frame = nil; mask = nil; frameTime = -1
        guard let url = url else { generator = nil; return }
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 1080, height: 1080)
        g.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 30)
        g.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)
        generator = g
    }

    func setBackgroundVideo(_ url: URL?, duration: Double) {
        bgURL = url; bgDuration = duration; bgFrame = nil; bgFrameKey = ""
        guard let url = url else { bgGenerator = nil; return }
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 1080, height: 1080)
        g.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 10)
        g.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 10)
        bgGenerator = g
    }

    /// Loads (and cuts out) the frame at time t. Returns false if it could not be read.
    func loadFrame(at t: Double) async -> Bool {
        guard let g = generator else { return false }
        if abs(t - frameTime) < 0.001, frame != nil { return true }
        guard let cg = try? await g.image(at: CMTime(seconds: max(0, t), preferredTimescale: 600)).image else { return false }
        let ci = CIImage(cgImage: cg)
        frame = ci
        frameTime = t
        mask = (try? segmenter.mask(for: ci, temporal: false)) ?? nil
        personFound = segmenter.lastPersonCoverage > 0.005
        return true
    }

    private func backgroundFrame(at t: Double, trimStart: Double) async -> CIImage? {
        guard let g = bgGenerator, bgDuration > 0 else { return nil }
        let bt = BackgroundTiming.sourceTime(outputTime: t, duration: bgDuration, trimStart: trimStart)
        let key = String(format: "%.2f", bt)
        if key == bgFrameKey, let f = bgFrame { return f }
        guard let cg = try? await g.image(at: CMTime(seconds: bt, preferredTimescale: 600)).image else { return bgFrame }
        bgFrame = CIImage(cgImage: cg); bgFrameKey = key
        return bgFrame
    }

    /// Composites the cached frame with the current settings. Canvas is scaled down to at most maxSide for speed.
    func render(settings: EditSettings, sourceWidth: Int, sourceHeight: Int, photo: CIImage?, aiScene: CIImage?, maxSide: CGFloat = 1000) async -> UIImage? {
        guard let f = frame else { return nil }
        let full = FramingMath.canvasSize(sourceWidth: sourceWidth, sourceHeight: sourceHeight, framing: settings.framing)
        let s = min(1, maxSide / CGFloat(max(full.width, full.height)))
        let canvas = CGSize(width: (CGFloat(full.width) * s).rounded(), height: (CGFloat(full.height) * s).rounded())
        let staticBG = BackgroundFactory.staticImage(settings: settings, canvas: canvas, photo: photo, aiScene: aiScene)
        var videoBG: CIImage?
        if settings.background == .video { videoBG = await backgroundFrame(at: max(0, frameTime), trimStart: settings.backgroundVideoTrimStart) }
        var gains: ToneMatch.Gains?
        if settings.colorMatch, let m = mask {
            let bg: CIImage? = settings.background == .blur ? f : (settings.background == .video ? videoBG : staticBG)
            gains = compositor.measureGains(frame: f, mask: m, background: bg)
        }
        let img = compositor.compose(Compositor.Layers(frame: f, mask: mask, staticBackground: staticBG, videoBackground: videoBG, gains: gains),
                                     settings: settings, canvas: canvas)
        guard let cg = context.createCGImage(img, from: CGRect(origin: .zero, size: canvas)) else { return nil }
        return UIImage(cgImage: cg)
    }
}
