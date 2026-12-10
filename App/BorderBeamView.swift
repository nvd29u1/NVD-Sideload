import SwiftUI

/// Viền BorderBeam — AngularGradient (chạy được iOS 16, không cần Metal).
/// Tông xanh lá + bạc theo theme Doctor Doom, ôm đều viền.
struct BorderBeamView<Content: View>: View {
    var content: Content
    var cornerRadius: CGFloat = 16
    var lineWidth: CGFloat = 1.5

    @State private var rotation: Double = 0

    init(cornerRadius: CGFloat = 16, lineWidth: CGFloat = 1.5,
         @ViewBuilder content: () -> Content) {
        self.cornerRadius = cornerRadius
        self.lineWidth = lineWidth
        self.content = content()
    }

    var body: some View {
        content
            .background(Color(hex: NVDThemeAccent.backgroundDark).opacity(0.6))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .stroke(
                        AngularGradient(
                            gradient: Gradient(colors: [
                                Color(hex: NVDThemeAccent.dark),
                                Color.white.opacity(0.7),
                                Color(hex: NVDThemeAccent.dark).opacity(0.2),
                                Color(hex: NVDThemeAccent.dark)
                            ]),
                            center: .center,
                            angle: .degrees(rotation)
                        ),
                        lineWidth: lineWidth
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .onAppear {
                withAnimation(.linear(duration: 4).repeatForever(autoreverses: false)) {
                    rotation = 360
                }
            }
    }
}
