import PhotosUI
import SwiftUI

struct RootView: View {
    @EnvironmentObject var app: AppModel

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            if app.videoURL != nil && app.info != nil {
                EditorView()
            } else {
                HomeView()
            }
            if app.importing { ImportOverlay() }
            BannerOverlay()
        }
        .sheet(item: $app.sheet) { kind in
            switch kind {
            case .galleryVideo:
                GalleryPicker { results in app.sheet = nil; app.importFromGallery(results.first) }.ignoresSafeArea()
            case .files:
                DocumentPicker(onPick: { url in app.sheet = nil; app.importFromFiles(url) }, onCancel: { app.sheet = nil }).ignoresSafeArea()
            case .photoBackground:
                GalleryPicker(images: true) { results in app.sheet = nil; app.importPhotoBackground(results.first) }.ignoresSafeArea()
            case .videoBackground:
                GalleryPicker { results in app.sheet = nil; app.importVideoBackground(results.first) }.ignoresSafeArea()
            case .settings:
                SettingsSheet().environmentObject(app)
            case .export:
                ExportSheet().environmentObject(app)
            }
        }
    }
}

struct HomeView: View {
    @EnvironmentObject var app: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("BackSwap").font(.system(size: 34, weight: .heavy))
                        Text("Change your video background — free, on your iPhone").font(.system(size: 15)).foregroundColor(Theme.textDim)
                    }
                    Spacer()
                    Button { app.sheet = .settings } label: {
                        Image(systemName: "gearshape.fill").font(.system(size: 20)).foregroundColor(Theme.textDim).padding(10)
                    }
                }
                .padding(.top, 12)

                HStack(spacing: 12) {
                    PickTile(title: "Pick from Gallery", subtitle: "Photos & iCloud videos", symbol: "photo.on.rectangle.angled", color: Theme.accent) {
                        app.sheet = .galleryVideo
                    }
                    PickTile(title: "Pick from Files", subtitle: "iCloud Drive, On My iPhone", symbol: "folder.fill", color: Theme.orange) {
                        app.sheet = .files
                    }
                }

                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("What you can do").font(.system(size: 17, weight: .bold))
                        Feature(symbol: "person.crop.rectangle", text: "Cut yourself out of every frame automatically (on-device AI)")
                        Feature(symbol: "drop.halffull", text: "Blur, colour, gradient or one of the built-in studio backgrounds")
                        Feature(symbol: "photo.fill", text: "Use any photo or video from your Gallery as the background")
                        Feature(symbol: "sparkles", text: "Type a scene (\"Lagos skyline at night\") and AI paints it for free")
                        Feature(symbol: "arrow.up.and.down.and.arrow.left.and.right", text: "Move & resize yourself, 9:16 for TikTok/Reels/Shorts, keeps your sound")
                    }
                }

                Card {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "info.circle.fill").foregroundColor(Theme.blue)
                        Text("Works best with a clear person in frame (one or a few people, good light). Only people are cut out — pets, products and other objects stay part of the background.")
                            .font(.system(size: 14)).foregroundColor(Theme.textDim).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(16)
        }
    }
}

struct PickTile: View {
    let title: String
    let subtitle: String
    let symbol: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: symbol).font(.system(size: 30, weight: .semibold)).foregroundColor(color)
                Spacer(minLength: 0)
                Text(title).font(.system(size: 17, weight: .bold)).foregroundColor(.white).multilineTextAlignment(.leading)
                Text(subtitle).font(.system(size: 12)).foregroundColor(Theme.textDim).multilineTextAlignment(.leading)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 160, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 20).fill(Theme.panel))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(color.opacity(0.5), lineWidth: 1.5))
        }
        .buttonStyle(.borderless)
    }
}

struct Feature: View {
    let symbol: String
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).frame(width: 22).foregroundColor(Theme.accent)
            Text(text).font(.system(size: 14)).foregroundColor(.white.opacity(0.88)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct ImportOverlay: View {
    @EnvironmentObject var app: AppModel
    var body: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView().scaleEffect(1.4)
                Text(app.importProgress > 0.01 && app.importProgress < 0.999 ? "Getting your video… \(Int(app.importProgress * 100))%" : "Opening video…")
                    .font(.system(size: 15, weight: .semibold))
            }
            .padding(28)
            .background(RoundedRectangle(cornerRadius: 18).fill(Theme.panel))
        }
    }
}
