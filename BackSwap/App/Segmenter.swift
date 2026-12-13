import CoreImage
import CoreVideo
import Foundation
import Vision

/// On-device person cutout with Apple Vision (VNGeneratePersonSegmentationRequest), one mask per frame.
/// The mask is cleaned up (edge refine + temporal smoothing between frames) before it is used.
final class Segmenter {
    enum Quality { case fast, balanced, accurate }

    private let request = VNGeneratePersonSegmentationRequest()
    private let sequence = VNSequenceRequestHandler()
    private var smoother: MaskSmoother
    private(set) var lastPersonCoverage: Double = 0

    init(quality: Quality, smoothing: Double) {
        switch quality {
        case .fast: request.qualityLevel = .fast
        case .balanced: request.qualityLevel = .balanced
        case .accurate: request.qualityLevel = .accurate
        }
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        smoother = MaskSmoother(smoothing: smoothing, refineEdges: true)
    }

    func setSmoothing(_ s: Double) { smoother.setSmoothing(s) }
    func resetSmoothing() { smoother.reset() }

    /// The person mask for one upright frame, at Vision's mask size (scaled to the frame by the compositor).
    /// White = person. nil only if Vision failed; "no person" gives an all-black mask.
    func mask(for image: CIImage, temporal: Bool) throws -> CIImage? {
        try sequence.perform([request], on: image)
        guard let buffer = request.results?.first?.pixelBuffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        guard w > 0, h > 0, let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h)
        let src = base.assumingMemoryBound(to: UInt8.self)
        bytes.withUnsafeMutableBufferPointer { dst in
            for y in 0..<h {
                (dst.baseAddress! + y * w).update(from: src + y * rowBytes, count: w)
            }
        }
        if !temporal { smoother.reset() }
        smoother.process(&bytes, width: w, height: h)
        var sum = 0
        var i = 0
        while i < bytes.count { sum += Int(bytes[i]); i += 16 }
        lastPersonCoverage = Double(sum) / (Double(max(1, bytes.count / 16)) * 255)
        return CIImage(bitmapData: Data(bytes), bytesPerRow: w, size: CGSize(width: w, height: h), format: .L8, colorSpace: nil)
    }
}
