//
//  NVDCertificatesView.swift
//  NVD Sideload
//
//  NVD Sideload 1.2 build 7: mục "Chứng chỉ" trong tab Quản lý — liệt
//  kê chứng chỉ iOS Development của Apple ID đang đăng nhập, cho thu
//  hồi cái thừa và tạo mới khi còn slot. Lý do (9/12, máy test iOS 16):
//  cert "iloader" do iLoader tạo trên PC (khoá riêng không có trên máy)
//  là cert duy nhất; hộp thu hồi lúc đăng nhập chỉ hiện đúng cert đang
//  chạy app (nút Revoke mờ), bấm Hủy rồi tạo mới thì Apple báo
//  "Maximum number of certificates reached", bấm Bỏ qua thì đăng nhập
//  xong nhưng tài khoản báo "Thiếu chứng chỉ ký" mà không có chỗ nào
//  xử lý. Dùng lại API cổng có sẵn (DeveloperPortalProxy +
//  CertificateManager + ALTProvisioningProfile), KHÔNG đụng Dependencies/.
//  Giới hạn thật (ghi để khỏi quên): SideSign không có API liệt kê yêu
//  cầu chứng chỉ đang chờ xử lý (fetchCertificates bỏ các mục không có
//  nội dung cert) nên màn này không hiện được pending request — khi tạo
//  mới mà Apple báo chạm giới hạn thì hiện gợi ý thu hồi trước.
//

import SideSign
import SwiftUI

@MainActor
final class NVDCertificatesModel: ObservableObject
{
    @Published private(set) var isLoading = false
    @Published private(set) var isSignedIn = false
    @Published private(set) var teamName = ""
    @Published private(set) var appleID = ""
    @Published private(set) var certificates: [ALTX509Certificate] = []
    @Published private(set) var activeSerial: String?
    @Published private(set) var protectedSerials: Set<String> = []
    @Published private(set) var isCreating = false
    @Published private(set) var revokingSerial: String?
    @Published var errorMessage: String?
    @Published var infoMessage: String?

    private var team: ALTTeam?

    var hasActiveCertificate: Bool { activeSerial != nil }

    func load() async
    {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        guard AuthManager.shared.isAuthenticated else
        {
            isSignedIn = false
            return
        }

        do
        {
            let team = try await AuthManager.shared.getAuthenticatedTeam()
            self.team = team
            teamName = team.name
            appleID = AuthManager.shared.currentAppleID ?? ""
            isSignedIn = true
            refreshActiveSerial()
            protectedSerials = Self.protectedSerialNumbers()
            let all = try await DeveloperPortalProxy.shared.fetchCertificates(team: team)
            // Chi chung chi iOS Development — cung dinh nghia voi hop
            // thu hoi luc dang nhap (CertificateProvisioningFlow),
            // them "apple development" (ten moi cua Apple) va loai
            // certificateType.
            certificates = all.filter { cert in
                let nameLower = cert.name.lowercased()
                let typeUpper = (cert.certificateType ?? "").uppercased()
                return nameLower.contains("ios development")
                    || nameLower.contains("iphone developer")
                    || nameLower.contains("apple development")
                    || typeUpper.contains("DEVELOPMENT")
            }.sorted { $0.expiryDate > $1.expiryDate }
        }
        catch
        {
            errorMessage = String(format: NSLocalizedString("Could not load certificates: %@", comment: ""), error.localizedDescription)
        }
    }

    func hasPrivateKey(for cert: ALTX509Certificate) -> Bool
    {
        CertificateManager.shared.getSignableCertificate(for: cert.serialNumber) != nil
    }

    func isProtected(_ cert: ALTX509Certificate) -> Bool
    {
        protectedSerials.contains(Self.normalizedSerial(cert.serialNumber))
    }

    func isActive(_ cert: ALTX509Certificate) -> Bool
    {
        guard let activeSerial else { return false }
        return Self.normalizedSerial(activeSerial) == Self.normalizedSerial(cert.serialNumber)
    }

