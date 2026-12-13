import Photos
import Foundation

enum PhotoSaverError: LocalizedError {
    case denied
    case failed(String)
    var errorDescription: String? {
        switch self {
        case .denied: return "BackSwap needs permission to save videos. Open Settings > BackSwap > Photos and choose Add Photos Only or Full Access."
        case .failed(let m): return m
        }
    }
}

/// Saves finished videos to the "BackSwap" album in Photos.
enum PhotoSaver {
    static let albumName = "BackSwap"

    static func requestAccess() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return status == .authorized || status == .limited
    }

    private static func perform(_ block: @escaping () -> Void) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges(block) { ok, error in
                if let error = error { cont.resume(throwing: error) }
                else if !ok { cont.resume(throwing: PhotoSaverError.failed("Photos refused the change.")) }
                else { cont.resume() }
            }
        }
    }

    private static func findAlbum() -> PHAssetCollection? {
        let opts = PHFetchOptions()
        opts.predicate = NSPredicate(format: "title = %@", albumName)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: opts).firstObject
    }

    /// The BackSwap album (created on first use). nil if it can't be created: videos are then saved to the main library.
    static func album() async -> PHAssetCollection? {
        if let a = findAlbum() { return a }
        do { try await perform { _ = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: albumName) } } catch { return nil }
        return findAlbum()
    }

    static func saveVideo(at url: URL, to album: PHAssetCollection?) async throws {
        try await perform {
            guard let request = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url) else { return }
            if let album = album,
               let albumRequest = PHAssetCollectionChangeRequest(for: album),
               let placeholder = request.placeholderForCreatedAsset {
                albumRequest.addAssets([placeholder] as NSArray)
            }
        }
    }
}
