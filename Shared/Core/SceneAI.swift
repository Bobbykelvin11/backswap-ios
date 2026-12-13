import Foundation

/// The request shape each supported free text-to-image Space understands.
public enum SceneAPIStyle: String, Codable, CaseIterable {
    /// black-forest-labs/FLUX.1-schnell and copies: fn "infer" (prompt, seed, randomize_seed, width, height, steps) -> [image, seed].
    case fluxSchnell
    /// mrfakename/Z-Image-Turbo: fn "generate_image" (prompt, height, width, steps, seed, randomize_seed) -> [image, seed].
    case zImageTurbo

    public var function: String {
        switch self {
        case .fluxSchnell: return "infer"
        case .zImageTurbo: return "generate_image"
        }
    }

    /// The "data" array for POST /gradio_api/call/<fn>.
    public func payload(prompt: String, width: Int, height: Int, seed: Int) -> [JSONValue] {
        switch self {
        case .fluxSchnell:
            return [.string(prompt), .number(Double(seed)), .bool(false), .number(Double(width)), .number(Double(height)), .number(4)]
        case .zImageTurbo:
            return [.string(prompt), .number(Double(height)), .number(Double(width)), .number(9), .number(Double(seed)), .bool(false)]
        }
    }

    /// Recognises a Space from its /gradio_api/info named endpoints (for the user's own or duplicated Space).
    public static func detect(endpoints: [String]) -> SceneAPIStyle? {
        let names = Set(endpoints.map { $0.hasPrefix("/") ? String($0.dropFirst()) : $0 })
        if names.contains("generate_image") { return .zImageTurbo }
        if names.contains("infer") { return .fluxSchnell }
        return nil
    }

    /// The picture's URL (or server path) in a "complete" answer: the first output is the image (FileData, or a bare string).
    public static func outputFile(from data: JSONValue) -> (url: String?, path: String?)? {
        guard var f = data[0] else { return nil }
        // Some Spaces answer with a gallery: [[{image: FileData, caption}], ...] -> take the first image.
        if let a = f.arrayValue, let first = a.first { f = first }
        if let img = f["image"], img.objectValue != nil || img.stringValue != nil { f = img }
        if let s = f.stringValue {
            if s.isEmpty { return nil }
            return (s.hasPrefix("http") ? s : nil, s.hasPrefix("http") ? nil : s)
        }
        let url = f["url"]?.stringValue, path = f["path"]?.stringValue
        if (url ?? "").isEmpty && (path ?? "").isEmpty { return nil }
        return ((url ?? "").isEmpty ? nil : url, (path ?? "").isEmpty ? nil : path)
    }
}

/// One free Hugging Face Gradio Space that turns a text prompt into a picture.
public struct SceneProvider: Equatable, Codable {
    public var id: String
    public var name: String
    public var baseURL: String
    public var apiPrefix: String
    public var style: SceneAPIStyle
    public var builtIn: Bool

    public init(id: String, name: String, baseURL: String, apiPrefix: String = "/gradio_api", style: SceneAPIStyle, builtIn: Bool) {
        self.id = id; self.name = name; self.baseURL = baseURL; self.apiPrefix = apiPrefix; self.style = style; self.builtIn = builtIn
    }

    public var apiBase: String { baseURL + apiPrefix }
    public var callURL: String { apiBase + "/call/" + style.function }
    public func streamURL(eventID: String) -> String { callURL + "/" + eventID }
    public func fileURL(path: String) -> String { path.hasPrefix("http") ? path : apiBase + "/file=" + path }
}

public enum SceneCatalog {
    /// Verified live from the build box on 13 Dec 2026 without any key (see NOTES): FLUX.1 schnell ~5 s, Z-Image Turbo ~10 s, copy ~20 s.
    public static let fluxSchnell = SceneProvider(id: "black-forest-labs/FLUX.1-schnell", name: "FLUX.1 schnell",
                                                  baseURL: "https://black-forest-labs-flux-1-schnell.hf.space", style: .fluxSchnell, builtIn: true)
    public static let zImage = SceneProvider(id: "mrfakename/Z-Image-Turbo", name: "Z-Image Turbo",
                                             baseURL: "https://mrfakename-z-image-turbo.hf.space", style: .zImageTurbo, builtIn: true)
    public static let fluxCopy = SceneProvider(id: "evalstate/flux1_schnell", name: "FLUX.1 schnell (backup)",
                                               baseURL: "https://evalstate-flux1-schnell.hf.space", style: .fluxSchnell, builtIn: true)
    public static let builtIns: [SceneProvider] = [fluxSchnell, zImage, fluxCopy]

