#if os(iOS)
import SwiftUI

/// Root of the "Ký IPA" tab: the whole signing feature (library, certificates,
/// sign settings) with its own 3-way switcher at the top (same capsule
/// section bar as the Download tab), toast +
/// busy overlays, the certificate-import sheet and the sign sheet.
///
/// The switcher is a plain button bar, not a nested TabView (two tab bars
/// stacked look broken). The index lives in SignAppState.tab, so deep links
/// and buttons (handleOpen, "Change", ...) keep working exactly as before.
struct SignRootView: View {
    @EnvironmentObject var state: SignAppState
    @EnvironmentObject var certImport: CertificateImportCoordinator
    @Environment(\.scenePhase) var phase

    var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                signTabBar
                // Đợt 5, build 17: chạy dạng guest trong LiveContainer thì
                // nhập file/cài đặt không hoạt động được (đã chứng minh với
                // NVDsign 24/11) — báo rõ ngay đầu tab thay vì lỗi lặng lẽ.
                if LiveContainerGuest.isGuest {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text(L("Running inside LiveContainer: file import and install don't work here. Install the real app directly to use them."))
                            .font(.footnote)
                            .multilineTextAlignment(.leading)
                    }
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12))
                }
                Group {
                    switch state.tab {
                    case 1:
                        CertificatesView()
                    default:
                        LibraryView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let t = state.toast {
                SignToastView(text: t)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .padding(.top, 8)
                    .onTapGesture { state.toast = nil }
                    .zIndex(10)
            }
            if let b = state.busy {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(b).font(.subheadline.weight(.semibold))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .glassy()
                .padding(.top, 8)
                .zIndex(9)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: state.toast)
        .sheet(isPresented: $certImport.presented) {
            ImportCertificateView(prefillP12: certImport.p12, prefillProfile: certImport.profile)
                .environmentObject(state)
        }
        .sheet(item: $state.pendingSign) { app in
            SignView(app: app).environmentObject(state)
        }
        .onChange(of: phase) { p in
            if p == .active { Task { await state.scanInbox() } }
        }
        .task {
            // Build 18: ghi 1 lần các giá trị phát hiện guest thật
            // (bundleIdentifier + processName) để lần test sau đối chiếu
            // được banner hiện/ẩn là đúng hay sai.
            LiveContainerGuest.logDetectionOnce()
            if Diagnostics.enabled { await Diagnostics.run(state) }
            await state.scanInbox()
            if state.certificates.contains(where: { $0.ocspChecked == nil || $0.ocspChecked! < Date().addingTimeInterval(-3600) }) {
                await state.refreshAllOCSP()
            }
        }
        .background(Color.nvdDoomBackground.ignoresSafeArea())
        .tint(SignTheme.rose)
        .preferredColorScheme(state.settings.appearance == 1 ? .light : state.settings.appearance == 2 ? .dark : nil)
    }

    /// Thanh mục trên cùng, cùng kiểu viên thuốc như tab Tải IPA
    /// (NVDGopTabs.sectionBar) để hai tab con trông thống nhất.
    private var signTabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                signTabButton(index: 0, title: L("Library"), systemImage: "square.stack.3d.up")
                signTabButton(index: 1, title: L("Certificates"), systemImage: "checkmark.seal")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private func signTabButton(index: Int, title: String, systemImage: String) -> some View {
        SwiftUI.Button { state.tab = index } label: {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                Text(title)
            }
            .font(.subheadline.weight(state.tab == index ? .semibold : .regular))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                state.tab == index
                    ? SignTheme.rose.opacity(0.18)
                    : Color.nvdDoomSilver.opacity(0.18)
            )
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
#endif
