// NVDEffects.swift — NVD Sideload 1.0 build 1.
//
// Hiệu ứng dùng chung (viết lại theo mẫu NVD Files 3.0.0 build 2/3 +
// NVDAppleIDDownload 3.0 build 4–7, cùng một nguồn gốc):
// - Sóng Siri (Metal, WillSuo-Github/Siri27SiriAnimation, MIT):
//   SiriMetalView.swift + SiriShaders.metal, cùng thư mục.
// - BorderBeam (Metal, ismnoiet, MIT): BorderBeam*.swift +
//   BorderBeam.metal, cùng thư mục. iOS 17+ mới có; dưới iOS 17 dùng
//   beam fallback gradient xoay (NVDFallbackBeam) để máy test iOS 16
//   vẫn thấy beam.
// - Liquid Glass: NVDGlass.swift, cùng thư mục (glassEffect native
//   trên iOS 26+, fallback blur + tint + viền sáng dưới đó).
//
// Nguyên tắc anh chốt 4/12 — thay thế, không gộp lớp:
// - Sóng Siri THAY THẾ nền thanh tiến độ đang chạy (dải sóng + % trắng
//   ở cuối nav bar tab Ứng dụng của tôi), không banner trang trí, không
//   nút chuyển chế độ Wave/Fluid-Dots.
// - BorderBeam là VIỀN của nút/công tắc đang có, không thêm thẻ mới.
// - Kính chỉ phủ lên nút đang có, không đổi layout.
// Chỉ vẽ: không mạng, không quyền, không dữ liệu.

import Metal
import MetalKit
import SwiftUI
import UIKit

// MARK: - Màu xanh Doctor Doom (NVD Sideload 1.0 build 1 — thay thế
// hoàn toàn theme mận cũ: nền xanh lá đậm ma mị + điểm nhấn bạc/kim
// loại; chữ giữ màu hệ thống để đọc được cả sáng lẫn tối).

extension UIColor {
    /// Nền xanh Doom cho tab Quản lý + Ứng dụng của tôi: xanh nhạt sương
    /// mù ở light mode (#EAF3EC), xanh lá đậm gần đen ở dark (#0B1E13).
    static var nvdDoomBackground: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 11 / 255, green: 30 / 255, blue: 19 / 255, alpha: 1) // #0B1E13
                : UIColor(red: 234 / 255, green: 243 / 255, blue: 236 / 255, alpha: 1) // #EAF3EC
        }
    }

    /// Mặt thẻ/hàng trên nền Doom: trắng / #152A1D.
    static var nvdDoomCard: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 21 / 255, green: 42 / 255, blue: 29 / 255, alpha: 1) // #152A1D
                : .white
        }
    }

    /// Accent emerald đậm #14663F (light) / #4CC38A phát sáng (dark).
    static var nvdDoomAccent: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 76 / 255, green: 195 / 255, blue: 138 / 255, alpha: 1) // #4CC38A
                : UIColor(red: 20 / 255, green: 102 / 255, blue: 63 / 255, alpha: 1) // #14663F
        }
    }

    /// Bạc/kim loại #B9C4BE (light) / #8A9A92 (dark) — viền, highlight, beam.
    static var nvdDoomSilver: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 138 / 255, green: 154 / 255, blue: 146 / 255, alpha: 1) // #8A9A92
                : UIColor(red: 185 / 255, green: 196 / 255, blue: 190 / 255, alpha: 1) // #B9C4BE
        }
    }

    // NVD Sideload 1.0 build 5 — chữ/đường kẻ adaptive (lý do: build 4
    // dùng chữ trắng cố định cho mọi nhãn, chỉ đọc được trên nền tối;
    // sang light mode chữ trắng trên nền #EAF3EC gần như tàng hình.
    // Từ build 5 mọi chữ dùng 3 màu dưới đây, không dùng .white cố định
    // cho chữ nữa — trừ đúng 3 chỗ nền luôn tối: Onboarding (nền đen),
    // sóng Siri (nền sóng tối), nút Apple đen.
    /// Chữ chính: #0B1E13 (light) / trắng (dark).
    static var nvdDoomText: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? .white
                : UIColor(red: 11 / 255, green: 30 / 255, blue: 19 / 255, alpha: 1) // #0B1E13
        }
    }

    /// Chữ phụ/mô tả: màu chính ở 70% độ đậm (cả 2 chế độ).
    static var nvdDoomSecondaryText: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(white: 1, alpha: 0.7)
                : UIColor(red: 11 / 255, green: 30 / 255, blue: 19 / 255, alpha: 0.7)
        }
    }

    /// Chữ trên nút accent emerald: trắng (light, trên #14663F) /
    /// #0B1E13 (dark, trên #4CC38A).
    static var nvdDoomOnAccent: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 11 / 255, green: 30 / 255, blue: 19 / 255, alpha: 1) // #0B1E13
                : .white
        }
    }

    /// Đường kẻ phân cách: đen 15% (light) / trắng 25% (dark).
    static var nvdDoomSeparator: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(white: 1, alpha: 0.25)
                : UIColor(white: 0, alpha: 0.15)
        }
    }

    /// Nền hàng khi được chọn: #DCE9DE (light) / trắng 55% (dark).
    static var nvdDoomCardSelected: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(white: 1, alpha: 0.55)
                : UIColor(red: 220 / 255, green: 233 / 255, blue: 222 / 255, alpha: 1) // #DCE9DE
        }
    }
}

