import AVFoundation
import CoreImage
import Foundation
import UIKit

/// Everything the export needs (a snapshot, so editing during export changes nothing).
struct ExportJob {
    var videoURL: URL
    var settings: EditSettings
    var photo: CIImage?
    var aiScene: CIImage?
    var backgroundVideoURL: URL?
}

struct ExportResult {
    var url: URL
    var keptAudio: Bool
    var codec: String
    var width: Int
    var height: Int
    var frames: Int
    var seconds: Double
}

/// Frame-by-frame export: AVAssetReader (decode) -> Vision cutout + Core Image composite -> AVAssetWriter (encode).
/// Each frame is processed inside its own autoreleasepool, so even long videos never pile up in memory.
/// The original audio is copied over (decoded and re-encoded as high-quality AAC). Original frame timing (fps) is kept.
final class Exporter {
    private let lock = NSLock()
    private var cancelledFlag = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelledFlag }
    func cancel() { lock.lock(); cancelledFlag = true; lock.unlock() }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    func run(_ job: ExportJob, progress: @escaping (Double, Int) -> Void) async throws -> ExportResult {
        let started = Date()
        let asset = AVURLAsset(url: job.videoURL)
        guard let vTrack = try await asset.loadTracks(withMediaType: .video).first else { throw Failure(message: "This video has no picture track.") }
        let aTrack = try await asset.loadTracks(withMediaType: .audio).first
        let duration = CMTimeGetSeconds(try await asset.load(.duration))
        let natural = try await vTrack.load(.naturalSize)
        let tr = try await vTrack.load(.preferredTransform)
        let fpsRaw = Double(try await vTrack.load(.nominalFrameRate))
        let fps = fpsRaw > 0 ? fpsRaw : 30
        let oRaw = VideoMath.orientation(a: Double(tr.a), b: Double(tr.b), c: Double(tr.c), d: Double(tr.d))
        let orientation = CGImagePropertyOrientation(rawValue: oRaw) ?? .up
        let srcW = Int(abs(VideoMath.swapsSides(oRaw) ? natural.height : natural.width).rounded())
        let srcH = Int(abs(VideoMath.swapsSides(oRaw) ? natural.width : natural.height).rounded())
        let canvasSize = FramingMath.canvasSize(sourceWidth: srcW, sourceHeight: srcH, framing: job.settings.framing)
        let canvas = CGSize(width: canvasSize.width, height: canvasSize.height)

        var audioFormat: (rate: Double, channels: Int)?
        if let a = aTrack, let fd = try? await a.load(.formatDescriptions).first,
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd)?.pointee {
            audioFormat = (min(max(asbd.mSampleRate, 8000), 48000), min(max(Int(asbd.mChannelsPerFrame), 1), 2))
        }

        var bgReader: BackgroundVideoReader?
        if job.settings.background == .video, let u = job.backgroundVideoURL {
            bgReader = await BackgroundVideoReader(url: u, trimStart: job.settings.backgroundVideoTrimStart)
        }

        let out = Staging.exportDir.appendingPathComponent("BackSwap-\(Int(Date().timeIntervalSince1970)).mp4")
        try? FileManager.default.removeItem(at: out)

        // Reader
        let reader = try AVAssetReader(asset: asset)
        let vOut = AVAssetReaderTrackOutput(track: vTrack, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        vOut.alwaysCopiesSampleData = false
        guard reader.canAdd(vOut) else { throw Failure(message: "iOS can't decode this video.") }
        reader.add(vOut)
        // Writer
        let writer = try AVAssetWriter(outputURL: out, fileType: .mp4)
        var useHEVC = job.settings.codec == .hevc
        func videoSettings(hevc: Bool) -> [String: Any] {
            var props: [String: Any] = [AVVideoAverageBitRateKey: VideoMath.bitrate(width: canvasSize.width, height: canvasSize.height, fps: fps, hevc: hevc),
                                        AVVideoExpectedSourceFrameRateKey: Int(fps.rounded()),
                                        AVVideoMaxKeyFrameIntervalKey: max(1, Int((fps * 2).rounded()))]
            if !hevc { props[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel }
            return [AVVideoCodecKey: hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
                    AVVideoWidthKey: canvasSize.width, AVVideoHeightKey: canvasSize.height,
                    AVVideoCompressionPropertiesKey: props]
        }
        var vs = videoSettings(hevc: useHEVC)
        if useHEVC && !writer.canApply(outputSettings: vs, forMediaType: .video) { useHEVC = false; vs = videoSettings(hevc: false) }
        guard writer.canApply(outputSettings: vs, forMediaType: .video) else { throw Failure(message: "This iPhone can't encode a \(canvasSize.width)×\(canvasSize.height) video.") }
        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: vs)
        vIn.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: canvasSize.width, kCVPixelBufferHeightKey as String: canvasSize.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()])
        guard writer.canAdd(vIn) else { throw Failure(message: "Could not set up the video writer.") }
        writer.add(vIn)

        var aIn: AVAssetWriterInput?
        if aTrack != nil, let f = audioFormat {
            var s: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: f.rate, AVNumberOfChannelsKey: f.channels,
                                    AVEncoderBitRateKey: f.channels == 2 ? 192_000 : 128_000]
            if !writer.canApply(outputSettings: s, forMediaType: .audio) { s.removeValue(forKey: AVEncoderBitRateKey) }
            if writer.canApply(outputSettings: s, forMediaType: .audio) {
                let i = AVAssetWriterInput(mediaType: .audio, outputSettings: s)
                i.expectsMediaDataInRealTime = false
                if writer.canAdd(i) { aIn = i }
            }
        }
        var aOut: AVAssetReaderTrackOutput?
        if aIn != nil, let a = aTrack, let f = audioFormat {
            let o = AVAssetReaderTrackOutput(track: a, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM,
                                                                         AVSampleRateKey: f.rate, AVNumberOfChannelsKey: f.channels,
                                                                         AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
                                                                         AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
            o.alwaysCopiesSampleData = false
            if reader.canAdd(o) { reader.add(o); aOut = o }
        }
        if aOut == nil { aIn = nil }
        if let i = aIn { writer.add(i) }

        guard reader.startReading() else { throw Failure(message: "Could not read the video: \(reader.error?.localizedDescription ?? "unknown error").") }
        guard writer.startWriting() else { throw Failure(message: "Could not start writing: \(writer.error?.localizedDescription ?? "unknown error").") }

        // First frame decides where the timeline starts.
        guard let first = vOut.copyNextSampleBuffer() else {
            reader.cancelReading(); writer.cancelWriting()
            throw Failure(message: "The video has no frames iOS can read.")
        }
        let startPTS = CMSampleBufferGetPresentationTimeStamp(first)
        writer.startSession(atSourceTime: startPTS)

        // Processing objects (used only on the video queue).
        let ciContext = CIContext(options: [.cacheIntermediates: false, .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
        let compositor = Compositor(context: ciContext)
        let segmenter = Segmenter(quality: job.settings.bestQualityMask ? .accurate : .balanced, smoothing: job.settings.smoothing)
        let staticBG = BackgroundFactory.staticImage(settings: job.settings, canvas: canvas, photo: job.photo, aiScene: job.aiScene)
        let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
        let settings = job.settings
        let total = max(0.1, duration)

        let st = ExportState(first: first)
        let group = DispatchGroup()
        let vQueue = DispatchQueue(label: "backswap.export.video", qos: .userInitiated)
        let aQueue = DispatchQueue(label: "backswap.export.audio", qos: .userInitiated)
        let bg = bgReader

        group.enter()
        vIn.requestMediaDataWhenReady(on: vQueue) { [self, st] in
            guard !st.videoDone else { return }
            while vIn.isReadyForMoreMediaData {
                var finished = false
                autoreleasepool {
                    if self.isCancelled { finished = true; return }
                    let sbOpt: CMSampleBuffer?
                    if let p = st.pending { sbOpt = p; st.pending = nil } else { sbOpt = vOut.copyNextSampleBuffer() }
                    guard let sb = sbOpt, let pb = CMSampleBufferGetImageBuffer(sb) else { finished = true; return }
                    let pts = CMSampleBufferGetPresentationTimeStamp(sb)
                    let t = CMTimeGetSeconds(CMTimeSubtract(pts, startPTS))
                    let frame = CIImage(cvPixelBuffer: pb).oriented(orientation).atOrigin()
                    let mask = (try? segmenter.mask(for: frame, temporal: true)) ?? nil
                    let videoBG = bg?.frame(at: t)
                    var g: ToneMatch.Gains?
                    if settings.colorMatch, let m = mask {
                        if st.frames % 10 == 0 {
                            let bgForMeasure: CIImage? = settings.background == .blur ? frame : (settings.background == .video ? videoBG : staticBG)
                            if let ng = compositor.measureGains(frame: frame, mask: m, background: bgForMeasure) {
                                st.gains = st.haveGains ? ToneMatch.blend(st.gains, ng, amount: 0.5) : ng
                                st.haveGains = true
                            }
                        }
                        g = st.haveGains ? st.gains : nil
                    }
                    let image = compositor.compose(Compositor.Layers(frame: frame, mask: mask, staticBackground: staticBG, videoBackground: videoBG, gains: g),
                                                   settings: settings, canvas: canvas)
                    guard let pool = adaptor.pixelBufferPool else { st.setFailure(Failure(message: "The video writer stopped (\(writer.error?.localizedDescription ?? "no buffer pool"))."));finished = true; return }
                    var outPB: CVPixelBuffer?
                    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &outPB)
                    guard let dst = outPB else { st.setFailure(Failure(message: "Ran out of memory for video frames.")); finished = true; return }
                    ciContext.render(image, to: dst, bounds: CGRect(origin: .zero, size: canvas), colorSpace: sRGB)
                    if !adaptor.append(dst, withPresentationTime: pts) {
                        st.setFailure(Failure(message: "Writing frame \(st.frames + 1) failed: \(writer.error?.localizedDescription ?? "unknown error")."))
                        finished = true; return
                    }
                    st.frames += 1
                    if st.frames % 3 == 0 { progress(min(0.999, max(0, t / total)), st.frames) }
                }
                if finished {
                    st.videoDone = true
                    vIn.markAsFinished()
                    bg?.close()
                    group.leave()
                    return
                }
            }
        }

        if let ai = aIn, let ao = aOut {
            group.enter()
            ai.requestMediaDataWhenReady(on: aQueue) { [self, st] in
                guard !st.audioDone else { return }
                while ai.isReadyForMoreMediaData {
                    if self.isCancelled || st.failure != nil { st.audioDone = true; ai.markAsFinished(); group.leave(); return }
                    guard let sb = ao.copyNextSampleBuffer() else { st.audioDone = true; ai.markAsFinished(); group.leave(); return }
                    if !ai.append(sb) { st.audioDone = true; ai.markAsFinished(); group.leave(); return }
                }
            }
        }

        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in group.notify(queue: .global()) { c.resume() } }

        if isCancelled {
            reader.cancelReading(); writer.cancelWriting()
            try? FileManager.default.removeItem(at: out)
            throw CancellationError()
        }
        if let f = st.failure {
            reader.cancelReading(); writer.cancelWriting()
            try? FileManager.default.removeItem(at: out)
            throw f
        }
        if reader.status == .failed {
            writer.cancelWriting()
            throw Failure(message: "Reading the video failed: \(reader.error?.localizedDescription ?? "unknown error").")
        }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in writer.finishWriting { c.resume() } }
        guard writer.status == .completed else {
            throw Failure(message: "Saving the video failed: \(writer.error?.localizedDescription ?? "unknown error").")
        }
        // Check the result really has a picture (and sound when the original had sound).
        let check = AVURLAsset(url: out)
        let hasVideo = !((try? await check.loadTracks(withMediaType: .video)) ?? []).isEmpty
        let hasAudio = !((try? await check.loadTracks(withMediaType: .audio)) ?? []).isEmpty
        guard hasVideo, st.frames > 0 else { throw Failure(message: "The finished video came out empty. Please try again.") }
        progress(1, st.frames)
        return ExportResult(url: out, keptAudio: hasAudio, codec: useHEVC ? "HEVC" : "H.264", width: canvasSize.width, height: canvasSize.height,
                            frames: st.frames, seconds: Date().timeIntervalSince(started))
    }
}

/// Mutable export state shared by the writer callbacks (kept in one object so the callbacks never capture local variables).
final class ExportState {
    var pending: CMSampleBuffer?
    var frames = 0
    var gains = ToneMatch.identity
    var haveGains = false
    var videoDone = false
    var audioDone = false
    private let lock = NSLock()
    private var _failure: Error?
    init(first: CMSampleBuffer) { pending = first }
    var failure: Error? { lock.lock(); defer { lock.unlock() }; return _failure }
    func setFailure(_ e: Error) { lock.lock(); if _failure == nil { _failure = e }; lock.unlock() }
}
