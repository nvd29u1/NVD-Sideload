import SwiftUI

/// Sóng Siri vẽ bằng SwiftUI animation thường — KHÔNG cần Metal, KHÔNG fallback spinner.
/// Nguyên tắc đã chốt 4/12: sóng THAY THẾ nền loading, không gộp lớp, không nút chuyển chế độ.
/// (Metal shader chỉ là tăng cường sau này, không phải điều kiện để hiện sóng.)
struct SiriWaveView: View {
    var color: Color = Color(hex: NVDThemeAccent.dark)
    var amplitude: CGFloat = 10
    var lineWidth: CGFloat = 3

    @State private var phase: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            Path { path in
                let width = geo.size.width
                let height = geo.size.height
                let midY = height / 2
                path.move(to: CGPoint(x: 0, y: midY))
                for x in stride(from: 0, through: width, by: 2) {
                    let t = x / width * .pi * 2
                    // 3 sóng sine chồng nhau, biên độ giảm dần ở 2 đầu.
                    let envelope = sin(.pi * x / width)
                    let y = midY
                        + sin(t * 2 + phase) * amplitude * envelope
                        + sin(t * 3 - phase * 1.3) * amplitude * 0.5 * envelope
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            }
            .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
        }
        .onAppear {
            withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) {
                phase = .pi * 2
            }
        }
        .accessibilityLabel("Đang tải")
    }
}

/// Nút tải dùng sóng Siri thay spinner — dùng cho MỌI nút đang tải trong app,
/// kể cả nút "Gia hạn tất cả" (bản cũ là UIButton thuần nên build 10 không chạm tới).
struct SiriWaveButton: View {
    var title: String
    var loadingTitle: String
    var isLoading: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Text(isLoading ? loadingTitle : title)
                    .opacity(isLoading ? 0 : 1)
                if isLoading {
                    SiriWaveView()
                        .frame(height: 24)
                        .padding(.horizontal, 24)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 52)
        }
        .disabled(isLoading)
        .buttonStyle(.borderedProminent)
        .tint(Color(hex: NVDThemeAccent.dark))
    }
}
