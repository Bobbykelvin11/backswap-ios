import SwiftUI
import UIKit

extension RGBColor {
    var color: Color { Color(red: r, green: g, blue: b) }
    init(_ color: Color) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(r: Double(r), g: Double(g), b: Double(b))
    }
}

struct SliderRow: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double> = 0...1
    var display: (Double) -> String = { "\(Int(($0 * 100).rounded()))%" }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.system(size: 14, weight: .semibold))
                Spacer()
                Text(display(value)).font(.system(size: 13).monospacedDigit()).foregroundColor(Theme.textDim)
            }
            Slider(value: $value, in: range)
        }
    }
}

struct BackgroundPanel: View {
    @EnvironmentObject var app: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(BackgroundKind.allCases) { k in
                        Button { app.settings.background = k } label: {
                            Label(k.title, systemImage: k.symbol)
                        }
                        .buttonStyle(ChipStyle(selected: app.settings.background == k))
                    }
                }
                .padding(.vertical, 2)
            }

            switch app.settings.background {
            case .blur:
                SliderRow(title: "Blur strength", value: $app.settings.blurStrength)
            case .color:
                HStack(spacing: 16) {
                    ColorPicker("Colour", selection: Binding(get: { app.settings.color.color }, set: { app.settings.color = RGBColor($0) }), supportsOpacity: false)
                        .font(.system(size: 14, weight: .semibold))
                }
                Toggle("Gradient", isOn: $app.settings.useGradient).font(.system(size: 14, weight: .semibold))
                if app.settings.useGradient {
                    ColorPicker("Bottom colour", selection: Binding(get: { app.settings.color2.color }, set: { app.settings.color2 = RGBColor($0) }), supportsOpacity: false)
                        .font(.system(size: 14, weight: .semibold))
                }
            case .preset:
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 10)], spacing: 10) {
                    ForEach(BackgroundPreset.all) { p in
                        Button { app.settings.presetID = p.id } label: {
                            VStack(spacing: 4) {
                                presetSwatch(p).frame(height: 56).clipShape(RoundedRectangle(cornerRadius: 10))
                                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(app.settings.presetID == p.id ? Theme.accent : Color.clear, lineWidth: 3))
                                Text(p.name).font(.system(size: 11, weight: .semibold)).foregroundColor(.white).lineLimit(1)
                            }
                        }
                        .buttonStyle(.borderless)
                    }
                }
            case .photo:
                HStack(spacing: 12) {
                    if let t = app.photoThumb {
                        Image(uiImage: t).resizable().scaledToFill().frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    Button { app.sheet = .photoBackground } label: {
                        Label(app.photoThumb == nil ? "Pick a photo from Gallery" : "Change photo", systemImage: "photo.fill")
                    }
                    .buttonStyle(PrimaryButtonStyle(filled: false))
                }
            case .video:
                HStack(spacing: 12) {
                    if let t = app.bgVideoThumb {
                        Image(uiImage: t).resizable().scaledToFill().frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    Button { app.sheet = .videoBackground } label: {
                        Label(app.bgVideoURL == nil ? "Pick a video from Gallery" : "Change video", systemImage: "film.fill")
                    }
                    .buttonStyle(PrimaryButtonStyle(filled: false))
                }
                if app.bgVideoURL != nil && app.bgVideoDuration > 0.5 {
                    SliderRow(title: "Start background at", value: $app.settings.backgroundVideoTrimStart,
                              range: 0...max(0.1, app.bgVideoDuration - 0.5), display: { VideoMath.clock($0) })
                    Text("It loops automatically if it's shorter than your video.").font(.system(size: 12)).foregroundColor(Theme.textDim)
                }
            case .aiScene:
                AIScenePanel()
            }

            if app.settings.background != .blur {
                Divider().background(Theme.panel2)
            }
            SliderRow(title: "Background dim", value: $app.settings.backgroundDim, range: 0...0.8)
            SliderRow(title: "Background brightness", value: $app.settings.backgroundBrightness, range: -0.5...0.5,
                      display: { String(format: "%+d", Int(($0 * 200).rounded())) })
        }
    }

    @ViewBuilder private func presetSwatch(_ p: BackgroundPreset) -> some View {
        if p.kind == .radial {
            RadialGradient(colors: [p.colors[0].color, p.colors[1].color], center: .center, startRadius: 2, endRadius: 70)
        } else {
            LinearGradient(colors: [p.colors[0].color, p.colors[1].color], startPoint: .top, endPoint: .bottom)
        }
    }
}