    /// Turns what a user pastes (a Space page URL, an hf.space URL, or "owner/name") into the Space's base URL.
    public static func normalizeSpaceURL(_ input: String) -> String? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }
        while s.hasSuffix("/") { s.removeLast() }
        func host(_ owner: String, _ name: String) -> String {
            let sub = (owner + "-" + name).lowercased().replacingOccurrences(of: "_", with: "-").replacingOccurrences(of: ".", with: "-")
            return "https://" + sub + ".hf.space"
        }
        for prefix in ["https://huggingface.co/spaces/", "http://huggingface.co/spaces/", "huggingface.co/spaces/", "https://hf.co/spaces/"] {
            if s.lowercased().hasPrefix(prefix) {
                let parts = s.dropFirst(prefix.count).split(separator: "/").map(String.init)
                guard parts.count >= 2 else { return nil }
                return host(parts[0], parts[1])
            }
        }
        if s.lowercased().hasPrefix("https://") || s.lowercased().hasPrefix("http://") {
            guard let u = URL(string: s), let h = u.host, let scheme = u.scheme else { return nil }
            var base = scheme + "://" + h
            if let p = u.port { base += ":\(p)" }
            return base
        }
        let parts = s.split(separator: "/").map(String.init)
        if parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty, !s.contains(" ") { return host(parts[0], parts[1]) }
        return nil
    }

    /// Picture size to ask for: the output's aspect ratio, longest side 1024, both sides multiples of 16 (and at least 256).
    public static func requestSize(aspectWidth: Int, aspectHeight: Int, longSide: Int = 1024) -> (width: Int, height: Int) {
        let aw = Double(max(1, aspectWidth)), ah = Double(max(1, aspectHeight))
        let r = min(max(aw / ah, 0.4), 2.5)
        var w: Double, h: Double
        if r >= 1 { w = Double(longSide); h = w / r } else { h = Double(longSide); w = h * r }
        func snap(_ v: Double) -> Int { max(256, Int((v / 16).rounded()) * 16) }
        return (snap(w), snap(h))
    }

    /// Adds background-friendly wording so the scene has no people in it (the person comes from your video).
    public static func enrichedPrompt(_ prompt: String) -> String {
        let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = p.isEmpty ? "modern studio with soft lighting" : p
        return base + ", empty background scene, no people, photorealistic, high detail, natural light"
    }

    public static let suggestions: [String] = [
        "Lagos city skyline at night with lights",
        "Luxury living room with warm lights",
        "Beach at sunset with palm trees",
        "Neon purple studio with smoke",
        "Modern office with big windows",
        "Private jet cabin interior",
        "Podcast studio with microphone and LED lights",
        "Snowy mountains on a sunny day",
    ]
}

/// Picks which Space to try next.
public enum SceneProviderChain {
    /// Built-in Space #1, #2, then the user's own Space (if set), then the other built-ins. Spaces that recently said
    /// "quota exceeded" / "busy" go to the end (soonest-free first) instead of being dropped, because free quota refills.
    public static func order(builtIns: [SceneProvider], custom: SceneProvider?, cooldownUntil: [String: Double], now: Double) -> [SceneProvider] {
        var base: [SceneProvider] = []
        for (i, p) in builtIns.enumerated() {
            base.append(p)
            if i == 1, let c = custom { base.append(c) }
        }
        if builtIns.count < 2, let c = custom { base.append(c) }
        var seen = Set<String>()
        base = base.filter { seen.insert($0.id).inserted }
        let ready = base.filter { (cooldownUntil[$0.id] ?? 0) <= now }
        let cooling = base.filter { (cooldownUntil[$0.id] ?? 0) > now }.sorted { (cooldownUntil[$0.id] ?? 0) < (cooldownUntil[$1.id] ?? 0) }
        return ready + cooling
    }

    public static func isQuotaOrBusy(_ message: String) -> Bool {
        let m = message.lowercased()
        return ["quota", "zerogpu", "runs limit", "exceeded", "too many requests", "429", "queue is full", "busy", "no gpu",
                "gpu task aborted", "rate limit"].contains { m.contains($0) }
    }

    public static let cooldownSeconds: Double = 15 * 60
}