extension Color {
    static var nvdDoomBackground: Color { Color(uiColor: .nvdDoomBackground) }
    static var nvdDoomCard: Color { Color(uiColor: .nvdDoomCard) }
    static var nvdDoomAccent: Color { Color(uiColor: .nvdDoomAccent) }
    static var nvdDoomSilver: Color { Color(uiColor: .nvdDoomSilver) }
    // NVD Sideload 1.0 build 5 — bản SwiftUI của 5 màu adaptive trên.
    static var nvdDoomText: Color { Color(uiColor: .nvdDoomText) }
    static var nvdDoomSecondaryText: Color { Color(uiColor: .nvdDoomSecondaryText) }
    static var nvdDoomOnAccent: Color { Color(uiColor: .nvdDoomOnAccent) }
    static var nvdDoomSeparator: Color { Color(uiColor: .nvdDoomSeparator) }
    static var nvdDoomCardSelected: Color { Color(uiColor: .nvdDoomCardSelected) }
}

extension View {
    /// Nền Doom cho List: min iOS 16.0 nên `.scrollContentBackground`
    /// có sẵn, ẩn nền hệ thống để lộ màu Doom.
    @ViewBuilder
    func nvdDoomListBackground() -> some View {
        self.scrollContentBackground(.hidden)
            .background(Color.nvdDoomBackground)
    }
}

// MARK: - Sóng Siri dưới dạng UIView thuần (chỉ iOS — SiriMetalView
// là iOS-only, xem file đó)

#if os(iOS)
/// Sóng Siri (Wave) dưới dạng UIView để màn UIKit đặt *sau* nhãn của
/// phần tử loading. Chỉ sóng, không thẻ kính, không nút chế độ.
/// UIHostingController được giữ ở đây; view của nó lấp đầy view này.
/// Bên gọi chèn nó dưới nhãn rồi gỡ khi hết loading để animation
/// không chạy lúc rỗi.
@objc final class NVDSiriWaveView: UIView {
    private var hosting: UIHostingController<SiriMetalView>?