struct AIScenePanel: View {
    @EnvironmentObject var app: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Describe the background you want").font(.system(size: 14, weight: .semibold))
            TextField("e.g. Lagos city skyline at night", text: $app.aiPrompt, axis: .vertical)
                .lineLimit(1...3)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.panel2))
                .submitLabel(.go)
                .onSubmit { app.generateScene() }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(SceneCatalog.suggestions, id: \.self) { s in
                        Button(s) { app.aiPrompt = s }.buttonStyle(ChipStyle(selected: app.aiPrompt == s))
                    }
                }
            }
            Button {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                app.generateScene()
            } label: {
                if app.aiBusy {
                    HStack(spacing: 8) { ProgressView().tint(.black); Text("Generating…") }
                } else {
                    Label(app.aiError == nil ? "Generate scene (free)" : "Retry", systemImage: app.aiError == nil ? "sparkles" : "arrow.clockwise")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(app.aiBusy)
            if !app.aiStatus.isEmpty {
                Text(app.aiStatus).font(.system(size: 12)).foregroundColor(Theme.textDim)
            }
            if let e = app.aiError {
                Text(e).font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.danger).fixedSize(horizontal: false, vertical: true)
            }
            if !app.aiScenes.isEmpty {
                Text("Your AI scenes").font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.textDim)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(app.aiScenes, id: \.self) { u in
                            SceneThumb(url: u, selected: app.selectedScene == u)
                                .onTapGesture { app.selectScene(u) }
                                .contextMenu { Button("Delete", role: .destructive) { app.deleteScene(u) } }
                        }
                    }
                }
            }
        }
    }
}

struct SceneThumb: View {
    let url: URL
    let selected: Bool
    @State private var image: UIImage?
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10).fill(Theme.panel2)
            if let i = image { Image(uiImage: i).resizable().scaledToFill() }
        }
        .frame(width: 60, height: 84)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? Theme.accent : Color.clear, lineWidth: 3))
        .onAppear {
            if image == nil, let full = UIImage(contentsOfFile: url.path) {
                image = full.preparingThumbnail(of: CGSize(width: 120, height: 168)) ?? full
            }
        }
    }
}

struct PersonPanel: View {
    @EnvironmentObject var app: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Drag on the preview to move yourself, pinch to resize.").font(.system(size: 13)).foregroundColor(Theme.textDim)
            SliderRow(title: "Size", value: $app.settings.subjectScale, range: 0.4...1.8, display: { "\(Int(($0 * 100).rounded()))%" })
            SliderRow(title: "Left / right", value: $app.settings.subjectOffsetX, range: -0.6...0.6, display: { String(format: "%+d", Int(($0 * 100).rounded())) })
            SliderRow(title: "Up / down", value: $app.settings.subjectOffsetY, range: -0.6...0.6, display: { String(format: "%+d", Int(($0 * 100).rounded())) })
            Toggle(isOn: $app.settings.colorMatch) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Match colour to background").font(.system(size: 14, weight: .semibold))
                    Text("Gently tints your skin/clothes to the new scene's light so you blend in.").font(.system(size: 12)).foregroundColor(Theme.textDim)
                }
            }
            Button { app.settings.resetSubject() } label: { Label("Reset position & size", systemImage: "arrow.counterclockwise") }
                .buttonStyle(PrimaryButtonStyle(filled: false))
        }
    }
}

struct EdgesPanel: View {
    @EnvironmentObject var app: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SliderRow(title: "Edge softness (feather)", value: $app.settings.feather)
            Text("Higher = softer edge around hair and shoulders. Lower = sharper cutout.").font(.system(size: 12)).foregroundColor(Theme.textDim)
            SliderRow(title: "Anti-flicker smoothing", value: $app.settings.smoothing)
            Text("Smooths the cutout between frames in the exported video so the edge doesn't shake. Lower it if fast moves leave a trail.")
                .font(.system(size: 12)).foregroundColor(Theme.textDim).fixedSize(horizontal: false, vertical: true)
            Toggle(isOn: $app.settings.bestQualityMask) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Best quality cutout on export").font(.system(size: 14, weight: .semibold))
                    Text("Sharper edges (slower). Turn off for a faster export.").font(.system(size: 12)).foregroundColor(Theme.textDim)
                }
            }
            Text("Preview uses a quick cutout; the export is cleaner.").font(.system(size: 12)).foregroundColor(Theme.textDim)
        }
    }
}

struct OutputPanel: View {
    @EnvironmentObject var app: AppModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Frame").font(.system(size: 14, weight: .semibold))
            HStack(spacing: 8) {
                ForEach(OutputFraming.allCases) { f in
                    Button(f.title) { app.settings.framing = f }.buttonStyle(ChipStyle(selected: app.settings.framing == f))
                }
            }
            Text(framingHelp).font(.system(size: 12)).foregroundColor(Theme.textDim).fixedSize(horizontal: false, vertical: true)
            Text("Video format").font(.system(size: 14, weight: .semibold))
            HStack(spacing: 8) {
                ForEach(VideoCodecChoice.allCases) { c in
                    Button(c.title) { app.settings.codec = c }.buttonStyle(ChipStyle(selected: app.settings.codec == c))
                }
            }
            let c = app.canvasSize()
            Text("Export: \(c.width)×\(c.height), same frame rate and sound as your video.").font(.system(size: 12)).foregroundColor(Theme.textDim)
        }
    }

    private var framingHelp: String {
        switch app.settings.framing {
        case .original: return "Same shape as your video."
        case .verticalFill: return "9:16 for TikTok/Reels/Shorts. Your video fills the frame (sides of a wide video are cut)."
        case .verticalFit: return "9:16 with your whole video visible; the new background fills the rest of the screen."
        }
    }
}
