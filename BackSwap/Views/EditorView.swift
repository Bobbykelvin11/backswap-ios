import SwiftUI

enum EditorTab: String, CaseIterable, Identifiable {
    case background = "Background", person = "Person", edges = "Edges", output = "Output"
    var id: String { rawValue }
}

struct EditorView: View {
    @EnvironmentObject var app: AppModel
    @State private var tab: EditorTab = .background
    @State private var confirmClose = false

    var body: some View {
        VStack(spacing: 10) {
            header
            PreviewArea()
            scrubber
            Picker("", selection: $tab) {
                ForEach(EditorTab.allCases) { t in Text(t.rawValue).tag(t) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 12)
            ScrollView {
                Group {
                    switch tab {
                    case .background: BackgroundPanel()
                    case .person: PersonPanel()
                    case .edges: EdgesPanel()
                    case .output: OutputPanel()
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }
            .frame(maxHeight: 270)
            Button {
                app.sheet = .export
                app.startExport()
            } label: {
                Label("Export Video", systemImage: "square.and.arrow.up.fill")
            }
            .buttonStyle(PrimaryButtonStyle())
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
        }
        .confirmationDialog("Close this video?", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Close video", role: .destructive) { app.closeVideo() }
            Button("Keep editing", role: .cancel) {}
        } message: {
            Text("Your settings are kept for next time.")
        }
    }

    private var header: some View {
        HStack {
            Button { confirmClose = true } label: {
                Image(systemName: "chevron.left").font(.system(size: 18, weight: .bold)).padding(10)
            }
            Spacer()
            Text("BackSwap").font(.system(size: 18, weight: .heavy))
            Spacer()
            Button { app.sheet = .settings } label: {
                Image(systemName: "gearshape.fill").font(.system(size: 18)).padding(10)
            }
        }
        .foregroundColor(.white)
        .padding(.horizontal, 6)
    }

    private var scrubber: some View {
        let dur = max(0.1, Double(app.info?.durationMs ?? 1000) / 1000)
        return HStack(spacing: 10) {
            Text(VideoMath.clock(app.scrubTime)).font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundColor(Theme.textDim)
            Slider(value: Binding(get: { min(app.scrubTime, dur) }, set: { app.scrubTime = $0; app.requestFrame() }), in: 0...dur)
            Text(VideoMath.clock(dur)).font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundColor(Theme.textDim)
        }
        .padding(.horizontal, 14)
    }
}

/// The live result. Drag to move yourself, pinch to resize.
struct PreviewArea: View {
    @EnvironmentObject var app: AppModel
    @State private var dragBase: CGPoint?
    @State private var scaleBase: Double?

    var body: some View {
        GeometryReader { geo in
            let c = app.canvasSize()
            let fit = FramingMath.aspectFit(content: Double(c.width), Double(c.height), in: Double(geo.size.width), Double(geo.size.height))
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(Theme.panel)
                    .frame(width: fit.width, height: fit.height)
                if let img = app.previewImage {
                    Image(uiImage: img).resizable().aspectRatio(contentMode: .fit)
                        .frame(width: fit.width, height: fit.height)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                if app.previewBusy || app.previewImage == nil {
                    ProgressView().padding(10).background(Circle().fill(Color.black.opacity(0.45)))
                }
                if !app.personFound && app.previewImage != nil && !app.previewBusy {
                    VStack {
                        Spacer()
                        Text("No person found in this frame — try another moment.")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Capsule().fill(Color.black.opacity(0.6)))
                            .padding(.bottom, 10)
                    }
                    .frame(width: fit.width, height: fit.height)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 4)
                    .onChanged { v in
                        if dragBase == nil { dragBase = CGPoint(x: app.settings.subjectOffsetX, y: app.settings.subjectOffsetY) }
                        guard let b = dragBase, fit.width > 0, fit.height > 0 else { return }
                        app.settings.subjectOffsetX = Double(b.x) + Double(v.translation.width) / fit.width
                        app.settings.subjectOffsetY = Double(b.y) + Double(v.translation.height) / fit.height
                    }
                    .onEnded { _ in dragBase = nil }
            )
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { m in
                        if scaleBase == nil { scaleBase = app.settings.subjectScale }
                        app.settings.subjectScale = (scaleBase ?? 1) * Double(m)
                    }
                    .onEnded { _ in scaleBase = nil }
            )
        }
        .padding(.horizontal, 12)
    }
}