    func isExpired(_ cert: ALTX509Certificate) -> Bool
    {
        cert.expiryDate != .distantPast && cert.expiryDate < Date()
    }

    func revoke(_ cert: ALTX509Certificate) async
    {
        guard let team, !isProtected(cert) else { return }
        revokingSerial = cert.serialNumber
        defer { revokingSerial = nil }

        do
        {
            let ok = try await DeveloperPortalProxy.shared.revokeCertificate(cert, team: team)
            guard ok else
            {
                errorMessage = NSLocalizedString("Failed to revoke certificate.", comment: "")
                return
            }
            // Xoa ban sao trong may (neu trung cert dang hoat dong thi
            // ham nay tu xoa luon active) roi moi tai lai danh sach.
            CertificateManager.shared.deleteCertificate(serialNumber: cert.serialNumber)
            certificates.removeAll { $0.serialNumber == cert.serialNumber }
            if let activeSerial, Self.normalizedSerial(activeSerial) == Self.normalizedSerial(cert.serialNumber)
            {
                self.activeSerial = nil
            }
            infoMessage = NSLocalizedString("Certificate revoked.", comment: "")
        }
        catch
        {
            errorMessage = String(format: NSLocalizedString("Could not revoke the certificate: %@", comment: ""), error.localizedDescription)
        }
    }

    func create() async
    {
        guard let team, !isCreating else { return }
        isCreating = true
        defer { isCreating = false }

        do
        {
            // Ten may giong het CertificateProvisioningFlow.requestCertificate.
            let deviceName = UIDevice.current.name
            let accountName = team.account?.firstName ?? team.name
            let machineName = "NVD Sideload - \(accountName)'s \(deviceName)"
            let newCert = try await DeveloperPortalProxy.shared.createCertificate(machineName: machineName, team: team)

            // NVD 1.2 build 1: tai khoan mac dinh dung slot global, tai
            // khoan phu dung slot rieng — giong CertificateProvisioningFlow.
            // Cert moi co khoá riêng tạo trên máy này nên đặt làm cert ký
            // đang hoạt động luôn, để dòng "Thiếu chứng chỉ ký" mất đi.
            if isDefaultTeam(team)
            {
                try CertificateManager.shared.setActiveCertificate(newCert)
            }
            else if let accountID = AuthManager.shared.accountID(forTeamIdentifier: team.identifier)
            {
                try CertificateManager.shared.storeCertificate(newCert, forAccountID: accountID)
            }
            else
            {
                try CertificateManager.shared.setActiveCertificate(newCert)
            }
            refreshActiveSerial()
            infoMessage = NSLocalizedString("Certificate created. It is now the active signing certificate.", comment: "")
        }
        catch
        {
            if let portalError = error as? DeveloperPortalError,
               case .tooManyCertificates = portalError
            {
                // Apple bao cham gioi han — thuong do cert cu chua thu hoi
                // hoac mot yeu cau dang cho xu ly chiem slot (SideSign
                // khong co API liet ke pending request nen chi goi y).
                errorMessage = NSLocalizedString("Maximum number of certificates reached. A pending certificate request may be using the remaining slot — revoke an unused certificate first, then create a new one.", comment: "")
            }
            else
            {
                errorMessage = String(format: NSLocalizedString("Could not create a certificate: %@", comment: ""), error.localizedDescription)
            }
        }

        // Tai lai danh sach du tao co thanh cong hay khong (cert moi
        // van co tren portal ngay ca khi luu local loi).
        await load()
    }

    private func refreshActiveSerial()
    {
        if let active = CertificateManager.shared.activeCertificate
        {
            activeSerial = active.serialNumber
        }
        else if let loaded = try? CertificateManager.shared.loadActiveCertificate()
        {
            activeSerial = loaded.serialNumber
        }
        else
        {
            activeSerial = nil
        }
    }

