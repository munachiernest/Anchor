import SwiftUI
import AppKit
import AnchorCore

extension Color {
    init(rgb: Int) {
        self.init(red: Double((rgb >> 16) & 255) / 255, green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }
    static let mist = Color(rgb: 0xd8c9ec)
}

struct Aurora: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(rgb: AnchorPalette.plum), Color(rgb: AnchorPalette.indigo), Color(rgb: AnchorPalette.midnight)], startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Color(rgb: AnchorPalette.orchid).opacity(0.86), .clear], center: UnitPoint(x: 0.34, y: 0.27), startRadius: 5, endRadius: 420)
            RadialGradient(colors: [Color(rgb: 0x5c23a2).opacity(0.9), .clear], center: UnitPoint(x: 0.26, y: 1.08), startRadius: 4, endRadius: 430)
            RadialGradient(colors: [Color(rgb: 0x59144f).opacity(0.48), .clear], center: UnitPoint(x: 0.94, y: 1.12), startRadius: 10, endRadius: 320)
        }.ignoresSafeArea()
    }
}

struct IconTile: View {
    let symbol: String
    var size: CGFloat = 25
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28)
                .fill(LinearGradient(colors: [Color(rgb: AnchorPalette.lilac), Color(rgb: 0xa65de6), Color(rgb: 0x6131a2)], startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: symbol).font(.system(size: size * 0.55, weight: .semibold))
                .foregroundStyle(.white).shadow(color: .purple.opacity(0.7), radius: 1, y: 1)
        }.frame(width: size, height: size).shadow(color: .black.opacity(0.17), radius: 3, y: 2).accessibilityHidden(true)
    }
}

struct Orb: View {
    var label: String
    var symbol: String? = nil
    var action: (() -> Void)?
    var body: some View {
        let circle = ZStack {
            Circle().fill(RadialGradient(colors: [Color(rgb: 0xd856dd), Color(rgb: 0xb331bf), Color(rgb: 0x7724a1)], center: .top, startRadius: 0, endRadius: 86))
            Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.95), Color(rgb: 0xf8abe8), .white.opacity(0.48)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 2)
            if let symbol { Image(systemName: symbol).font(.system(size: 28, weight: .light)) }
            else { Text(label).font(.system(size: 18, weight: .medium)) }
        }.frame(width: 83, height: 83).foregroundStyle(.white)
            .shadow(color: Color(rgb: 0xfd65ac).opacity(0.40), radius: 17, y: -3)
            .shadow(color: .black.opacity(0.4), radius: 6, y: 4)
        if let action {
            Button(action: action) { circle }.buttonStyle(.plain).accessibilityLabel(label + " focus session")
        } else { circle.accessibilityLabel(label) }
    }
}

struct Monitor: View {
    private static let art = Bundle.main.url(forResource: "Monitor", withExtension: "png").flatMap(NSImage.init(contentsOf:))
    var body: some View {
        Group {
            if let art = Self.art { Image(nsImage: art).resizable().interpolation(.high).scaledToFit() }
            else { Image(systemName: "desktopcomputer").resizable().scaledToFit().foregroundStyle(.pink) }
        }.shadow(color: Color(rgb: 0x26012f).opacity(0.44), radius: 15, y: 17).accessibilityHidden(true)
    }
}

struct QuietButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { Text(title).underline().font(.system(size: 13, weight: .medium)) }
            .buttonStyle(.plain).foregroundStyle(Color.mist)
    }
}

struct Surface<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 15))
    }
}
