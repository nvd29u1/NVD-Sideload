import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Màn Chứng chỉ — hoàn thiện M3.
/// Quy tắc đã chốt: tên cert mới "NVD Sideload - <tên máy>", 1 icon khóa,
/// khóa nút Thu hồi với cert đang chạy app (ghi rõ lý do), "Thiếu chứng chỉ ký"
/// mất khi có cert dùng được. Nút tải dùng sóng Siri, không spinner.
/// Cần tài khoản đã đăng nhập (truyền từ ManageView/AccountView); chưa có
/// tài khoản thì hiện hướng dẫn đăng nhập thay vì gọi portal.
struct CertificatesView: View {
    var account: NVDAppleAccount?

    @State private var certificates: [NVDCertificateInfo] = []
    @State private var isLoading = false
    @State private var isCreating = false
    @State private var revokingSerial: String?
    @State private var errorMessage: String?
    @State private var hasLoaded = false

    var body: some View {
        List {
            Section {
                BorderBeamView {
                    VStack(alignment: .leading, spacing: 12) {
                        // 1 icon khóa duy nhất trong màn này.
                        Label("Chứng chỉ ký iOS Development", systemImage: "key.fill")
                            .font(.headline)
                        SiriWaveButton(title: "Tạo chứng chỉ", loadingTitle: "Đang tạo…",
                                       isLoading: isCreating) {
                            createCertificate()
                        }
                        .disabled(account == nil)
                        SiriWaveButton(title: "Tải lại", loadingTitle: "Đang tải…",
                                       isLoading: isLoading) {
                            loadCertificates()
                        }
                        .disabled(account == nil)
                        if account == nil {
                            Text("Chưa đăng nhập — hãy đăng nhập ở mục Tài khoản trước.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .padding(4)
                }
            }
            Section("Chứng chỉ ký") {
                if hasLoaded && certificates.isEmpty {
                    Text("Chưa có chứng chỉ ký.")
                        .foregroundStyle(.secondary)
                }
                ForEach(certificates) { cert in
                    BorderBeamView {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(cert.name)
                            Text("Hết hạn: \(cert.expirationDate, style: .date)")
                                .font(.footnote).foregroundStyle(.secondary)
                            Text("Serial: \(cert.serialNumber)")
                                .font(.footnote).foregroundStyle(.secondary)
                            if cert.hasPrivateKeyOnDevice {
                                Text("Dùng được để ký")
                                    .font(.footnote).foregroundStyle(Color(hex: NVDThemeAccent.dark))
                            }
                            if NVDActiveCertificate.isActive(cert) {
                                Text("Đang dùng để ký")
                                    .font(.footnote).foregroundStyle(Color(hex: NVDThemeAccent.dark))
                            }
                            if cert.isRunningAppCertificate {
                                Text("Đang chạy app này nên không thu hồi được.")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            Button(role: .destructive) {
                                revokeCertificate(cert)
                            } label: {
                                if revokingSerial == cert.serialNumber {
                                    SiriWaveView().frame(height: 24)
                                } else {
                                    Text("Thu hồi")
                                }
                            }
                            .disabled(!NVDCertificatesUseCase.canRevoke(cert)
                                      || revokingSerial != nil)
                        }
                        .padding(4)
                    }
                }
            }
            if let errorMessage {
                Section {
                    Text(errorMessage).foregroundStyle(.red).font(.footnote)
                }
            }
            Text("Chứng chỉ đã đăng ký trên nhóm Apple Developer. Thu hồi sẽ làm chứng chỉ mất hiệu lực trên cổng của Apple.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .navigationTitle("Chứng chỉ")
        .onAppear {
            if !hasLoaded { loadCertificates() }
        }
    }

    private func makeUseCase() -> NVDCertificatesUseCase {
        NVDCertificatesUseCase(service: NVDSideSignCertificatesAdapter.makeIfAvailable())
    }

    private func loadCertificates() {
        guard let account else { return }
        errorMessage = nil
        isLoading = true
        let useCase = makeUseCase()
        Task {
            do {
                certificates = try await useCase.listCertificates(account: account)
                hasLoaded = true
                isLoading = false
            } catch let error as NVDCertificateError {
                isLoading = false
                hasLoaded = true
                errorMessage = error.userMessage
            } catch {
                isLoading = false
                hasLoaded = true
                errorMessage = "Không tải được chứng chỉ: \(error.localizedDescription)"
            }
        }
    }

    private func createCertificate() {
        guard let account else { return }
        errorMessage = nil
        isCreating = true
        let useCase = makeUseCase()
        Task {
            do {
                let cert = try await useCase.createCertificate(
                    account: account, deviceName: currentDeviceName())
                certificates.append(cert)
                isCreating = false
            } catch let error as NVDCertificateError {
                isCreating = false
                errorMessage = error.userMessage
            } catch {
                isCreating = false
                errorMessage = "Không tạo được chứng chỉ: \(error.localizedDescription)"
            }
        }
    }

    private func revokeCertificate(_ cert: NVDCertificateInfo) {
        guard let account else { return }
        errorMessage = nil
        revokingSerial = cert.serialNumber
        let useCase = makeUseCase()
        Task {
            do {
                try await useCase.revokeCertificate(cert, account: account)
                certificates.removeAll { $0.id == cert.id }
                revokingSerial = nil
            } catch let error as NVDCertificateError {
                revokingSerial = nil
                errorMessage = error.userMessage
            } catch {
                revokingSerial = nil
                errorMessage = "Không thu hồi được: \(error.localizedDescription)"
            }
        }
    }

    private func currentDeviceName() -> String {
#if canImport(UIKit)
        UIDevice.current.name
#else
        "Thiết bị này"
#endif
    }
}

