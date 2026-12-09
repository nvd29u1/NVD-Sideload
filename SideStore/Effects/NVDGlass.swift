// NVDGlass.swift — lớp kính chung cho nút / card (NVD Sideload 1.0 build 1).
//
// Cùng một code cho mọi iOS: iOS 26+ dùng glassEffect native của hệ
// thống; iOS 16–25 dùng fallback blur + tint + viền sáng + bóng, đúng
// công thức fallback của LiquidGlassKit (muhittincamdali, MIT,
// https://github.com/muhittincamdali/LiquidGlassKit — v2.1.0).
//
// KHÔNG link gói LiquidGlassKit qua SPM: gói đó khai báo nền tảng tối
// thiểu iOS 17, còn NVD Sideload giữ mức hỗ trợ iOS 16.0; link vào target
// sẽ làm hỏng build. Helper này tái hiện đúng hành vi 2 đường của gói
// mà không cần dependency ngoài. Nếu mức hỗ trợ tối thiểu lên iOS 17
// thì có thể thay bằng gói gốc.

import SwiftUI

extension View {
    /// Kính sau nội dung: native trên OS 26+, fallback dưới đó.
    @ViewBuilder func nvdGlass<S: Shape>(tint: Color = .clear, shape: S) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, macOS 26.0, *) {
            self.glassEffect(.regular.tint(tint), in: shape)
        } else {
            self.nvdGlassFallback(tint: tint, shape: shape)
        }
        #else
        self.nvdGlassFallback(tint: tint, shape: shape)
        #endif
    }

    /// Fallback: blur + tint + viền sáng + bóng (công thức LiquidGlassKit).
    private func nvdGlassFallback<S: Shape>(tint: Color, shape: S) -> some View {
        self
            .background(shape.fill(tint))
            .background(.ultraThinMaterial, in: shape)
            .overlay(shape.stroke(.white.opacity(0.3), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
    }
}

#if os(iOS)
extension View {
    /// Tab bar kính: iOS 26+ đã có tab bar kính native nên không động;
    /// dưới iOS 26 đặt nền material mờ để tab bar vẫn trong suốt.
    /// Min iOS 16.0 nên `toolbarBackground` luôn có sẵn.
    @ViewBuilder func nvdGlassTabBar() -> some View {
        if #available(iOS 26.0, *) {
            self
        } else {
            self
                .toolbarBackground(.visible, for: .tabBar)
                .toolbarBackground(.ultraThinMaterial, for: .tabBar)
        }
    }
}
#endif
