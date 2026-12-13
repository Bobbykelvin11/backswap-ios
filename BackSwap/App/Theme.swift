import SwiftUI

enum Theme {
    static let bg = Color(red: 0.043, green: 0.051, blue: 0.075)
    static let panel = Color(red: 0.086, green: 0.098, blue: 0.137)
    static let panel2 = Color(red: 0.125, green: 0.141, blue: 0.192)
    static let accent = Color(red: 0.42, green: 0.56, blue: 1.0)
    static let orange = Color(red: 1.0, green: 0.66, blue: 0.25)
    static let blue = Color(red: 0.20, green: 0.85, blue: 0.65)
    static let danger = Color(red: 1.0, green: 0.36, blue: 0.40)
    static let textDim = Color.white.opacity(0.62)
    static let palette: [Color] = [accent, orange, blue, Color(red: 0.95, green: 0.45, blue: 0.80), Color(red: 0.70, green: 0.55, blue: 1.0)]
    static func color(_ index: Int) -> Color { palette[((index % palette.count) + palette.count) % palette.count] }
}

struct PrimaryButtonStyle: ButtonStyle {
    var color: Color = Theme.accent
    var filled = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .bold))
            .foregroundColor(filled ? Color.black : color)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(RoundedRectangle(cornerRadius: 14).fill(filled ? color : color.opacity(0.16)))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

struct ChipStyle: ButtonStyle {
    var selected: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(selected ? Color.black : Color.white)
            .padding(.horizontal, 14)
            .frame(minHeight: 38)
            .background(Capsule().fill(selected ? Theme.accent : Theme.panel2))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

struct Card<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(Theme.panel))
    }
}

struct Banner: Identifiable, Equatable {
    enum Kind { case info, success, error }
    let id = UUID()
    let kind: Kind
    let text: String
}

struct BannerOverlay: View {
    @EnvironmentObject var app: AppModel
    var body: some View {
        VStack {
            if let b = app.banner {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: icon(b.kind)).font(.system(size: 18, weight: .bold))
                    Text(b.text).font(.system(size: 14, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button { app.banner = nil } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .bold)) }
                }
                .foregroundColor(.white)
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 14).fill(color(b.kind)))
                .padding(.horizontal, 12)
                .padding(.top, 6)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            Spacer()
        }
        .animation(.easeInOut(duration: 0.2), value: app.banner)
        .allowsHitTesting(app.banner != nil)
    }
    private func icon(_ k: Banner.Kind) -> String {
        switch k { case .info: return "info.circle.fill"; case .success: return "checkmark.circle.fill"; case .error: return "exclamationmark.triangle.fill" }
    }
    private func color(_ k: Banner.Kind) -> Color {
        switch k { case .info: return Color(red: 0.16, green: 0.30, blue: 0.62); case .success: return Color(red: 0.07, green: 0.48, blue: 0.36); case .error: return Color(red: 0.70, green: 0.16, blue: 0.22) }
    }
}
