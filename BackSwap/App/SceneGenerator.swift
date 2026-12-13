import CoreGraphics
import Foundation
import ImageIO
import Security
import UniformTypeIdentifiers

/// "AI Scene": turns a text prompt into a background picture with a free Hugging Face Gradio Space (no key needed).
///
/// Protocol (Gradio 5/6, verified live 13 Dec 2026):
///   POST {space}/gradio_api/call/{fn}  {"data": [...]}        -> {"event_id": "..."}
///   GET  {space}/gradio_api/call/{fn}/{event_id}  (SSE)       -> event: complete / data: [{"url": ".../file=...webp", ...}, seed]
///   GET  the returned file URL                                -> the picture
/// Fallback: FLUX.1 schnell -> Z-Image Turbo -> your own Space (Settings) -> FLUX.1 schnell backup. Spaces that answer
/// "quota exceeded" rest 15 minutes. An optional free Hugging Face token (Keychain) gives your own free daily quota.
final class SceneGenerator {
    static let shared = SceneGenerator()

    struct Result {
        var jpegURL: URL
        var image: CGImage
        var provider: SceneProvider
        var seconds: Double
    }

    enum SceneError: LocalizedError {
        case offline
        case allBusy(String)
        case failed(String)
        var errorDescription: String? {
            switch self {
            case .offline: return "You're offline, so AI Scene can't run. Connect to the internet and tap Retry."
            case .allBusy(let d): return "The free AI picture Spaces are busy or your free AI quota is used up for now (\(d)). It refills during the day: tap Retry in a few minutes, or add a free Hugging Face token in Settings."
            case .failed(let d): return "AI Scene didn't work this time: \(d). Tap Retry."
            }
        }
    }

