import AVFoundation
import CoreImage
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum SheetKind: String, Identifiable {
    case galleryVideo, files, photoBackground, videoBackground, settings, export
    var id: String { rawValue }
}

/// App state: the picked video, editor settings, backgrounds, preview and export.
final class AppModel: ObservableObject {
    // Video
    @Published var videoURL: URL?
    @Published var info: VideoInfo?
    @Published var importing = false
    @Published var importProgress: Double = 0

    // Editor
    @Published var settings: EditSettings { didSet { settingsChanged(old: oldValue) } }
    @Published var scrubTime: Double = 0
    @Published var previewImage: UIImage?
    @Published var previewBusy = false
    @Published var personFound = true

    // Backgrounds
    @Published var photoBackground: CIImage?
    @Published var photoThumb: UIImage?
    @Published var bgVideoURL: URL?
    @Published var bgVideoDuration: Double = 0
    @Published var bgVideoThumb: UIImage?
    @Published var aiScenes: [URL] = []
    @Published var selectedScene: URL?
    @Published var aiSceneImage: CIImage?
    @Published var aiBusy = false
    @Published var aiStatus = ""
    @Published var aiError: String?
    @Published var aiPrompt = ""

    // Export
    @Published var exporting = false
    @Published var exportProgress: Double = 0
    @Published var exportFrames = 0
    @Published var exportStarted = Date()
    @Published var exportResult: ExportResult?
    @Published var exportError: String?
    @Published var savedToPhotos = false

    @Published var banner: Banner?
    @Published var sheet: SheetKind?

    private let store = SettingsStore(store: UserDefaults.standard)
    private let renderer = PreviewRenderer()
    private let loadContext = CIContext(options: [.cacheIntermediates: false])
    private var exporter: Exporter?
    private var frameInFlight = false
    private var pendingFrameTime: Double?
    private var composeInFlight = false
    private var composePending = false
    private var saveWork: DispatchWorkItem?

    init() {
        settings = SettingsStore(store: UserDefaults.standard).load()
        aiScenes = SceneGenerator.savedScenes()
    }

    func show(_ text: String, _ kind: Banner.Kind = .info) {
        DispatchQueue.main.async {
            self.banner = Banner(kind: kind, text: text)
            let id = self.banner?.id
            DispatchQueue.main.asyncAfter(deadline: .now() + (kind == .error ? 7 : 4)) { if self.banner?.id == id { self.banner = nil } }
        }
    }

    // MARK: Import

    func importFromGallery(_ result: PHPickerResult?) {
        guard let r = result else { return }
        importing = true; importProgress = 0
        Task {
            do {
                let url = try await GalleryImport.load(r) { p in DispatchQueue.main.async { self.importProgress = p } }
                await openVideo(url)
            } catch {
                await MainActor.run { self.importing = false; self.show(error.localizedDescription, .error) }
            }
        }
    }

    func importFromFiles(_ url: URL) {
        importing = true; importProgress = 0
        Task {
            // asCopy picker: the file is already ours; move it into the app's import folder.
            let dest = Staging.importDir.appendingPathComponent(UUID().uuidString + "." + (url.pathExtension.isEmpty ? "mov" : url.pathExtension))
            do {
                try? FileManager.default.removeItem(at: dest)
                do { try FileManager.default.moveItem(at: url, to: dest) } catch { try FileManager.default.copyItem(at: url, to: dest) }
                await openVideo(dest)
            } catch {
                await MainActor.run { self.importing = false; self.show("Couldn't open that file: \(error.localizedDescription)", .error) }
            }
        }
    }

    private func openVideo(_ url: URL) async {
        do {
            let i = try await MediaProbe.probe(url: url)
            await renderer.setVideo(url)
            await MainActor.run {
                self.videoURL = url
                self.info = i
                self.scrubTime = min(1.0, Double(i.durationMs) / 2000)
                self.importing = false
                self.previewImage = nil
                self.requestFrame()
            }
        } catch {
            await MainActor.run { self.importing = false; self.show(error.localizedDescription, .error) }
        }
    }