    /// Chỉ true khi máy chạy được shader. Kiểm tra trước khi dựng view
    /// để không chạm đường fatalError của SiriRenderer.
    static var canRender: Bool {
        guard let device = MTLCreateSystemDefaultDevice() else { return false }
        guard let library = try? device.makeDefaultLibrary(bundle: .main) else { return false }
        return library.makeFunction(name: "siriWaveFragment") != nil
            && library.makeFunction(name: "borderBeam") != nil
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        let hosting = UIHostingController(rootView: SiriMetalView(mode: .wave))
        hosting.view.backgroundColor = .clear
        hosting.view.isUserInteractionEnabled = false
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.topAnchor.constraint(equalTo: topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: bottomAnchor),
            hosting.view.leadingAnchor.constraint(equalTo: leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        self.hosting = hosting
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// Điểm vào C cho màn UIKit. Trả nil khi máy không chạy được shader
/// (lúc đó bên gọi dùng lại thanh tiến độ thường).
@_cdecl("nvd_siri_wave_view")
public func nvd_siri_wave_view() -> UIView? {
    guard NVDSiriWaveView.canRender else { return nil }
    return NVDSiriWaveView(frame: .zero)
}

// MARK: - Sóng Siri trong nút (SwiftUI, NVD 1.2 build 10)
//
// NVD 1.2 build 10 (muc 7): vong xoay loading (ProgressView) BEN
// TRONG nut duoc thay bang song Siri — song THAY THE spinner, khong
// gop them lop trang tri; chu nut van doi sang dang "Dang …" nen nut
// van nhan biet duoc dang tai. Chi khi may khong chay duoc shader
// Metal moi roi ve ProgressView (fallback giong PillButton ben UIKit).
struct NVDButtonSiriWave: View {
    var body: some View {
        if NVDSiriWaveView.canRender {
            SiriMetalView(mode: .wave)
        } else {
            ProgressView()
        }
    }
}
#endif

// MARK: - Beam fallback cho iOS 16 (SwiftUI, gradient xoay)

/// Beam viền fallback cho iOS 16 (SwiftUI, gradient xoay) — tông
/// xanh lục Doom + bạc, đoạn sáng chiếm ~1/3 chu vi như comet
/// của beam Metal. Chạy được từ iOS 16, không cần
/// colorEffect/ShaderLibrary.
struct NVDFallbackBeam: View {
    let shape: BeamShape
    @State private var angle = 0.0

    private var gradient: AngularGradient {
        AngularGradient(
            gradient: Gradient(stops: [
                .init(color: .clear, location: 0.00),
                .init(color: .clear, location: 0.30),
                .init(color: Color.nvdDoomAccent.opacity(0.55), location: 0.44),
                .init(color: Color.nvdDoomSilver, location: 0.54),
                .init(color: Color.nvdDoomAccent.opacity(0.55), location: 0.64),
                .init(color: .clear, location: 0.78),
                .init(color: .clear, location: 1.00),
            ]),
            center: .center,
            startAngle: .degrees(angle),
            endAngle: .degrees(angle + 360)
        )
    }

    var body: some View {
        beamShape
            .allowsHitTesting(false)
            .onAppear {
                guard !UIAccessibility.isReduceMotionEnabled else { return }
                // NVD Sideload 1.0 build 7: beam dung sau khi chuyen tab —
                // onAppear chay lai khi quay ve tab nhung `angle` da o 360
                // (state duoc giu vi UIHostingController van song trong
                // UITabBarController) nen `angle = 360` trong withAnimation
                // la no-op, animation repeatForever cu da bi huy khi view
                // roi hierarchy khong duoc tao lai. Dat ve 0 truoc de
                // luon co thay doi that 0 -> 360 de chay animation moi.
                angle = 0
                withAnimation(.linear(duration: 2.4).repeatForever(autoreverses: false)) {
                    angle = 360
                }
            }
            // Dat ve 0 khi roi man hinh de lan xuat hien sau chac chan
            // chay lai tu dau (luc roi man hinh khong nhin thay nen
            // khong co nhay hinh).
            .onDisappear { angle = 0 }
    }

    @ViewBuilder
    private var beamShape: some View {
        switch shape {
        case .rounded(let r):
            RoundedRectangle(cornerRadius: r, style: .circular)
                .strokeBorder(gradient, lineWidth: 1.5)
        case .capsule:
            Capsule().strokeBorder(gradient, lineWidth: 1.5)
        case .circle:
            Circle().strokeBorder(gradient, lineWidth: 1.5)
        }
    }
}

extension View {
    /// Beam viền NVD cho mọi iOS: Metal (iOS 17+, đúng mẫu tab Nguồn
    /// của NVD 1506) hoặc gradient xoay fallback trên iOS 16 để máy
    /// test iOS 16 vẫn thấy beam. Shape phải khớp outline thật của
    /// view (`.circle` cho nút tròn, `.capsule` cho pill,
    /// `.rounded(r)` đúng bo góc của view).
    @ViewBuilder
    func nvdBeamBorder(shape: BeamShape = .rounded(12), style: BeamStyle = .small) -> some View {
        if #available(iOS 17, *) {
            self.nvdBorderBeam(shape: shape, style: style)
        } else {
            self.overlay(NVDFallbackBeam(shape: shape))
        }
    }
}

// MARK: - Beam border dưới dạng UIView thuần

/// Chỉ viền beam: view trong suốt mà phần thấy được duy nhất là beam
/// động dọc outline (không mặt, không nội dung). Màn UIKit phủ nó
/// lên nút/công tắc đang có để làm viền cho nút đó — không thêm thẻ
/// trang trí. Beam không chặn chạm.
@objc final class NVDBeamBorderView: UIView {
    private var hosting: UIHostingController<AnyView>?

    init(shape: BeamShape, style: BeamStyle = .small) {
        super.init(frame: .zero)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        let content = Color.clear.nvdBeamBorder(shape: shape, style: style)
        let hosting = UIHostingController(rootView: AnyView(content))
        hosting.view.backgroundColor = .clear
        hosting.view.isUserInteractionEnabled = false
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.topAnchor.constraint(equalTo: topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: bottomAnchor),
            hosting.view.leadingAnchor.constraint(equalTo: leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        self.hosting = hosting
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// Điểm vào C cho màn UIKit. `radius` là bo góc của nút/thẻ cần viền.
/// Beam chạy được mọi iOS (Metal trên iOS 17+, fallback dưới đó) nên
/// không cần kiểm tra Metal ở đây.
@_cdecl("nvd_beam_border_view")
public func nvd_beam_border_view(_ radius: Double) -> UIView? {
    return NVDBeamBorderView(shape: .rounded(CGFloat(radius)))
}

// MARK: - Beam viền cho nút UIKit (CALayer conic, iOS 13+)

/// Beam viền cho nút UIKit: gradient conic xoay quanh mép (CALayer),
/// chạy được từ iOS 13 nên máy test iOS 16 thấy beam thật, không cần
/// Metal. Tông xanh lục Doom + bạc. Dùng như overlay phủ kín nút
/// (isUserInteractionEnabled = false nên không chặn chạm). Mask viền
/// đứng yên, chỉ gradient xoay nên bo góc không bị lệch khi quay.
final class NVDUIKitBeamView: UIView {
    enum Shape {
        case rounded(CGFloat)
        case capsule
        /// Bo góc theo từng góc (cho hàng nhóm): `corners` chỉ góc nào bo,
        /// góc còn lại vuông — khớp đúng `maskedCorners` của insetView.
        case corners(radius: CGFloat, corners: UIRectCorner)
    }

    private let shape: Shape
    private let maskLayer = CAShapeLayer()
    private let spinner = CALayer()
    private let gradientLayer = CAGradientLayer()

    init(shape: Shape) {
        self.shape = shape
        super.init(frame: .zero)
        backgroundColor = .clear
        isUserInteractionEnabled = false

        gradientLayer.type = .conic
        gradientLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        gradientLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        let doom = UIColor.nvdDoomAccent
        let silver = UIColor.nvdDoomSilver
        gradientLayer.colors = [
            UIColor.clear.cgColor,
            UIColor.clear.cgColor,
            doom.withAlphaComponent(0.55).cgColor,
            silver.cgColor,
            doom.withAlphaComponent(0.55).cgColor,
            UIColor.clear.cgColor,
            UIColor.clear.cgColor,
        ]
        gradientLayer.locations = [0, 0.30, 0.44, 0.54, 0.64, 0.78, 1.0] as [NSNumber]

        maskLayer.fillColor = UIColor.clear.cgColor
        maskLayer.strokeColor = UIColor.white.cgColor
        maskLayer.lineWidth = 2
        layer.mask = maskLayer

        spinner.addSublayer(gradientLayer)
        layer.addSublayer(spinner)

        if !UIAccessibility.isReduceMotionEnabled {
            self.startRotation()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// NVD Sideload 1.0 build 7: khoi dong lai animation moi khi view vao
    /// lai cua so — animation xoay chi gan 1 lan trong init, khi view roi
    /// khoi cua so luc chuyen tab thi layer roi khoi render tree va
    /// animation vo han co the bi roi, khong co code nao gan lai nen beam
    /// dung im vinh vien. Moi lan vao lai window la gan lai chac chan.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil, !UIAccessibility.isReduceMotionEnabled else { return }
        self.startRotation()
    }

    /// Gan (lai) animation xoay vo han len spinner. Go animation cu truoc
    /// khi gan de khong chong 2 animation; go khi chua co animation cung
    /// khong sao. Pha quay reset ve 0 moi lan gan lai — sao chep chi nhay
    /// 1 vi tri, khong thay doi mau sac hay hinh dang vien.
    private func startRotation() {
        spinner.removeAnimation(forKey: "nvdBeamRotation")
        let rotation = CABasicAnimation(keyPath: "transform.rotation.z")
        rotation.fromValue = 0
        rotation.toValue = CGFloat.pi * 2
        rotation.duration = 2.4
        rotation.repeatCount = .infinity
        spinner.add(rotation, forKey: "nvdBeamRotation")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        spinner.frame = bounds
        gradientLayer.frame = bounds
        let inset = bounds.insetBy(dx: 1, dy: 1)
        switch shape {
        case .rounded(let r):
            maskLayer.path = UIBezierPath(roundedRect: inset, cornerRadius: max(r - 1, 0)).cgPath
        case .capsule:
            maskLayer.path = UIBezierPath(roundedRect: inset, cornerRadius: max(min(inset.height, inset.width) / 2, 0)).cgPath
        case .corners(let r, let corners):
            maskLayer.path = UIBezierPath(roundedRect: inset, byRoundingCorners: corners, cornerRadii: CGSize(width: max(r - 1, 0), height: max(r - 1, 0))).cgPath
        }
        maskLayer.frame = bounds
    }

    /// Phủ beam lên một nút UIKit (giữ lại nút gốc, chỉ thêm overlay).
    /// Gọi sau khi nút đã có frame/autolayout xong; overlay tự theo
    /// kích thước nút qua autoresizing mask.
    @discardableResult
    static func add(to button: UIButton, shape: Shape = .capsule) -> NVDUIKitBeamView {
        let beam = NVDUIKitBeamView(shape: shape)
        beam.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(beam)
        NSLayoutConstraint.activate([
            beam.topAnchor.constraint(equalTo: button.topAnchor),
            beam.bottomAnchor.constraint(equalTo: button.bottomAnchor),
            beam.leadingAnchor.constraint(equalTo: button.leadingAnchor),
            beam.trailingAnchor.constraint(equalTo: button.trailingAnchor),
        ])
        return beam
    }
}

// MARK: - Kính cho nút UIKit

/// Kính cho nút UIKit: lớp blur ultra-thin + viền sáng, tương đương
/// fallback của NVDGlass (không cần iOS 26). Chèn sau nền của nút,
/// không đổi layout. Chỉ dùng cho nút mà code tự quản lý màu nền
/// (không dùng cho PillButton — PillButton tự set backgroundColor
/// trong update() nên sẽ đè mất).
enum NVDUIKitGlass {
    @discardableResult
    static func apply(to button: UIButton, cornerRadius: CGFloat) -> UIVisualEffectView {
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
        blur.isUserInteractionEnabled = false
        blur.translatesAutoresizingMaskIntoConstraints = false
        blur.layer.cornerRadius = cornerRadius
        blur.clipsToBounds = true
        blur.layer.borderColor = UIColor.white.withAlphaComponent(0.3).cgColor
        blur.layer.borderWidth = 0.5
        button.insertSubview(blur, at: 0)
        NSLayoutConstraint.activate([
            blur.topAnchor.constraint(equalTo: button.topAnchor),
            blur.bottomAnchor.constraint(equalTo: button.bottomAnchor),
            blur.leadingAnchor.constraint(equalTo: button.leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: button.trailingAnchor),
        ])
        button.backgroundColor = .clear
        button.layer.cornerRadius = cornerRadius
        button.clipsToBounds = true
        return blur
    }
}
