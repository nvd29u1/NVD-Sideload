import SwiftUI
import UniformTypeIdentifiers

/// Màn Ký + Cài IPA (M4): chọn file IPA qua Document Picker, hiện tên /
/// bundle / version, nút Ký & Cài dùng sóng Siri khi chạy, tiến độ từng bước
/// bằng chữ, KHÔNG phần trăm giả. Cài xong hiện kết quả rõ ràng + số App ID
/// còn lại. Lưu app đã cài vào NVDStore ở tầng cha qua `onInstalled`.
struct SignInstallView: View {
    var account: NVDAppleAccount?
    var certificate: NVDCertificateInfo?
    var teamID: String = ""
    var udid: String = ""
    /// Số App ID còn lại trên cổng (nil = chưa biết, không hiện).
    var remainingAppIDs: Int?
    var knownBundleIdentifiers: Set<String> = []
    var onInstalled: (NVDInstalledApp, Int) -> Void = { _, _ in }

    @State private var showPicker = false
    @State private var ipaURL: URL?
    @State private var ipaInfo: NVDIPAInfo?
    @State private var isRunning = false
    @State private var currentStep = ""
    @State private var errorMessage: String?
    @State private var installedApp: NVDInstalledApp?

    var body: some View {
        List {
            Section("Tệp IPA") {
                BorderBeamView {
                    VStack(alignment: .leading, spacing: 12) {
                        Button("Chọn tệp IPA…") { showPicker = true }
                        if let ipaURL {
                            Text(ipaURL.lastPathComponent).font(.footnote).foregroundStyle(.secondary)
                        }
                        if let ipaInfo {
                            HStack {
                                Text("Tên")
                                Spacer()
                                Text(ipaInfo.name).foregroundStyle(.secondary)
                            }
                            HStack {
                                Text("Bundle")
                                Spacer()
                                Text(ipaInfo.bundleIdentifier).foregroundStyle(.secondary)
                                    .font(.footnote).monospaced()
                            }
                            HStack {
                                Text("Phiên bản")
                                Spacer()
                                Text(ipaInfo.version).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(4)
                }
            }

            if let remainingAppIDs {
                Section {
                    BorderBeamView {
                        HStack {
                            Text("Còn App ID")
                            Spacer()
                            Text("\(remainingAppIDs) App ID").foregroundStyle(.secondary)
                        }
                        .padding(4)
                    }
                }
            }

            Section {
                BorderBeamView {
                    VStack(alignment: .leading, spacing: 12) {
                        SiriWaveButton(title: "Ký & Cài", loadingTitle: "Đang ký & cài…",
                                       isLoading: isRunning) {
                            signAndInstall()
                        }
                        .disabled(ipaURL == nil || account == nil || certificate == nil)
                        if account == nil {
                            Text("Chưa đăng nhập — hãy đăng nhập ở mục Tài khoản trước.")
                                .font(.footnote).foregroundStyle(.secondary)
                        } else if certificate == nil {
                            Text("Thiếu chứng chỉ ký — hãy tạo chứng chỉ ở mục Chứng chỉ trước.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .padding(4)
                }
            }

            // Tiến độ từng bước bằng chữ — không phần trăm giả.
            if isRunning, !currentStep.isEmpty {
                Section {
                    BorderBeamView {
                        Text(currentStep).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }

            if let errorMessage {
                Section {
                    BorderBeamView {
                        Text(errorMessage).foregroundStyle(.red).font(.footnote)
                    }
                }
            }

            if let installedApp {
                Section("Kết quả") {
                    BorderBeamView {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Đã cài xong: \(installedApp.name) (\(installedApp.version)).")
                            if let expiry = installedApp.expirationDate {
                                Text("Hết hạn: \(expiry, style: .date).")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            Text("App đã có trên máy và mở được.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding(4)
                    }
                }
            }
        }
        .navigationTitle("Ký & Cài IPA")
        .fileImporter(isPresented: $showPicker, allowedContentTypes: [UTType(filenameExtension: "ipa")].compactMap { $0 }) { result in
            switch result {
            case .success(let url):
                ipaURL = url
                installedApp = nil
                errorMessage = nil
                readIPAInfo(at: url)
            case .failure(let error):
                errorMessage = "Không chọn được tệp IPA: \(error.localizedDescription)"
            }
        }
    }

    private func readIPAInfo(at url: URL) {
        guard let signing = NVDSideSignSigningAdapter.makeIfAvailable() else {
            // Chưa nối SideSign: chỉ hiện tên file, chưa đọc được bundle/version.
            ipaInfo = nil
            return
        }
        do {
            ipaInfo = try signing.readIPAInfo(at: url)
        } catch let error as NVDSigningError {
            errorMessage = error.userMessage
        } catch {
            errorMessage = "Không đọc được IPA: \(error.localizedDescription)"
        }
    }

    private func signAndInstall() {
        guard let ipaURL, let account, let certificate else { return }
        errorMessage = nil
        installedApp = nil
        isRunning = true
        let useCase = NVDInstallUseCase(
            signing: NVDSideSignSigningAdapter.makeIfAvailable(),
            installGateway: NVDMinimuxerInstallAdapter.makeIfAvailable(),
            remainingAppIDs: { remainingAppIDs ?? 0 },
            knownBundleIdentifiers: { knownBundleIdentifiers })
        Task {
            do {
                let app = try await useCase.signAndInstall(
                    ipaURL: ipaURL, certificate: certificate, account: account,
                    teamID: teamID, udid: udid,
                    onStep: { _, label in currentStep = label })
                let remaining = useCase.remainingAppIDsAfterInstall(
                    current: remainingAppIDs ?? 0, bundleIdentifier: app.bundleIdentifier)
                installedApp = app
                isRunning = false
                onInstalled(app, remaining)
            } catch let error as NVDInstallError {
                isRunning = false
                currentStep = ""
                errorMessage = error.userMessage
                NVDDiagnosticsLog.shared.log(.sign, "Ký & Cài thất bại: \(error.userMessage)")
            } catch {
                isRunning = false
                currentStep = ""
                errorMessage = "Ký & Cài thất bại: \(error.localizedDescription)"
            }
        }
    }
}
