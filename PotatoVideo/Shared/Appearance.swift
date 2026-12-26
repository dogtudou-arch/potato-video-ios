import SwiftUI

enum Theme {
    static let ink = Color(red: 25 / 255, green: 52 / 255, blue: 59 / 255)
    static let muted = Color(red: 76 / 255, green: 104 / 255, blue: 113 / 255)
    static let coral = Color(red: 1, green: 110 / 255, blue: 88 / 255)
    static let teal = Color(red: 35 / 255, green: 169 / 255, blue: 154 / 255)
}

struct FrostedBackground: View {
    var body: some View {
        GeometryReader { geometry in
            Image("Background")
                .resizable()
                .scaledToFill()
                .frame(width: geometry.size.width, height: geometry.size.height)
                .blur(radius: 22)
                .overlay(Color.white.opacity(0.47))
                .clipped()
        }
        .ignoresSafeArea()
    }
}

struct BackArrow: View {
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left").font(.headline).foregroundStyle(Theme.ink)
                .frame(width: 42, height: 42).background(.white.opacity(0.85), in: Circle())
                .frame(width: 44, height: 44).contentShape(Circle())
        }.buttonStyle(.plain).accessibilityLabel(label)
    }
}

enum MailStyle {
    static let green = Color(red: 0, green: 0.46, blue: 0.35)
    static let faint = Color(red: 0.91, green: 0.97, blue: 0.94)
    static let mist = Color(red: 0.94, green: 0.96, blue: 0.955)
}