    private func isDefaultTeam(_ team: ALTTeam) -> Bool
    {
        guard let accountID = AuthManager.shared.accountID(forTeamIdentifier: team.identifier),
              let defaultAccountID = AccountManager.shared.defaultAccount()?.identifier
        else { return true }
        return accountID == defaultAccountID
    }

    /// Serial của các chứng chỉ không được phép thu hồi — chứng chỉ mà
    /// chính app này đang chạy bằng nó (đọc từ embedded.mobileprovision,
    /// giống SignInFlowHandler.installCertificateSerialNumbers) + serial
    /// ALTCertificateID trong Info.plist nếu có. Thu hồi cert này thì
    /// app không mở lại được. Đọc profile lỗi thì trả về tập rỗng — màn
    /// vẫn cho thu hồi tay như thường, chỉ mất lớp bảo vệ này.
    private static func protectedSerialNumbers() -> Set<String>
    {
        var serials = Set<String>()
        if let profile = try? ALTProvisioningProfile(url: Bundle.main.bundleURL.appendingPathComponent("embedded.mobileprovision"))
        {
            for cert in profile.certificates
            {
                serials.insert(normalizedSerial(cert.serialNumber))
            }
        }
        if let bundleCertSerial = Bundle.main.object(forInfoDictionaryKey: Bundle.Info.certificateID) as? String,
           !bundleCertSerial.isEmpty
        {
            serials.insert(normalizedSerial(bundleCertSerial))
        }
        return serials
    }

    private static func normalizedSerial(_ serial: String) -> String
    {
        let trimmed = serial.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let stripped = String(trimmed.drop(while: { $0 == "0" }))
        return stripped.isEmpty ? "0" : stripped
    }
}