    private let lock = NSLock()
    private var cooldown: [String: Double] = [:]
    private var lastStatus = "Ready. Free AI: FLUX.1 schnell → Z-Image Turbo → FLUX.1 schnell backup."
    private var detectedCustom: SceneProvider?

    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 60
        c.timeoutIntervalForResource = 240
        c.httpAdditionalHeaders = ["User-Agent": "BackSwap/1.0 (iOS)"]
        return URLSession(configuration: c)
    }()

    private func withLock<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
    var status: String { withLock { lastStatus } }
    private func setStatus(_ s: String) { withLock { lastStatus = s } }

    static let customURLKey = "backswap.aiscene.customSpace"
    var customSpaceURL: String {
        get { UserDefaults.standard.string(forKey: SceneGenerator.customURLKey) ?? "" }
        set {
            UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: SceneGenerator.customURLKey)
            withLock { detectedCustom = nil }
        }
    }

    var hasToken: Bool { !(Keychain.read() ?? "").isEmpty }
    func setToken(_ token: String) {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { Keychain.delete() } else { Keychain.save(t) }
    }

    static var scenesDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("AIScenes", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// Saved AI scenes, newest first (kept between launches, at most 12).
    static func savedScenes() -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: scenesDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return items.filter { $0.pathExtension.lowercased() == "jpg" }.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a > b
        }
    }

    static func prune(keep: Int = 12) {
        for u in savedScenes().dropFirst(keep) { try? FileManager.default.removeItem(at: u) }
    }

    // MARK: Generate

    func generate(prompt: String, aspectWidth: Int, aspectHeight: Int, onProgress: @escaping (String) -> Void = { _ in }) async throws -> Result {
        let size = SceneCatalog.requestSize(aspectWidth: aspectWidth, aspectHeight: aspectHeight)
        let full = SceneCatalog.enrichedPrompt(prompt)
        let token = Keychain.read()
        let custom = await customProvider(token: token)
        let order = SceneProviderChain.order(builtIns: SceneCatalog.builtIns, custom: custom, cooldownUntil: withLock { cooldown },
                                             now: Date().timeIntervalSince1970)
        var problems: [String] = []
        var sawQuota = false
        for p in order {
            onProgress("Painting your scene with \(p.name)…")
            for attempt in 0..<2 {
                let t0 = Date()
                do {
                    let cg = try await run(provider: p, prompt: full, width: size.width, height: size.height, token: token)
                    let secs = Date().timeIntervalSince(t0)
                    let url = SceneGenerator.scenesDir.appendingPathComponent("scene-\(Int(Date().timeIntervalSince1970 * 1000)).jpg")
                    guard SceneGenerator.writeJPEG(cg, to: url) else { throw SceneError.failed("the picture could not be saved") }
                    SceneGenerator.prune()
                    setStatus("Working ✓ — last scene made by \(p.name) in \(Int(secs.rounded())) s")
                    return Result(jpegURL: url, image: cg, provider: p, seconds: secs)
                } catch let e as URLError where [.notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff].contains(e.code) {
                    setStatus("Offline — connect to the internet to use AI Scene")
                    throw SceneError.offline
                } catch {
                    let msg: String
                    if case SceneError.failed(let d) = error { msg = d } else { msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
                    if SceneProviderChain.isQuotaOrBusy(msg) {
                        sawQuota = true
                        withLock { cooldown[p.id] = Date().timeIntervalSince1970 + SceneProviderChain.cooldownSeconds }
                        problems.append("\(p.name): quota/busy")
                        break
                    }
                    if attempt == 1 { problems.append("\(p.name): \(msg)") }
                }
            }
        }
        let detail = problems.joined(separator: "; ")
        setStatus("Not working right now — \(detail)")
        if sawQuota && problems.allSatisfy({ $0.hasSuffix("quota/busy") }) { throw SceneError.allBusy("every Space said its free quota is used up") }
        throw sawQuota ? SceneError.allBusy(detail) : SceneError.failed(detail.isEmpty ? "no AI Space answered" : detail)
    }

    private func run(provider p: SceneProvider, prompt: String, width: Int, height: Int, token: String?) async throws -> CGImage {
        var call = request(p.callURL, token: token)
        call.httpMethod = "POST"
        call.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload = p.style.payload(prompt: prompt, width: width, height: height, seed: Int.random(in: 0..<2_000_000_000))
        call.httpBody = JSONValue.object(["data": .array(payload)]).encodedString().data(using: .utf8)
        let (callData, callResp) = try await session.data(for: call)
        try check(callResp, callData, step: "start")
        guard let eventID = JSONValue.parse(String(decoding: callData, as: UTF8.self))?["event_id"]?.stringValue else {
            throw SceneError.failed("the Space did not start the job")
        }

        var stream = request(p.streamURL(eventID: eventID), token: token)
        stream.timeoutInterval = 240
        stream.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let (bytes, streamResp) = try await session.bytes(for: stream)
        try check(streamResp, nil, step: "result")
        var parser = GradioSSEParser()
        var outcome: GradioOutcome?
        for try await line in bytes.lines {
            if let o = parser.feed(line: line) { outcome = o; break }
        }
        if outcome == nil { outcome = parser.finish() }
        guard let result = outcome else { throw SceneError.failed("the Space closed the connection without a picture") }
        let data: JSONValue
        switch result {
        case .error(let m): throw SceneError.failed(m)
        case .complete(let d): data = d
        }
        guard let file = SceneAPIStyle.outputFile(from: data), let urlString = file.url ?? file.path.map(p.fileURL) else {
            throw SceneError.failed("the Space answered without a picture")
        }
        let (imgData, imgResp) = try await session.data(for: request(urlString, token: token))
        try check(imgResp, imgData, step: "download")
        guard let src = CGImageSourceCreateWithData(imgData as CFData, nil), let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw SceneError.failed("the picture from the Space could not be read")
        }
        guard cg.width >= 64, cg.height >= 64 else { throw SceneError.failed("the Space returned an empty picture") }
        return cg
    }

    private func request(_ url: String, token: String?) -> URLRequest {
        var r = URLRequest(url: URL(string: url) ?? URL(string: "https://huggingface.co")!)
        if let t = token, !t.isEmpty { r.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization") }
        return r
    }

    private func check(_ resp: URLResponse, _ data: Data?, step: String) throws {
        guard let h = resp as? HTTPURLResponse else { return }
        guard (200..<300).contains(h.statusCode) else {
            let text = data.map { String(decoding: $0.prefix(300), as: UTF8.self) } ?? ""
            if h.statusCode == 429 { throw SceneError.failed("429 too many requests") }
            if h.statusCode == 401 || h.statusCode == 403 { throw SceneError.failed("the Space refused access (\(h.statusCode)); check your Hugging Face token") }
            throw SceneError.failed("\(step) failed with HTTP \(h.statusCode) \(text)")
        }
    }

    static func writeJPEG(_ image: CGImage, to url: URL) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.94] as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }

    private func customProvider(token: String?) async -> SceneProvider? {
        guard let base = SceneCatalog.normalizeSpaceURL(customSpaceURL) else { return nil }
        if let c = withLock({ detectedCustom }), c.baseURL == base { return c }
        for prefix in ["/gradio_api", ""] {
            guard let (d, r) = try? await session.data(for: request(base + prefix + "/info", token: token)),
                  (r as? HTTPURLResponse)?.statusCode == 200,
                  let named = JSONValue.parse(String(decoding: d, as: UTF8.self))?["named_endpoints"]?.objectValue,
                  let style = SceneAPIStyle.detect(endpoints: Array(named.keys)) else { continue }
            let p = SceneProvider(id: "custom:" + base, name: "Your Space", baseURL: base, apiPrefix: prefix, style: style, builtIn: false)
            withLock { detectedCustom = p }
            return p
        }
        return nil
    }

    /// One real generation with a short prompt, for the Settings "Test AI Scene" button.
    func selfTest() async -> String {
        do {
            let r = try await generate(prompt: "soft blue studio backdrop", aspectWidth: 9, aspectHeight: 16)
            try? FileManager.default.removeItem(at: r.jpegURL)
            return "AI Scene works ✓ \(r.provider.name) made a \(r.image.width)×\(r.image.height) picture in \(Int(r.seconds.rounded())) s (tested just now)."
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

/// The optional Hugging Face token, kept in the iOS Keychain (this device only).
enum Keychain {
    private static let service = "com.bobbymedia.backswap.hf-token"
    private static let account = "huggingface"

    static func save(_ value: String) {
        delete()
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecValueData as String: Data(value.utf8),
                                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        SecItemAdd(q as CFDictionary, nil)
    }

    static func read() -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func delete() {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
    }
}
