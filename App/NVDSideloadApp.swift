import SwiftUI

/// NVD Sideload 2.0 — viết lại từ đầu. 2 tab: Ứng dụng của tôi / Quản lý.
/// Mọi nút đang tải đều dùng sóng Siri (SiriWaveView), không spinner.
@main
struct NVDSideloadApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    var body: some View {
        TabView {
            MyAppsView()
                .tabItem { Label("Ứng dụng của tôi", systemImage: "square.grid.2x2") }
            ManageView()
                .tabItem { Label("Quản lý", systemImage: "slider.horizontal.3") }
        }
        .tint(Color(hex: NVDThemeAccent.dark))
    }
}

// MARK: - Màu theme (hex -> Color, dùng chung với NVDSideloadCore.NVDTheme)

enum NVDThemeAccent {
    static let dark = "#4CC38A"
    static let light = "#14663F"
    static let backgroundDark = "#0B1E13"
    static let backgroundLight = "#EAF3EC"
}

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let r, g, b: UInt64
        (r, g, b) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        self.init(red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255)
    }
}