struct NVDCertificatesView: View
{
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = NVDCertificatesModel()
    @State private var certToRevoke: ALTX509Certificate?
    @State private var showRevokeConfirmation = false
    // NVD 1.2 build 23: xuat .p12 ngay tren the cert dang dung.
    @State private var certToExport: ALTX509Certificate?
    @State private var showExportPasswordPrompt = false
    @State private var exportPasswordInput = ""
    @State private var shareURL: URL?

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    var body: some View
    {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if model.isLoading && model.certificates.isEmpty
                    {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                        .padding(.vertical, 8)
                    }
                    else if !model.isSignedIn
                    {
                        Text(NSLocalizedString("Not signed in with an Apple ID", comment: ""))
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        fullWidthButton(title: NSLocalizedString("Account & Settings", comment: "")) {
                            dismiss()
                            NotificationCenter.default.post(name: .nvdManageShowSettings, object: nil)
                        }
                    }
                    else
                    {
                        statusCard
                        actionButtons
                        certList
                        Text(NSLocalizedString("Certificates registered on your Apple Developer team. Revoking invalidates the certificate on Apple's portal.", comment: ""))
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                }
                .padding(16)
            }
            .background(Color.nvdDoomBackground)
            .navigationTitle(NSLocalizedString("Certificates", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SwiftUI.Button(NSLocalizedString("Close", comment: "")) { dismiss() }
                }
            }
            .task { await model.load() }
            // NVD Sideload 1.2 build 7: 1 alert duy nhat cho ca bao loi
            // va bao thanh cong (SwiftUI chi hien duoc 1 alert/luc) —
            // alert xac nhan thu hoi gan rieng o danh sach ben duoi.
            .alert(
                model.errorMessage != nil ? NSLocalizedString("Error", comment: "") : NSLocalizedString("Certificates", comment: ""),
                isPresented: Binding(
                    get: { model.errorMessage != nil || model.infoMessage != nil },
                    set: { if !$0 { model.errorMessage = nil; model.infoMessage = nil } }
                )
            ) {
                SwiftUI.Button(NSLocalizedString("OK", comment: ""), role: .cancel) { }
            } message: {
                Text(model.errorMessage ?? model.infoMessage ?? "")
            }
            // NVD 1.2 build 23: hop nhap mat khau bat buoc truoc khi
            // xuat .p12 (quy tac build 22), xong mo Share Sheet de
            // luu vao Files roi nap sang LiveContainer.
            .alert(
                NSLocalizedString("Export Certificate Password", comment: ""),
                isPresented: $showExportPasswordPrompt,
                presenting: certToExport
            ) { cert in
                SecureField("Password", text: $exportPasswordInput)
                SwiftUI.Button(NSLocalizedString("Export", comment: "")) {
                    if let signable = CertificateManager.shared.getSignableCertificate(for: cert.serialNumber)
                    {
                        CertificateExporter.shareP12(signable, password: exportPasswordInput, onShare: { shareURL = $0 }) { model.errorMessage = $0 }
                    }
                    else
                    {
                        model.errorMessage = NSLocalizedString("Không xuất được chứng chỉ này: không có khóa riêng trên máy này.", comment: "")
                    }
                }
                .disabled(exportPasswordInput.isEmpty)
                SwiftUI.Button(NSLocalizedString("Cancel", comment: ""), role: .cancel) { }
            } message: { _ in
                Text(NSLocalizedString("Set a password to encrypt the exported .p12 certificate file.", comment: ""))
            }
            .sheet(isPresented: Binding<Bool>(
                get: { shareURL != nil },
                set: { if !$0 { shareURL = nil } }
            )) {
                if let url = shareURL
                {
                    ActivityViewController(activityItems: [url])
                }
            }
        }
    }

    private var statusCard: some View
    {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(model.teamName) • \(model.appleID)")
                .font(.headline)
            HStack(spacing: 8) {
                Circle()
                    .fill(model.hasActiveCertificate ? Color.green : Color.orange)
                    .frame(width: 10, height: 10)
                Text(model.hasActiveCertificate
                     ? NSLocalizedString("Active Signing Certificate", comment: "")
                     : NSLocalizedString("Thiếu chứng chỉ ký", comment: ""))
                    .font(.subheadline)
            }
        }
        .padding(16)
        .background(Color.nvdDoomCard)
        .cornerRadius(16)
        .nvdBeamBorder(shape: .rounded(16), style: .small)
    }

    private var actionButtons: some View
    {
        VStack(spacing: 12) {
            fullWidthButton(title: NSLocalizedString("Create Certificate", comment: "")) {
                Task { await model.create() }
            }
            .disabled(model.isCreating || model.isLoading)
            fullWidthButton(title: NSLocalizedString("Reload", comment: "")) {
                Task { await model.load() }
            }
            .disabled(model.isLoading || model.isCreating)
        }
    }

    private var certList: some View
    {
        VStack(alignment: .leading, spacing: 12) {
            if model.certificates.isEmpty && !model.isLoading
            {
                Text(NSLocalizedString("No certificates found on Developer Portal.", comment: ""))
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
            ForEach(model.certificates, id: \.serialNumber) { cert in
                certCard(cert)
            }
        }
        .alert(NSLocalizedString("Revoke Certificate?", comment: ""), isPresented: $showRevokeConfirmation, presenting: certToRevoke) { cert in
            SwiftUI.Button(NSLocalizedString("Revoke", comment: ""), role: .destructive) {
                Task { await model.revoke(cert) }
            }
            SwiftUI.Button(NSLocalizedString("Cancel", comment: ""), role: .cancel) { }
        } message: { cert in
            Text(String(format: NSLocalizedString("Revoking '%@' will invalidate it on Apple's portal. Apps signed with it can no longer be refreshed.", comment: ""), cert.machineName ?? cert.name))
        }
    }

    private func certCard(_ cert: ALTX509Certificate) -> some View
    {
        let isProtected = model.isProtected(cert)
        let hasKey = model.hasPrivateKey(for: cert)
        let isRevoking = model.revokingSerial == cert.serialNumber
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(cert.machineName ?? cert.name)
                        .font(.headline)
                    Text(String(format: NSLocalizedString("Expires: %@", comment: ""), Self.formattedExpiry(cert.expiryDate)))
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                Spacer()
                if model.isExpired(cert)
                {
                    badge(NSLocalizedString("Expired", comment: ""), color: .red)
                }
                else if model.isActive(cert)
                {
                    badge(NSLocalizedString("Active", comment: ""), color: .green)
                }
            }
            Text("Serial: \(cert.serialNumber)")
                .font(.system(.caption, design: .monospaced))
                .foregroundColor(.secondary)
            HStack(spacing: 6) {
                if isProtected
                {
                    badge(NSLocalizedString("In use by this app", comment: ""), color: .orange)
                }
                if hasKey
                {
                    badge(NSLocalizedString("Can be used to sign", comment: ""), color: .green)
                }
                else
                {
                    badge(NSLocalizedString("No private key on this device", comment: ""), color: .gray)
                }
            }
            // NVD 1.2 build 23: nut xuat .p12 thay duoc ngay tren the
            // cert dang dung, dat canh nut Thu hoi. Man nang cao
            // (CertificatesView) KHONG toi duoc tu giao dien rut gon:
            // SettingsViewController.isSectionHidden an het nhom Cai
            // dat nang cao (build 1.0 build 4) nen nut xuat cua
            // build 22 trong menu nhan giu cua no nam tren man chet,
            // khong ai mo duoc. Dung lai
            // CertificateExporter.shareP12 cua build 22.
            if !hasKey
            {
                // Cert khong co khoa rieng tren may (vd tao tren PC)
                // thi khong xuat duoc .p12 — hien chu ro thay vi nut
                // bam im lang.
                Text(NSLocalizedString("Không xuất được vì thiếu khóa riêng trên máy", comment: ""))
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
            HStack(spacing: 12) {
                if hasKey
                {
                    SwiftUI.Button(action: {
                        certToExport = cert
                        exportPasswordInput = ""
                        showExportPasswordPrompt = true
                    }) {
                        HStack(spacing: 8) {
                            Image(systemName: "square.and.arrow.up")
                            Text(NSLocalizedString("Export Certificate (.p12)", comment: ""))
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .nvdGlass(tint: Color.nvdDoomAccent.opacity(0.15), shape: Capsule())
                        .nvdBeamBorder(shape: .capsule, style: .small)
                    }
                    .buttonStyle(.plain)
                    .disabled(model.isCreating || model.isLoading)
                }
                if !isProtected
                {
                    SwiftUI.Button(action: {
                        certToRevoke = cert
                        showRevokeConfirmation = true
                    }) {
                        HStack(spacing: 8) {
                            // NVD 1.2 build 10 (muc 7): song Siri thay
                            // vong xoay ben trong nut.
                            if isRevoking { NVDButtonSiriWave().frame(width: 64, height: 20) }
                            Text(NSLocalizedString("Revoke", comment: ""))
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .nvdGlass(tint: Color.red.opacity(0.12), shape: Capsule())
                        .nvdBeamBorder(shape: .capsule, style: .small)
                    }
                    .buttonStyle(.plain)
                    .disabled(isRevoking || model.isCreating || model.isLoading)
                }
            }
        }
        .padding(16)
        .background(Color.nvdDoomCard)
        .cornerRadius(16)
        .nvdBeamBorder(shape: .rounded(16), style: .small)
    }

    private func badge(_ text: String, color: Color) -> some View
    {
        Text(text)
            .font(.caption2)
            .fontWeight(.medium)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.12))
            .foregroundColor(color)
            .cornerRadius(6)
    }

    private func fullWidthButton(title: String, action: @escaping () -> Void) -> some View
    {
        SwiftUI.Button(action: action) {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .nvdGlass(tint: Color.nvdDoomAccent.opacity(0.15), shape: Capsule())
                .nvdBeamBorder(shape: .capsule, style: .small)
        }
        .buttonStyle(.plain)
    }

    private static func formattedExpiry(_ date: Date) -> String
    {
        date == .distantPast ? NSLocalizedString("Unknown", comment: "") : dateFormatter.string(from: date)
    }
}
