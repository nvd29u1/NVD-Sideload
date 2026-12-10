import SwiftUI

/// Màn ghép đôi trên máy — M2 (REWRITE-PLAN §4.2).
/// iOS 27+: tự ghép đôi qua PairableHost (mã 6 số, timeout 180 giây, session guard),
/// lưu PairingFile_RemoteRP.plist + nạp lại minimuxer ngay sau khi pair xong.
/// iOS 26 trở xuống: nhập tệp ghép nối Lockdown qua Document Picker
/// (hàng nhập tệp ẩn trên iOS 27).
struct PairingView: View {
    @Binding var isPaired: Bool
    @State private var pairingCode: String?
    @State private var isPairing = false
    @State private var pairingError: String?
    @State private var showFilePicker = false
    @State private var importMessage: String?

    private var pairingUseCase: NVDPairingUseCase {
        NVDPairingUseCase(gateway: NVDMinimuxerGatewayAdapter.makeIfAvailable())
    }

    var body: some View {
        List {
            Section {
                BorderBeamView {
                    Text("Ghép đôi máy này với NVD Sideload ngay trên máy — không cần máy tính, không cần tệp ghép nối. Chỉ iOS 27 trở lên.")
                }
            }
            Section("Các bước") {
                BorderBeamView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("1. Bấm \"Bắt đầu ghép đôi\" bên dưới — app hiện mã 6 số.")
                        Text("2. Mở Cài đặt › Quyền riêng tư & Bảo mật › Chế độ nhà phát triển, kéo xuống cuối rồi chạm \"Ghép đôi với NVD Sideload\".")
                        Text("3. Nhập mã 6 số hiện trong app vào ô trong Cài đặt rồi chờ ghép đôi xong.")
                    }
                    .padding(4)
                }
            }
            Section("Mẹo") {
                BorderBeamView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Không thấy mục ghép đôi? Trong lúc mã đang hiện, tắt Wi-Fi rồi bật lại — mục ghép đôi sẽ hiện ra. Đang dùng 4G thì bật/tắt Chế độ máy bay thay cho Wi-Fi.")
                        Text("Giữ Wi-Fi đang bật trong lúc ghép đôi. Nếu máy hỏi quyền Mạng cục bộ, bấm Cho phép.")
                    }
                    .padding(4)
                }
            }
            if let pairingCode {
                Section("Mã ghép đôi") {
                    BorderBeamView {
                        Text(pairingCode).font(.largeTitle.monospacedDigit())
                    }
                }
            }
            Section {
                BorderBeamView {
                    VStack(alignment: .leading, spacing: 12) {
                        SiriWaveButton(title: "Bắt đầu ghép đôi", loadingTitle: "Đang chờ ghép đôi…",
                                       isLoading: isPairing) {
                            startSelfPairing()
                        }
                        if isPaired {
                            Label("Đã ghép đôi — NVD", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(Color(hex: NVDThemeAccent.dark))
                        }
                        if let pairingError {
                            Text(pairingError).foregroundStyle(.red).font(.footnote)
                        }
                    }
                    .padding(4)
                }
            }

            // Nhập tệp ghép nối Lockdown — chỉ iOS 26 trở xuống, ẩn trên iOS 27.
            if !NVDDeviceInfo.isIOS27OrLater {
                Section("Nhập tệp ghép nối (iOS 26 trở xuống)") {
                    BorderBeamView {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Chọn tệp .mobiledevicepairing đã xuất từ máy tính. " +
                                 "Tệp này có UDID thật nên lấy được UDID ngay sau khi nhập.")
                            SiriWaveButton(title: "Chọn tệp ghép nối", loadingTitle: "Đang nhập…",
                                           isLoading: false) {
                                showFilePicker = true
                            }
                            if let importMessage {
                                Text(importMessage).foregroundStyle(.secondary).font(.footnote)
                            }
                        }
                        .padding(4)
                    }
                }
            }
        }
        .navigationTitle("Ghép đôi trên máy này")
        .sheet(isPresented: $showFilePicker) {
            PairingFilePicker(onPick: { data in
                showFilePicker = false
                importLockdownFile(data: data)
            }, onCancel: {
                showFilePicker = false
            })
        }
    }

    private func startSelfPairing() {
        pairingError = nil
        pairingCode = nil
        isPairing = true
        let session = NVDMinimuxerPairingSession.makeIfAvailable()
        let useCase = pairingUseCase
        Task {
            do {
                try await useCase.startSelfPairing(session: session) { code in
                    pairingCode = code
                }
                isPaired = true
                pairingCode = nil
            } catch let error as NVDPairingError {
                // Lỗi nạp lại minimuxer cũng hiện ở đây, không log lặng.
                pairingError = error.userMessage
                pairingCode = nil
            } catch {
                pairingError = "Ghép đôi thất bại: \(error)"
                pairingCode = nil
            }
            isPairing = false
        }
    }

    private func importLockdownFile(data: Data) {
        do {
            try pairingUseCase.importLockdownFile(data: data)
            isPaired = true
            importMessage = "Đã nhập tệp ghép nối Lockdown — lấy được UDID thật."
        } catch let error as NVDPairingError {
            importMessage = error.userMessage
        } catch {
            importMessage = "Nhập tệp thất bại: \(error)"
        }
    }
}
