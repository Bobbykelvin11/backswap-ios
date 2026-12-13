import SwiftUI

struct ExportSheet: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 18) {
            Capsule().fill(Theme.panel2).frame(width: 40, height: 5).padding(.top, 8)
            if app.exporting {
                exportingView
            } else if let r = app.exportResult {
                doneView(r)
            } else if let e = app.exportError {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 40)).foregroundColor(Theme.danger)
                    Text("Export didn't finish").font(.system(size: 20, weight: .bold))
                    Text(e).font(.system(size: 14)).foregroundColor(Theme.textDim).multilineTextAlignment(.center)
                    Button { app.startExport() } label: { Label("Try again", systemImage: "arrow.clockwise") }.buttonStyle(PrimaryButtonStyle())
                    Button("Close") { dismiss() }.buttonStyle(PrimaryButtonStyle(filled: false))
                }
            } else {
                VStack(spacing: 12) {
                    Text("Export cancelled").font(.system(size: 20, weight: .bold))
                    Button("Close") { dismiss() }.buttonStyle(PrimaryButtonStyle(filled: false))
                }
            }
            Spacer()
        }
        .padding(20)
        .background(Theme.bg.ignoresSafeArea())
        .interactiveDismissDisabled(app.exporting)
        .presentationDetents([.medium, .large])
    }

    private var exportingView: some View {
        let elapsed = Date().timeIntervalSince(app.exportStarted)
        return VStack(spacing: 14) {
            Text("Changing your background…").font(.system(size: 20, weight: .bold))
            ProgressView(value: app.exportProgress).tint(Theme.accent).scaleEffect(x: 1, y: 2)
            HStack {
                Text("\(Int(app.exportProgress * 100))%  ·  \(app.exportFrames) frames").font(.system(size: 13).monospacedDigit())
                Spacer()
                if let eta = VideoMath.eta(elapsed: elapsed, progress: app.exportProgress) {
                    Text("about \(VideoMath.clock(eta)) left").font(.system(size: 13).monospacedDigit())
                }
            }
            .foregroundColor(Theme.textDim)
            Text("Every frame is cut out on your iPhone. Keep BackSwap open until it's done.")
                .font(.system(size: 13)).foregroundColor(Theme.textDim).multilineTextAlignment(.center)
            Button(role: .destructive) { app.cancelExport() } label: { Label("Cancel", systemImage: "xmark") }
                .buttonStyle(PrimaryButtonStyle(color: Theme.danger, filled: false))
        }
    }

    private func doneView(_ r: ExportResult) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundColor(Theme.accent)
            Text(app.savedToPhotos ? "Saved to your BackSwap album" : "Your video is ready").font(.system(size: 20, weight: .bold))
            Text("\(r.width)×\(r.height) · \(r.codec) · \(r.keptAudio ? "original sound kept" : "no sound") · made in \(VideoMath.clock(r.seconds))")
                .font(.system(size: 13)).foregroundColor(Theme.textDim).multilineTextAlignment(.center)
            Button { Presenter.share([r.url]) } label: { Label("Share (TikTok, WhatsApp, …)", systemImage: "square.and.arrow.up") }
                .buttonStyle(PrimaryButtonStyle())
            if !app.savedToPhotos {
                Button { Task { await app.saveToPhotos(r.url) } } label: { Label("Save to Photos", systemImage: "photo.on.rectangle") }
                    .buttonStyle(PrimaryButtonStyle(filled: false))
            }
            Button { Presenter.saveToFiles([r.url]) } label: { Label("Save to Files", systemImage: "folder") }
                .buttonStyle(PrimaryButtonStyle(filled: false))
            Button("Done") { dismiss() }.buttonStyle(PrimaryButtonStyle(color: .white, filled: false))
        }
    }
}
