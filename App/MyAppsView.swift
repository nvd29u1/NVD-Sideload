import SwiftUI

/// Tab Ứng dụng của tôi — M4: nút + mở màn Ký & Cài IPA, danh sách app đã cài
/// đọc từ NVDStore (lưu khi cài xong ở M4). Nút "Gia hạn tất cả" là SwiftUI +
/// sóng Siri (bản cũ dùng UIButton thuần nên build 10 không đổi được loading
/// của nó — lỗi đã biết, sửa tận gốc ở đây). Gia hạn thật ở M5.
struct MyAppsView: View {
    @State private var isRefreshing = false
    @State private var apps: [NVDInstalledApp] = []
    @State private var account: NVDAppleAccount?
    @State private var certificate: NVDCertificateInfo?
    @State private var remainingAppIDs: Int?
    @State private var refreshResult: String?
    @State private var showRefreshResult = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    BorderBeamView {
                        SiriWaveButton(title: "Gia hạn tất cả", loadingTitle: "Đang gia hạn…",
                                       isLoading: isRefreshing) {
                            refreshAll()
                        }
                    }
                }
                Section("App đã cài") {
                    if apps.isEmpty {
                        Text("Chưa có app nào. Cài IPA bằng nút + ở trên.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(apps) { app in
                        BorderBeamView {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(app.name)
                                    Text(app.version)
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let days = app.daysUntilExpiry {
                                    Text("\(days) NGÀY")
                                        .padding(.horizontal, 10).padding(.vertical, 4)
                                        .background(Color(hex: NVDThemeAccent.dark))
                                        .foregroundStyle(.white)
                                        .clipShape(Capsule())
                                }
                            }
                            .padding(4)
                        }
                    }
                }
            }
            .navigationTitle("Ứng dụng của tôi")
            .toolbar {
                NavigationLink(destination: SignInstallView(
                    account: account,
                    certificate: certificate,
                    teamID: account?.teamID ?? "",
                    remainingAppIDs: remainingAppIDs,
                    knownBundleIdentifiers: Set(apps.map(\.bundleIdentifier)),
                    onInstalled: { app, remaining in
                        apps.append(app)
                        remainingAppIDs = remaining
                        saveInstalledApp(app)
                    }
                )) {
                    Image(systemName: "plus")
                }
            }
            .onAppear {
                loadFromStore()
            }
            .alert("Gia hạn", isPresented: $showRefreshResult) {
                Button("OK", role: .cancel) {}
                Button("Xem log chẩn đoán") {
                    // Mở màn Nhật ký chẩn đoán — Quản lý đã có hàng này (M1).
                    NVDDiagnosticsLog.shared.log(.refresh, "Người dùng mở log sau khi gia hạn")
                }
            } message: {
                Text(refreshResult ?? "")
            }
        }
    }

    /// Gia hạn tất cả trong app (M5): tuần tự 1 nhóm, NVD cuối cùng, chờ VPN
    /// tối đa 5 giây, lỗi UDID không dịch thành lỗi VPN. Nút dùng sóng Siri
    /// (SiriWaveButton), không spinner. Xong hiện dialog kết quả + cập nhật
    /// hạn mới vào NVDStore cho app đã gia hạn xong.
    private func refreshAll() {
        guard !isRefreshing else { return }
        isRefreshing = true
        Task {
            let deviceService = NVDDeviceService(
                gateway: NVDMinimuxerGatewayAdapter.makeIfAvailable(),
                log: NVDDiagnosticsLog.shared)
            let useCase = NVDRefreshUseCase(
                vpnReadiness: { await NVDVPNProbe.check() },
                udidProvider: { try await deviceService.fetchUDID().udid },
                refreshGateway: NVDMinimuxerRefreshAdapter.makeIfAvailable(),
                notifier: NVDUserNotificationRefreshNotifier(),
                log: NVDDiagnosticsLog.shared)
            let report = await useCase.refreshAll(
                apps: apps, account: account, certificate: certificate,
                teamID: account?.teamID ?? "")
            applyRefreshReport(report)
            refreshResult = report.summaryDialog
            isRefreshing = false
            showRefreshResult = true
        }
    }

    /// Cập nhật hạn mới của app đã gia hạn xong vào NVDStore.
    private func applyRefreshReport(_ report: NVDRefreshReport) {
        guard !report.refreshed.isEmpty else { return }
#if canImport(CoreData)
        let store = NVDStore()
        do {
            try store.load()
        } catch {
            NVDDiagnosticsLog.shared.log(.refresh, "Không nạp được NVDStore để cập nhật hạn: \(error)")
            return
        }
        for entry in report.refreshed {
            guard let index = apps.firstIndex(where: { $0.bundleIdentifier == entry.bundleIdentifier }) else {
                continue
            }
            var updated = apps[index]
            updated.expirationDate = entry.newExpirationDate
            apps[index] = updated
            store.updateApp(updated, teamID: account?.teamID, refreshedDate: Date())
        }
#endif
    }

    /// Đọc tài khoản mặc định + chứng chỉ đang dùng + app đã cài từ NVDStore.
    private func loadFromStore() {
#if canImport(CoreData)
        let store = NVDStore()
        do {
            try store.load()
        } catch {
            NVDDiagnosticsLog.shared.log(.general, "[store] Không nạp được NVDStore: \(error)")
            return
        }
        account = store.defaultAccount()?.toModel()
        let certs = store.fetchCertificates().map { $0.toModel() }
        if let activeSerial = NVDActiveCertificate.activeSerialNumber() {
            certificate = certs.first { $0.serialNumber == activeSerial }
        }
        if certificate == nil {
            certificate = certs.first { $0.hasPrivateKeyOnDevice }
        }
        apps = store.fetchInstalledApps().map { $0.toModel() }
#endif
    }

    /// Lưu app vừa cài xong vào NVDStore (M4).
    private func saveInstalledApp(_ app: NVDInstalledApp) {
#if canImport(CoreData)
        let store = NVDStore()
        do {
            try store.load()
        } catch {
            NVDDiagnosticsLog.shared.log(.general, "[store] Không nạp được NVDStore: \(error)")
            return
        }
        if store.app(withBundleIdentifier: app.bundleIdentifier) != nil {
            store.updateApp(app, teamID: account?.teamID, refreshedDate: Date())
        } else {
            store.insertApp(app, teamID: account?.teamID, refreshedDate: Date())
        }
#endif
    }
}