    func closeVideo() {
        exporter?.cancel()
        videoURL = nil; info = nil; previewImage = nil; exportResult = nil
        Task { await renderer.setVideo(nil) }
        Staging.clear()
    }

    // MARK: Backgrounds

    func importPhotoBackground(_ result: PHPickerResult?) {
        guard let r = result else { return }
        let provider = r.itemProvider
        let type = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .image) == true }) ?? UTType.image.identifier
        provider.loadDataRepresentation(forTypeIdentifier: type) { data, error in
            guard let d = data, let img = BackgroundFactory.loadImage(data: d, context: self.loadContext) else {
                self.show("Couldn't open that photo. Try another one.", .error); return
            }
            let thumb = self.loadContext.createCGImage(img, from: img.extent).map { UIImage(cgImage: $0) }
            DispatchQueue.main.async {
                self.photoBackground = img
                self.photoThumb = thumb
                self.settings.background = .photo
            }
        }
    }

    func importVideoBackground(_ result: PHPickerResult?) {
        guard let r = result else { return }
        Task {
            do {
                let url = try await GalleryImport.load(r) { _ in }
                let i = try await MediaProbe.probe(url: url)
                let thumbURL = Staging.importDir.appendingPathComponent(UUID().uuidString + ".jpg")
                _ = await MediaProbe.makeThumbnail(url: url, to: thumbURL)
                let thumb = UIImage(contentsOfFile: thumbURL.path)
                let d = Double(i.durationMs) / 1000
                await renderer.setBackgroundVideo(url, duration: d)
                await MainActor.run {
                    self.bgVideoURL = url
                    self.bgVideoDuration = d
                    self.bgVideoThumb = thumb
                    self.settings.backgroundVideoTrimStart = 0
                    self.settings.background = .video
                    self.recompose()
                }
            } catch {
                self.show("Couldn't open that background video: \(error.localizedDescription)", .error)
            }
        }
    }

    func selectScene(_ url: URL) {
        guard let d = try? Data(contentsOf: url), let img = BackgroundFactory.loadImage(data: d, context: loadContext) else {
            show("That AI scene couldn't be opened.", .error); return
        }
        selectedScene = url
        aiSceneImage = img
        settings.background = .aiScene
    }

    func deleteScene(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        aiScenes = SceneGenerator.savedScenes()
        if selectedScene == url { selectedScene = nil; aiSceneImage = nil; recompose() }
    }

    func generateScene() {
        guard !aiBusy else { return }
        let prompt = aiPrompt
        let canvas = canvasSize()
        aiBusy = true; aiError = nil; aiStatus = "Starting…"
        Task {
            do {
                let r = try await SceneGenerator.shared.generate(prompt: prompt, aspectWidth: canvas.width, aspectHeight: canvas.height) { s in
                    DispatchQueue.main.async { self.aiStatus = s }
                }
                await MainActor.run {
                    self.aiBusy = false
                    self.aiStatus = "Made by \(r.provider.name) in \(Int(r.seconds.rounded())) s"
                    self.aiScenes = SceneGenerator.savedScenes()
                    self.selectScene(r.jpegURL)
                }
            } catch {
                await MainActor.run {
                    self.aiBusy = false
                    self.aiStatus = ""
                    self.aiError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                }
            }
        }
    }

    // MARK: Preview

    func canvasSize() -> (width: Int, height: Int) {
        guard let i = info else { return (1080, 1920) }
        return FramingMath.canvasSize(sourceWidth: i.width, sourceHeight: i.height, framing: settings.framing)
    }

    private func settingsChanged(old: EditSettings) {
        var clamped = settings
        clamped.clamp()
        if clamped != settings { settings = clamped }
        saveWork?.cancel()
        let s = settings
        let w = DispatchWorkItem { [store] in store.save(s) }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
        if videoURL != nil { recompose() }
    }

    /// Scrubbed to a new time: load (and cut out) that frame. Newest request wins; requests never pile up.
    func requestFrame() {
        pendingFrameTime = scrubTime
        guard !frameInFlight else { return }
        pumpFrame()
    }

    private func pumpFrame() {
        guard let t = pendingFrameTime else { return }
        pendingFrameTime = nil
        frameInFlight = true
        previewBusy = true
        Task {
            let ok = await renderer.loadFrame(at: t)
            let found = await renderer.personFound
            await MainActor.run {
                self.frameInFlight = false
                self.personFound = found
                if !ok && self.previewImage == nil { self.show("Couldn't read that part of the video.", .error) }
                if self.pendingFrameTime != nil { self.pumpFrame() } else { self.recompose() }
            }
        }
    }

    /// Settings changed: re-composite the cached frame (fast).
    func recompose() {
        guard !composeInFlight else { composePending = true; return }
        guard let i = info else { return }
        composeInFlight = true
        composePending = false
        let s = settings, photo = photoBackground, scene = aiSceneImage
        Task {
            let img = await renderer.render(settings: s, sourceWidth: i.width, sourceHeight: i.height, photo: photo, aiScene: scene)
            await MainActor.run {
                if let img = img { self.previewImage = img }
                self.composeInFlight = false
                self.previewBusy = self.frameInFlight
                if self.composePending { self.recompose() }
            }
        }
    }

    // MARK: Export

    func startExport() {
        guard let url = videoURL, !exporting else { return }
        if settings.background == .video && bgVideoURL == nil {
            exportResult = nil
            exportError = "Pick a background video first (Background → Video), or choose another background."
            return
        }
        let job = ExportJob(videoURL: url, settings: settings, photo: photoBackground, aiScene: aiSceneImage, backgroundVideoURL: bgVideoURL)
        let ex = Exporter()
        exporter = ex
        exporting = true; exportProgress = 0; exportFrames = 0; exportStarted = Date(); exportResult = nil; exportError = nil; savedToPhotos = false
        UIApplication.shared.isIdleTimerDisabled = true
        let bgTask = BackgroundTaskBox()
        bgTask.id = UIApplication.shared.beginBackgroundTask(withName: "BackSwap export") { bgTask.end() }
        Task {
            do {
                let r = try await ex.run(job) { p, f in
                    DispatchQueue.main.async { self.exportProgress = p; self.exportFrames = f }
                }
                await MainActor.run { self.exportResult = r }
                await saveToPhotos(r.url)
            } catch is CancellationError {
                await MainActor.run { self.exportError = nil }
            } catch {
                await MainActor.run { self.exportError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
            }
            await MainActor.run {
                self.exporting = false
                self.exporter = nil
                UIApplication.shared.isIdleTimerDisabled = false
                bgTask.end()
            }
        }
    }

    func cancelExport() { exporter?.cancel() }

    func saveToPhotos(_ url: URL) async {
        guard await PhotoSaver.requestAccess() else {
            await MainActor.run { self.show(PhotoSaverError.denied.localizedDescription, .error) }
            return
        }
        do {
            let album = await PhotoSaver.album()
            try await PhotoSaver.saveVideo(at: url, to: album)
            await MainActor.run { self.savedToPhotos = true }
        } catch {
            await MainActor.run { self.show("Couldn't save to Photos: \(error.localizedDescription). Use Share instead.", .error) }
        }
    }
}

extension UserDefaults: KeyValueStore {}

/// Lets iOS give the export a little extra time if the app is sent to the background.
final class BackgroundTaskBox {
    var id: UIBackgroundTaskIdentifier = .invalid
    func end() {
        DispatchQueue.main.async {
            if self.id != .invalid { UIApplication.shared.endBackgroundTask(self.id); self.id = .invalid }
        }
    }
}
