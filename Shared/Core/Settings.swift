import Foundation

public struct RGBColor: Equatable, Codable {
    public var r: Double, g: Double, b: Double
    public init(r: Double, g: Double, b: Double) { self.r = r; self.g = g; self.b = b }

    public init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        r = Double((v >> 16) & 0xFF) / 255; g = Double((v >> 8) & 0xFF) / 255; b = Double(v & 0xFF) / 255
    }

    public var hex: String {
        func c(_ x: Double) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", c(r), c(g), c(b))
    }

    public var luminance: Double { 0.2126 * r + 0.7152 * g + 0.0722 * b }
}

public enum BackgroundKind: String, Codable, CaseIterable, Identifiable {
    case blur, color, preset, photo, video, aiScene
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .blur: return "Blur"
        case .color: return "Color"
        case .preset: return "Presets"
        case .photo: return "Photo"
        case .video: return "Video"
        case .aiScene: return "AI Scene"
        }
    }
    public var symbol: String {
        switch self {
        case .blur: return "drop.halffull"
        case .color: return "paintpalette.fill"
        case .preset: return "square.grid.2x2.fill"
        case .photo: return "photo.fill"
        case .video: return "film.fill"
        case .aiScene: return "sparkles"
        }
    }
}

/// Backgrounds drawn in code, so BackSwap works fully offline.
public struct BackgroundPreset: Equatable, Codable, Identifiable {
    public enum Kind: String, Codable { case linear, radial }
    public var id: String
    public var name: String
    public var kind: Kind
    public var colors: [RGBColor]   // 2 stops: top/inner -> bottom/outer
    public init(id: String, name: String, kind: Kind, colors: [RGBColor]) { self.id = id; self.name = name; self.kind = kind; self.colors = colors }

    public static let all: [BackgroundPreset] = [
        BackgroundPreset(id: "studio", name: "Studio Grey", kind: .radial, colors: [RGBColor(hex: "#6E7480")!, RGBColor(hex: "#1B1E24")!]),
        BackgroundPreset(id: "warm", name: "Warm Studio", kind: .radial, colors: [RGBColor(hex: "#F2B880")!, RGBColor(hex: "#5A2E1A")!]),
        BackgroundPreset(id: "sunset", name: "Sunset", kind: .linear, colors: [RGBColor(hex: "#FF7E5F")!, RGBColor(hex: "#3B1C5A")!]),
        BackgroundPreset(id: "ocean", name: "Ocean", kind: .linear, colors: [RGBColor(hex: "#36D1DC")!, RGBColor(hex: "#1A2A6C")!]),
        BackgroundPreset(id: "neon", name: "Neon Night", kind: .radial, colors: [RGBColor(hex: "#C04CFD")!, RGBColor(hex: "#0B0320")!]),
        BackgroundPreset(id: "mint", name: "Fresh Mint", kind: .linear, colors: [RGBColor(hex: "#B8F5D0")!, RGBColor(hex: "#1E7A5A")!]),
        BackgroundPreset(id: "white", name: "Clean White", kind: .radial, colors: [RGBColor(hex: "#FFFFFF")!, RGBColor(hex: "#D9DCE1")!]),
        BackgroundPreset(id: "green", name: "Green Screen", kind: .linear, colors: [RGBColor(hex: "#00B140")!, RGBColor(hex: "#00B140")!]),
        BackgroundPreset(id: "black", name: "Pure Black", kind: .linear, colors: [RGBColor(hex: "#000000")!, RGBColor(hex: "#000000")!]),
    ]

    public static func find(_ id: String) -> BackgroundPreset { all.first { $0.id == id } ?? all[0] }
}

public enum VideoCodecChoice: String, Codable, CaseIterable, Identifiable {
    case hevc, h264
    public var id: String { rawValue }
    public var title: String { self == .hevc ? "HEVC (smaller)" : "H.264 (plays everywhere)" }
}

/// Everything the user can change in the editor. Saved between launches (except the picked media files).
public struct EditSettings: Equatable, Codable {
    public var background: BackgroundKind = .blur
    public var blurStrength: Double = 0.6
    public var color: RGBColor = RGBColor(hex: "#1E88E5")!
    public var useGradient: Bool = false
    public var color2: RGBColor = RGBColor(hex: "#8E24AA")!
    public var presetID: String = "studio"
    public var backgroundDim: Double = 0          // 0 ... 0.8 darker
    public var backgroundBrightness: Double = 0   // -0.5 ... 0.5
    public var backgroundVideoTrimStart: Double = 0

    public var feather: Double = 0.35
    public var smoothing: Double = 0.5

    public var subjectScale: Double = 1
    public var subjectOffsetX: Double = 0
    public var subjectOffsetY: Double = 0
    public var colorMatch: Bool = false

    public var framing: OutputFraming = .original
    public var codec: VideoCodecChoice = .hevc
    public var bestQualityMask: Bool = true

