//
//  SimpleProgress.swift
//  NVDAppleIDDownload
//
//  Created by 秋星桥 on 2024/7/13.
//

import SwiftUI

struct SimpleProgress: View {
    let progress: Double
    /// True khi lượt tải đang chạy — sóng Siri (Wave) THAY THẾ hẳn
    /// thanh xám + vệt accent cũ làm nền thanh tiến độ (3.0 build 5,
    /// nguyên tắc thay thế, không gộp lớp): sóng là nền của chính
    /// thanh này, phần chưa tải xong phủ mờ để vẫn đọc được tiến độ,
    /// số % in trắng trên nền sóng. Khi không tải thì giữ thanh tĩnh
    /// cũ (không thêm lớp trang trí nào).
    var isActive: Bool = false

    var body: some View {
        if isActive {
            activeBar
        } else {
            staticBar
        }
    }

    private var staticBar: some View {
        Rectangle()
            .foregroundStyle(.gray)
            .overlay {
                GeometryReader { r in
                    Rectangle()
                        .foregroundStyle(Color.nvdDoomAccent)
                        .frame(width: clampedProgress * r.size.width)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(height: 4)
            .clipShape(RoundedRectangle(cornerRadius: 2))
    }

    private var clampedProgress: Double {
        min(max(progress, 0), 1)
    }

#if os(iOS)
    private var activeBar: some View {
        ZStack {
            // Nền tĩnh dự phòng khi Metal không có — sóng vẽ đè lên
            // trên, không bao giờ để nền đen.
            LinearGradient(
                colors: [
                    Color.nvdDoomBackground,
                    Color.nvdDoomAccent,
                    Color.nvdDoomSilver,
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            SiriMetalView(mode: .wave)
            // Phần chưa tải xong phủ mờ từ mép phải — tiến độ vẫn đọc
            // được, sóng vẫn là nền của thanh (không phải lớp phủ thêm).
            GeometryReader { geo in
                Color.black.opacity(0.55)
                    .frame(width: (1 - clampedProgress) * geo.size.width)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            Text("\(Int(clampedProgress * 100))%")
                .font(.system(.footnote, design: .rounded).weight(.semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.4), radius: 2, x: 0, y: 1)
        }
        .frame(height: 28)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityLabel("Siri wave animation")
    }
#else
    private var activeBar: some View {
        staticBar
    }
#endif
}
