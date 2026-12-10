import SwiftUI

/// Tab Quản lý — M2: "Kiểm tra kết nối" chạy thật qua NVDConnectionCheckUseCase
/// (fetchUDID + probe VPN độc lập). Giữ các sửa đúng của build 9/10:
/// - Không có mục "Gia hạn tự động", không có "Hướng dẫn tự động hoá 23:00",
///   không có công tắc 4G (4G mặc định bật).
/// - Dòng loopback chỉ hiện 10.7.* (NVDVPN.displayLoopbackAddress).
/// - Có mục "Nhật ký chẩn đoán" ngay từ bản đầu (bài học §30).
struct ManageView: View {
    @State private var isPaired = NVDPairingState.isPaired()
    @State private var loopbackAddress = NVDVPN.defaultLoopbackPeer
    @State private var isCheckingConnection = false
    @State private var checkedUDID: String?
    @State private var connectionError: NVDUDIDError?
    @State private var vpnStatus: NVDVPNReadiness = .unknown
    @State private var hasCheckedConnection = false
    @State private var account: NVDAppleAccount?

    var body: some View {
        NavigationStack {
            List {
                Section("LocalDevVPN") {
                    BorderBeamView {
                        VStack(alignment: .leading, spacing: 12) {
                            Toggle("Tự bật LocalDevVPN", isOn: .constant(true))
                            Toggle("Chỉ bật VPN khi gia hạn", isOn: .constant(true))
                            HStack {
                                Text("Địa chỉ VPN loopback")
                                Spacer()
                                Text(loopbackAddress).foregroundStyle(.secondary)
                            }
                            SiriWaveButton(title: "Kiểm tra kết nối", loadingTitle: "Đang kiểm tra…",
                                           isLoading: isCheckingConnection) {
                                runConnectionCheck()
                            }
                            if hasCheckedConnection {
                                if let checkedUDID {
                                    HStack {
                                        Text("UDID thật")
                                        Spacer()
                                        Text(checkedUDID).foregroundStyle(.secondary)
                                            .font(.footnote).monospaced()
                                    }
                                    HStack {
                                        Text("Địa chỉ VPN loopback")
                                        Spacer()
                                        Text(loopbackAddress).foregroundStyle(.secondary)
                                    }
                                    Text(vpnStatusText).foregroundStyle(.secondary).font(.footnote)
                                } else {
                                    // Chưa lấy được UDID thật — nói rõ + nút xem log chẩn đoán.
                                    Text("Chưa lấy được UDID thật.")
                                        .foregroundStyle(.red).font(.footnote)
                                    if let connectionError {
                                        Text(connectionError.userMessage)
                                            .foregroundStyle(.secondary).font(.footnote)
                                    }
                                    NavigationLink(destination: DiagnosticsLogView()) {
                                        Label("Xem log chẩn đoán", systemImage: "doc.text")
                                    }
                                }
                            }
                        }
                        .padding(4)
                    }
                }

                Section {
                    BorderBeamView {
                        NavigationLink(destination: AccountView(
                            account: account,
                            onSignedIn: { signedIn in
                                account = signedIn
                                saveAccount(signedIn)
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Tài khoản")
                                Text(account?.email ?? "Chưa đăng nhập")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .padding(4)
                    }
                    BorderBeamView {
                        NavigationLink(destination: PairingView(isPaired: $isPaired)) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Ghép đôi trên máy này")
                                Text(isPaired ? "Đã ghép đôi — NVD"
                                     : "iOS 27 trở lên: ghép đôi trong Cài đặt, không cần máy tính.")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        .padding(4)
                    }
                    BorderBeamView {
                        NavigationLink(destination: CertificatesView(account: account)) {
                            // 1 icon khóa duy nhất (build 10 đã sửa đúng).
                            Label("Chứng chỉ", systemImage: "key.fill")
                        }
                        .padding(4)
                    }
                    BorderBeamView {
                        NavigationLink(destination: DiagnosticsLogView()) {
                            Label("Nhật ký chẩn đoán", systemImage: "doc.text")
                        }
                        .padding(4)
                    }
                }
            }
            .navigationTitle("Quản lý")
            .onAppear {
                loadDefaultAccount()
            }
        }
    }

    /// Đọc tài khoản mặc định từ NVDStore (M3: đăng nhập xong lưu vào đây).
    private func loadDefaultAccount() {
#if canImport(CoreData)
        let store = NVDStore()
        guard (try? store.load()) != nil else { return }
        account = store.defaultAccount()?.toModel()
#endif
    }

    /// Lưu tài khoản vừa đăng nhập vào NVDStore, đặt làm mặc định.
    private func saveAccount(_ signedIn: NVDAppleAccount) {
#if canImport(CoreData)
        let store = NVDStore()
        guard (try? store.load()) != nil else { return }
        let existing = store.fetchAccounts().first { $0.email == signedIn.email }
        if existing == nil {
            let type: NVDAccountType = signedIn.isFreeAccount ? .free : .individual
            store.insertAccount(signedIn, type: type, isDefault: true)
        } else if let existingID = existing?.id {
            store.setDefaultAccount(id: existingID)
        }
#endif
    }

    private var vpnStatusText: String {
        switch vpnStatus {
        case .connected(let peerIP):
            return "VPN đang bật (peer \(peerIP))."
        case .disconnected:
            return "VPN chưa bật — hãy bật LocalDevVPN rồi kiểm tra lại."
        case .unknown:
            return "Chưa xác định được trạng thái VPN."
        }
    }

    /// Chạy kiểm tra kết nối: fetchUDID + probe VPN độc lập.
    /// Lỗi UDID hiện đúng lỗi UDID, không bao giờ dịch thành lỗi VPN.
    private func runConnectionCheck() {
        isCheckingConnection = true
        let deviceService = NVDDeviceService(
            gateway: NVDMinimuxerGatewayAdapter.makeIfAvailable(),
            discovery: NVDNetServiceRemotePairingDiscovery())
        let useCase = NVDConnectionCheckUseCase(deviceService: deviceService)
        Task {
            let result = await useCase.run()
            checkedUDID = result.udid
            connectionError = result.udidError
            vpnStatus = result.vpn
            loopbackAddress = result.loopbackAddress
            hasCheckedConnection = true
            isCheckingConnection = false
        }
    }
}

/// Màn Nhật ký chẩn đoán nằm ở App/DiagnosticsLogView.swift (M1:
/// xem/lọc/xuất/xóa). Hàng NavigationLink ở trên giữ nguyên, không đổi layout.
