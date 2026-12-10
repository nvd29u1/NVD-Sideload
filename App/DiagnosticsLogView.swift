import SwiftUI
import UIKit

/// Màn Nhật ký chẩn đoán — M1 (REWRITE-PLAN §4.6).
/// Xem log từ `NVDDiagnosticsLog` (ring buffer 500 dòng + file
/// Documents/NVD-Diagnostics.log xoay vòng 1 MB), lọc theo category,
/// xuất log (share sheet, bản xuất đã che UDID/email/token),
/// xóa log. Không dùng spinner hệ thống —
/// nút nào đang tải thì dùng sóng Siri (SiriWaveView).
struct DiagnosticsLogView: View {
    /// Category lọc — nil = Tất cả. Chỉ 5 category chẩn đoán theo plan
    /// (`.general` vẫn hiện khi chọn Tất cả).
    enum Filter: String, CaseIterable, Identifiable {
        case all, tunnel, pairing, sign, refresh, auth
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return "Tất cả"
            case .tunnel: return "Tunnel"
            case .pairing: return "Ghép đôi"
            case .sign: return "Ký"
            case .refresh: return "Gia hạn"
            case .auth: return "Đăng nhập"
            }
        }
        var category: NVDDiagnosticsLog.Category? {
            switch self {
            case .all: return nil
            case .tunnel: return .tunnel
            case .pairing: return .pairing
            case .sign: return .sign
            case .refresh: return .refresh
            case .auth: return .auth
            }
        }
    }

    @State private var filter: Filter = .all
    @State private var entries: [NVDDiagnosticsLog.Entry] = []
    @State private var isLoadingLog = false
    @State private var isPreparingExport = false
    @State private var exportText: String = ""
    @State private var showShareSheet = false
    @State private var showClearConfirm = false

    private var filteredEntries: [NVDDiagnosticsLog.Entry] {
        guard let category = filter.category else { return entries }
        return entries.filter { $0.category == category }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Lọc theo loại", selection: $filter) {
                ForEach(Filter.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding()

            if isLoadingLog {
                // Đang tải log từ file — sóng Siri thay spinner.
                VStack(spacing: 12) {
                    SiriWaveView().frame(height: 28).padding(.horizontal, 48)
                    Text("Đang tải nhật ký…").foregroundStyle(.secondary).font(.footnote)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredEntries.isEmpty {
                VStack(spacing: 8) {
                    Text("Chưa có log.")
                    Text("Log sẽ ghi mọi bước tunnel, ghép đôi, ký, gia hạn, đăng nhập.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(Array(filteredEntries.enumerated()), id: \.offset) { _, entry in
                        BorderBeamView {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("[\(entry.category.rawValue)]")
                                        .font(.caption).bold()
                                        .foregroundStyle(Color(hex: NVDThemeAccent.dark))
                                    Spacer()
                                    Text(entry.date, style: .time)
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Text(entry.message).font(.caption).textSelection(.enabled)
                            }
                            .padding(4)
                        }
                    }
                .listStyle(.plain)
            }

            Divider()
            BorderBeamView {
                HStack(spacing: 12) {
                    SiriWaveButton(title: "Xuất log", loadingTitle: "Đang chuẩn bị…",
                                   isLoading: isPreparingExport) {
                        prepareExport()
                    }
                    Button(role: .destructive) {
                        showClearConfirm = true
                    } label: {
                        Text("Xóa log")
                            .frame(maxWidth: .infinity, minHeight: 52)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(4)
            }
            .padding()
        }
        .navigationTitle("Nhật ký chẩn đoán")
        .onAppear { reloadLog() }
        .confirmationDialog("Xóa toàn bộ nhật ký chẩn đoán?",
                            isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("Xóa log", role: .destructive) {
                NVDDiagnosticsLog.shared.clear()
                reloadLog()
            }
            Button("Hủy", role: .cancel) { }
        } message: {
            Text("Log đã xóa không khôi phục được. File NVD-Diagnostics.log cũng bị xóa.")
        }
        .sheet(isPresented: $showShareSheet) {
            NVDShareSheet(text: exportText)
        }
    }

    private func reloadLog() {
        isLoadingLog = true
        Task {
            // Đọc file trên nền để không chặn UI khi file lớn.
            await Task.detached {
                NVDDiagnosticsLog.shared.loadPersistedEntries()
            }.value
            entries = NVDDiagnosticsLog.shared.entries()
            isLoadingLog = false
        }
    }

    private func prepareExport() {
        isPreparingExport = true
        Task {
            // Bản xuất đã che UDID/email/token (NVDDiagnosticsLog.exportText).
            let text = await Task.detached {
                NVDDiagnosticsLog.shared.exportText()
            }.value
            exportText = text.isEmpty
                ? "Nhật ký chẩn đoán NVD Sideload — chưa có log."
                : text
            isPreparingExport = false
            showShareSheet = true
        }
    }
}

/// Share sheet hệ thống (UIActivityViewController) — để gửi log đã che
/// cho em qua chat. iOS 16+, không cần ShareLink.
struct NVDShareSheet: UIViewControllerRepresentable {
    var text: String

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [text], applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController,
                                context: Context) {}
}