    public init() {}

    public init(from decoder: Decoder) throws {
        // Every field is optional when reading, so settings saved by an older version never fail to load.
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = EditSettings.defaultValue
        background = (try? c.decode(BackgroundKind.self, forKey: .background)) ?? d.background
        blurStrength = (try? c.decode(Double.self, forKey: .blurStrength)) ?? d.blurStrength
        color = (try? c.decode(RGBColor.self, forKey: .color)) ?? d.color
        useGradient = (try? c.decode(Bool.self, forKey: .useGradient)) ?? d.useGradient
        color2 = (try? c.decode(RGBColor.self, forKey: .color2)) ?? d.color2
        presetID = (try? c.decode(String.self, forKey: .presetID)) ?? d.presetID
        backgroundDim = (try? c.decode(Double.self, forKey: .backgroundDim)) ?? d.backgroundDim
        backgroundBrightness = (try? c.decode(Double.self, forKey: .backgroundBrightness)) ?? d.backgroundBrightness
        backgroundVideoTrimStart = (try? c.decode(Double.self, forKey: .backgroundVideoTrimStart)) ?? d.backgroundVideoTrimStart
        feather = (try? c.decode(Double.self, forKey: .feather)) ?? d.feather
        smoothing = (try? c.decode(Double.self, forKey: .smoothing)) ?? d.smoothing
        subjectScale = (try? c.decode(Double.self, forKey: .subjectScale)) ?? d.subjectScale
        subjectOffsetX = (try? c.decode(Double.self, forKey: .subjectOffsetX)) ?? d.subjectOffsetX
        subjectOffsetY = (try? c.decode(Double.self, forKey: .subjectOffsetY)) ?? d.subjectOffsetY
        colorMatch = (try? c.decode(Bool.self, forKey: .colorMatch)) ?? d.colorMatch
        framing = (try? c.decode(OutputFraming.self, forKey: .framing)) ?? d.framing
        codec = (try? c.decode(VideoCodecChoice.self, forKey: .codec)) ?? d.codec
        bestQualityMask = (try? c.decode(Bool.self, forKey: .bestQualityMask)) ?? d.bestQualityMask
        clamp()
    }

    public static let defaultValue = EditSettings()

    /// Keeps every value inside its slider range.
    public mutating func clamp() {
        func cl(_ v: Double, _ lo: Double, _ hi: Double) -> Double { v.isFinite ? min(max(v, lo), hi) : lo }
        blurStrength = cl(blurStrength, 0, 1)
        backgroundDim = cl(backgroundDim, 0, 0.8)
        backgroundBrightness = cl(backgroundBrightness, -0.5, 0.5)
        backgroundVideoTrimStart = max(0, backgroundVideoTrimStart.isFinite ? backgroundVideoTrimStart : 0)
        feather = cl(feather, 0, 1)
        smoothing = cl(smoothing, 0, 1)
        subjectScale = subjectScale.isFinite ? cl(subjectScale, 0.4, 1.8) : 1
        subjectOffsetX = cl(subjectOffsetX, -0.6, 0.6)
        subjectOffsetY = cl(subjectOffsetY, -0.6, 0.6)
        if !BackgroundPreset.all.contains(where: { $0.id == presetID }) { presetID = BackgroundPreset.all[0].id }
    }

    public mutating func resetSubject() { subjectScale = 1; subjectOffsetX = 0; subjectOffsetY = 0 }

    /// Background kinds that need a picked file are saved as Blur, since the file is not kept between launches.
    public func forSaving() -> EditSettings {
        var s = self
        if s.background == .photo || s.background == .video || s.background == .aiScene { s.background = .blur }
        s.backgroundVideoTrimStart = 0
        s.resetSubject()
        return s
    }
}

/// Where settings are kept (UserDefaults in the app, a dictionary in tests).
public protocol KeyValueStore: AnyObject {
    func data(forKey key: String) -> Data?
    func set(_ value: Any?, forKey key: String)
}

public final class MemoryStore: KeyValueStore {
    public var values: [String: Any] = [:]
    public init() {}
    public func data(forKey key: String) -> Data? { values[key] as? Data }
    public func set(_ value: Any?, forKey key: String) { values[key] = value }
}

public final class SettingsStore {
    public static let key = "backswap.settings.v1"
    private let store: KeyValueStore
    public init(store: KeyValueStore) { self.store = store }

    public func load() -> EditSettings {
        guard let d = store.data(forKey: SettingsStore.key), let s = try? JSONDecoder().decode(EditSettings.self, from: d) else { return EditSettings() }
        return s
    }

    public func save(_ s: EditSettings) {
        if let d = try? JSONEncoder().encode(s.forSaving()) { store.set(d, forKey: SettingsStore.key) }
    }

    public func reset() { store.set(nil, forKey: SettingsStore.key) }
}
