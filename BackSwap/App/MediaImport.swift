import AVFoundation
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// App folders for temporary files. Everything in here is safe to delete when no export is running.
enum Staging {
    static func directory(_ name: String) -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    static var importDir: URL { directory("BackSwapImport") }
    static var exportDir: URL { directory("BackSwapExport") }

    static func bytes() -> Int64 {
        directorySize(importDir) + directorySize(exportDir)
    }

    static func directorySize(_ url: URL) -> Int64 {
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let f as URL in e { total += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return total
    }

    static func clear() {
        for d in [importDir, exportDir] {
            if let items = try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil) {
                for i in items { try? FileManager.default.removeItem(at: i) }
            }
        }
    }
}

/// Loads a video picked in the Gallery (PHPickerViewController) and copies it into the app sandbox
/// inside the loader's callback, before iOS deletes its temporary file.
enum GalleryImport {
    static let preferredTypes: [UTType] = [.movie, .mpeg4Movie, .quickTimeMovie, .video, .audiovisualContent]

    /// Type identifiers to try, best first: standard movie types, then any other video type the item has, then whatever it has.
    static func typeIdentifiers(for provider: NSItemProvider) -> [String] {
        var ids = preferredTypes.map { $0.identifier }.filter { provider.hasItemConformingToTypeIdentifier($0) }
        for id in provider.registeredTypeIdentifiers where !ids.contains(id) {
            if UTType(id)?.conforms(to: .audiovisualContent) == true { ids.append(id) }
        }
        if ids.isEmpty, let first = provider.registeredTypeIdentifiers.first { ids.append(first) }
        return ids
    }

    static func load(_ result: PHPickerResult, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let provider = result.itemProvider
        let ids = typeIdentifiers(for: provider)
        guard !ids.isEmpty else { throw AppError("That item isn't a video BackSwap can open.") }
        var lastError: Error?
        for id in ids {
            do { return try await loadOnce(provider, typeIdentifier: id, progress: progress) }
            catch { lastError = error }
        }
        throw lastError ?? AppError("The Gallery didn't hand over that video.")
    }

    private static func loadOnce(_ provider: NSItemProvider, typeIdentifier id: String, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
            let p = provider.loadFileRepresentation(forTypeIdentifier: id) { url, error in
                guard let url = url else {
                    cont.resume(throwing: error ?? AppError("The Gallery didn't hand over the video file."))
                    return
                }
                // Copy NOW: iOS deletes this temporary file as soon as this callback returns.
                var ext = url.pathExtension
                if ext.isEmpty { ext = UTType(id)?.preferredFilenameExtension ?? "mov" }
                let dest = Staging.importDir.appendingPathComponent(UUID().uuidString + "." + ext.lowercased())
                do {
                    try FileManager.default.copyItem(at: url, to: dest)
                    cont.resume(returning: dest)
                } catch {
                    cont.resume(throwing: error)
                }
            }
            // iCloud downloads can take a while: report how far along it is.
            Task.detached {
                var ticks = 0
                while !p.isFinished && !p.isCancelled && ticks < 4000 {
                    ticks += 1
                    progress(p.fractionCompleted)
                    try? await Task.sleep(nanoseconds: 300_000_000)
                }
            }
        }
    }
}

struct VideoInfo {
    var durationMs: Int
    var width: Int
    var height: Int
    var frameRate: Double
    var hasAudio: Bool
    var isHDR: Bool
    var audioBitrate: Int
}

struct AppError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

enum MediaProbe {
    static func probe(url: URL) async throws -> VideoInfo {
        let asset = AVURLAsset(url: url)
        let playable = try await asset.load(.isPlayable)
        let duration = try await asset.load(.duration)
        let vTracks = try await asset.loadTracks(withMediaType: .video)
        let aTracks = try await asset.loadTracks(withMediaType: .audio)
        guard playable, let v = vTracks.first else { throw AppError("This file isn't a video iOS can play. Try a .mov or .mp4.") }
        let natural = try await v.load(.naturalSize)
        let transform = try await v.load(.preferredTransform)
        let fps = try await v.load(.nominalFrameRate)
        let rect = CGRect(origin: .zero, size: natural).applying(transform)
        let seconds = CMTimeGetSeconds(duration)
        guard seconds.isFinite, seconds > 0.2 else { throw AppError("That video is too short or has no readable length.") }
        var abr = 0
        if let a = aTracks.first { abr = Int((try? await a.load(.estimatedDataRate)) ?? 0) }
        return VideoInfo(durationMs: Int((seconds * 1000).rounded()),
                         width: max(2, Int(abs(rect.width).rounded())),
                         height: max(2, Int(abs(rect.height).rounded())),
                         frameRate: fps > 0 ? Double(fps) : 30,
                         hasAudio: !aTracks.isEmpty,
                         isHDR: v.hasMediaCharacteristic(.containsHDRVideo),
                         audioBitrate: abr)
    }

    static func makeThumbnail(url: URL, to dest: URL, atMs: Int = 500) async -> Bool {
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 480, height: 480)
        for t in [CMTime(value: CMTimeValue(atMs), timescale: 1000), .zero] {
            if let result = try? await gen.image(at: t), let data = UIImage(cgImage: result.image).jpegData(compressionQuality: 0.8) {
                do { try data.write(to: dest, options: .atomic); return true } catch { continue }
            }
        }
        return false
    }
}
