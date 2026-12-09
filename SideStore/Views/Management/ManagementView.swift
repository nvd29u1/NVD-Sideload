//
//  ManagementView.swift
//  SideStore (NVD)
//
//  NVD Sideload 1.0 build 2: tab "Quan ly" dang control-center —
//  KHONG con List/Section kieu SideStore. Cau truc moi (build 10:
//  dong Tai khoan len dau, anh chot 20:54 7/12):
//  (1) Dong "Tai khoan" (mo man Cai dat cu); (2) The trang thai tong
//  (hero card): VPN + lan gia han gan nhat + ket qua + lan gia han
//  toi, nhin mot cai biet ngay may co san sang khong; (3) Nhom
//  "Ket noi VPN": cong tac lon co icon + mo ta, nut bat VPN toan
//  chieu rong; (4) Nhom "Gia han tu dong": cong tac lon theo nhom;
//  (5) Ghi chu. Chi doi bo cuc + theme Doom,
//  KHONG cham logic ky/cai/gia han/Anisette — chi doc UserDefaults va
//  hien thi trang thai, giong het build 1.
//

import CoreData
import Minimuxer
import SwiftUI

struct ManagementView: View
{
    @State private var useLocalVPN: Bool = UserDefaults.standard.useLocalVPN
    @State private var vpnOnlyDuringRefresh: Bool = UserDefaults.standard.nvdVPNOnlyDuringRefresh
    @State private var isCellularRefreshEnabled: Bool = UserDefaults.standard.isCellularRefreshEnabled
    @State private var isVPNConnected = false
    // NVD Sideload 1.0 build 11: trang thai "da cai LocalDevVPN" phai
    // la @State, cap nhat lai moi lan checkVPNStatus() chay (onAppear,
    // quay lai foreground, sau khi bam nut VPN) — truoc day la computed
    // var chi doc luc body render nen nut "Tai..." cu hien mai du may
    // da tai roi, den khi co @State khac doi moi render lai.
    @State private var isVPNInstalledState: Bool = UIApplication.shared.canOpenURL(URL(string: "localdevvpn://")!)
    // NVD Sideload 1.0 build 5: man huong dan tu dong hoa Phim tat 23:00.
    @State private var showingShortcutGuide = false
    // NVD Sideload 1.0 build 5 (bo sung): nut "Kiem tra ket noi" tach
    // rieng — build 4 an man Cau hinh ket noi, anh dan dua lai nut
    // nay ra cho de thay. Dat o nhom Ket noi VPN (tab Quan ly).
    @State private var isCheckingConnection = false
    @State private var connectionCheckMessage: String?
    @State private var showingConnectionCheckResult = false
    // NVD Sideload 1.0 build 7: hang "Nhap tep ghep noi" — build 4 an
    // hang "Quan ly tep ghep noi" khoi Cai dat, gio khong con cho nao
    // trong app de nhap file ghep noi; may cai bang cert doanh nghiep
    // hoac trong LiveContainer khong lay duoc UDID qua MGCopyAnswer /
    // tunnel nen can nhap file tay. Dat ngay duoi nut Kiem tra ket noi.
    @State private var showingPairingPicker = false
    @State private var pairingImportMessage: String?
    @State private var showingPairingImportResult = false
    @State private var pairingStatusText: String = NSLocalizedString("No pairing file yet — tap to choose a .plist file from your computer.", comment: "")
    // NVD Sideload 1.0 build 15: hang "Ghep doi tren may nay" (chi iOS 27+)
    // — tu ghep doi qua Cai dat, khong can may tinh. iOS 26 tro xuong
    // van chi co "Nhap tep ghep noi" nhu cu.
    @State private var showingSelfPair = false
    // NVD Sideload 1.0 build 9: gop Cai dat vao tab Quan ly — hang
    // "Tai khoan & Cai dat" mo man Cai dat cu (day len stack tab Quan ly).
    @State private var accountSummaryText: String = NSLocalizedString("Not signed in with an Apple ID", comment: "")
    // NVD Sideload 1.2 build 7: muc "Chung chi" — quan ly chung chi ky
    // cua Apple ID dang dang nhap (liet ke, thu hoi, tao moi). Mo man
    // NVDCertificatesView. Tom tat chi doc cert dang hoat dong trong
    // Keychain tai cho (khong goi portal) de tab khong cham khi mo.
    @State private var showingCertificates = false
    @State private var certificatesSummaryText: String = NSLocalizedString("Manage the signing certificates of your Apple ID.", comment: "")
    // NVD Sideload 1.0 build 9: hang dia chi VPN loopback (chi hien thi).
    @State private var loopbackAddressText: String = AppConstants.Connection.defaultRemoteServerIP

    private let vpnSchemeURL = URL(string: "localdevvpn://")!
    private let vpnConnectURL = URL(string: "localdevvpn://enable?scheme=nvdsideload")!
    private let vpnDisableURL = URL(string: "localdevvpn://disable?scheme=nvdsideload")!
    private let appStoreURL = URL(string: "https://apps.apple.com/app/localdevvpn/id6755608044")!

    // NVD Sideload 1.0 build 15: ghep doi tren may chi co tu iOS 27.
    // Kiem tra runtime qua majorVersion thay vi #available de khong
    // phu thuoc SDK cua may build.
    private var isSelfPairingAvailable: Bool
    {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27
    }


    var body: some View
    {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // (1) NVD Sideload 1.0 build 10: dong Tai khoan len dau tab Quan ly
                // (anh chot 20:54 7/12) — truoc the trang thai VPN; chi doi
                // thu tu hien thi, khong doi noi dung/chuc nang. Goc build 9:
                // gop Cai dat vao tab Quan ly —
                // hang mo man Cai dat cu (the ho so, dang nhap, gia han,
                // Anisette). Chi mo man cu, khong viet lai.
                dashboardGroup(title: NSLocalizedString("Account", comment: ""), icon: "person.crop.circle") {
                    SwiftUI.Button(action: {
                        NotificationCenter.default.post(name: .nvdManageShowSettings, object: nil)
                    }) {
                        HStack(spacing: 12) {
                            if let appIcon = UIImage.nvdAppIcon()
                            {
                                Image(uiImage: appIcon)
                                    .resizable()
                                    .frame(width: 40, height: 40)
                                    .cornerRadius(10)
                            }
                            else
                            {
                                Image(systemName: "person.crop.circle")
                                    .foregroundColor(Color.nvdDoomAccent)
                                    .font(.title)
                                    .frame(width: 40, height: 40)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(NSLocalizedString("Account & Settings", comment: ""))
                                    .font(.headline)
                                Text(accountSummaryText)
                                    .font(.footnote)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .foregroundColor(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }

                // (1b) NVD Sideload 1.2 build 7: muc "Chung chi" — ngay
                // sau the Tai khoan. Chi mo man quan ly chung chi, khong
                // goi portal khi mo tab (danh sach tai trong man).
                dashboardGroup(title: NSLocalizedString("Certificates", comment: ""), icon: "key.fill") {
                    SwiftUI.Button(action: { showingCertificates = true }) {
                        HStack(spacing: 12) {
                            Image(systemName: "key.fill")
                                .foregroundColor(Color.nvdDoomAccent)
                                .font(.title3)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(NSLocalizedString("Manage Certificates", comment: ""))
                                    .font(.headline)
                                Text(certificatesSummaryText)
                                    .font(.footnote)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .foregroundColor(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }

                // (2) The trang thai tong — hero card.
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(isVPNConnected ? Color.green : Color.red)
                            .frame(width: 14, height: 14)
                        Text(isVPNConnected ? NSLocalizedString("VPN Connected", comment: "") : NSLocalizedString("VPN Not Connected", comment: ""))
                            .font(.headline)
                        Spacer()
                        Image(systemName: isVPNConnected ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                            .foregroundColor(Color.nvdDoomAccent)
                            .font(.title3)
                    }
                }
                .padding(16)
                .background(Color.nvdDoomCard)
                .cornerRadius(16)
                .nvdBeamBorder(shape: .rounded(16), style: .small)

                // (3) Nhom Ket noi VPN — cong tac lon.
                dashboardGroup(title: NSLocalizedString("LocalDevVPN", comment: ""), icon: "network") {
                    bigToggle(
                        icon: "power",
                        title: NSLocalizedString("Auto-enable LocalDevVPN", comment: ""),
                        subtitle: NSLocalizedString("NVD Sideload connects to the device through a local loopback VPN. When this is off, the app uses a remote server instead.", comment: ""),
                        isOn: Binding(
                            get: { useLocalVPN },
                            set: { newValue in
                                useLocalVPN = newValue
                                UserDefaults.standard.useLocalVPN = newValue
                            }
                        )
                    )
                    Divider()
                    bigToggle(
                        icon: "timer",
                        title: NSLocalizedString("Only enable VPN during refresh", comment: ""),
                        subtitle: NSLocalizedString("When \"Only enable VPN during refresh\" is on, the VPN is switched on for the refresh and off again afterwards. It only applies when the connection mode is LocalDevVPN (not EMProxy/WireGuard, not a remote server).", comment: ""),
                        isOn: Binding(
                            get: { vpnOnlyDuringRefresh },
                            set: { newValue in
                                vpnOnlyDuringRefresh = newValue
                                UserDefaults.standard.nvdVPNOnlyDuringRefresh = newValue
                            }
                        )
                    )
                    // NVD Sideload 1.0 build 9: hang dia chi VPN loopback
                    // (chi hien thi; hoc ∞Sideload) — dia chi override
                    // neu co, khong thi mac dinh 10.7.0.1.
                    Divider()
                    statusRow(
                        title: NSLocalizedString("VPN loopback address", comment: ""),
                        value: loopbackAddressText,
                        valueColor: .secondary
                    )
                    Divider()
                    if isVPNInstalledState
                    {
                        // NVD Sideload 1.0 build 11: nut theo dung trang
                        // thai that (isVPNConnected) — dang bat thi hien
                        // "Tat LocalDevVPN" (mo URL disable), dang tat
                        // thi hien "Bat LocalDevVPN" (mo URL enable).
                        // Truoc day chi co nhan "Bat", khong co nhanh
                        // "Tat" nen nut khong bao gio doi theo VPN.
                        SwiftUI.Button(action: {
                            if isVPNConnected {
                                UIApplication.shared.open(vpnDisableURL)
                            } else {
                                UIApplication.shared.open(vpnConnectURL)
                            }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { checkVPNStatus() }
                        }) {
                            Text(isVPNConnected ? NSLocalizedString("Disable LocalDevVPN", comment: "") : NSLocalizedString("Enable LocalDevVPN", comment: ""))
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .nvdGlass(tint: Color.nvdDoomAccent.opacity(0.15), shape: Capsule())
                                .nvdBeamBorder(shape: .capsule, style: .small)
                        }
                        .buttonStyle(.plain)
                    }
                    else
                    {
                        SwiftUI.Button(action: {
                            UIApplication.shared.open(appStoreURL)
                        }) {
                            Text(NSLocalizedString("Get LocalDevVPN on App Store", comment: ""))
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .nvdGlass(tint: Color.nvdDoomAccent.opacity(0.15), shape: Capsule())
                                .nvdBeamBorder(shape: .capsule, style: .small)
                        }
                        .buttonStyle(.plain)
                    }
                    // NVD Sideload 1.0 build 5 (bo sung): nut "Kiem
                    // tra ket noi" tach rieng — chay fetchUDID nhu
                    // man Cau hinh ket noi cu, bao UDID + trang thai.
                    Divider()
                    SwiftUI.Button(action: {
                        Task { await runConnectionCheck() }
                    }) {
                        HStack(spacing: 8) {
                            if isCheckingConnection
                            {
                                ProgressView()
                            }
                            else
                            {
                                Image(systemName: "antenna.radiowaves.left.and.right")
                            }
                            Text(isCheckingConnection ? NSLocalizedString("Checking Connection…", comment: "") : NSLocalizedString("Check Connection", comment: ""))
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .nvdGlass(tint: Color.nvdDoomAccent.opacity(0.15), shape: Capsule())
                        .nvdBeamBorder(shape: .capsule, style: .small)
                    }
                    .buttonStyle(.plain)
                    .disabled(isCheckingConnection)
                    // NVD Sideload 1.0 build 7: hang "Nhap tep ghep
                    // noi" — 1 hang duy nhat, khong khoi phuc ca
                    // man Cau hinh ket noi / nhom Cai dat nang cao.
                    // NVD Sideload 1.0 build 15 (bo sung 21:49 8/12,
                    // anh chot): tren iOS 27 hang nay AN DI — tu ghep
                    // doi thay the han nhap file; chi iOS 26 tro xuong
                    // moi thay hang nay.
                    if !isSelfPairingAvailable
                    {
                        Divider()
                        SwiftUI.Button(action: { showingPairingPicker = true }) {
                            HStack(spacing: 12) {
                                Image(systemName: "link")
                                    .foregroundColor(Color.nvdDoomAccent)
                                    .font(.title3)
                                    .frame(width: 28)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(NSLocalizedString("Import Pairing File", comment: ""))
                                        .font(.headline)
                                    Text(pairingStatusText)
                                        .font(.footnote)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundColor(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    // NVD Sideload 1.0 build 15: hang "Ghep doi tren may
                    // nay" — chi iOS 27+ (isSelfPairingAvailable kiem tra
                    // runtime). Tren iOS 27 hang nay THAY THE han hang
                    // "Nhap tep ghep noi" (anh chot 21:49 8/12); iOS 26
                    // tro xuong khong thay hang nay, chi co "Nhap tep
                    // ghep noi" nhu cu. Mo man NVDSelfPairView.
                    if isSelfPairingAvailable
                    {
                        Divider()
                        SwiftUI.Button(action: { showingSelfPair = true }) {
                            HStack(spacing: 12) {
                                Image(systemName: "wifi")
                                    .foregroundColor(Color.nvdDoomAccent)
                                    .font(.title3)
                                    .frame(width: 28)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(NSLocalizedString("Pair on This iPhone", comment: ""))
                                        .font(.headline)
                                    Text(NSLocalizedString("iOS 27+: pair in Settings without a computer.", comment: ""))
                                        .font(.footnote)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundColor(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                // (4) Nhom Gia han tu dong — cong tac lon.
                dashboardGroup(title: NSLocalizedString("Automatic Refresh", comment: ""), icon: "arrow.triangle.2.circlepath") {
                    // NVD fix: bo hang "Gia han hang ngay" + stepper "Ky lai
                    // khi con duoi N ngay" (bo gia han nen / lich 23:00 va tu
                    // ky lai im lang theo nguong khi mo app).
                    bigToggle(
                        icon: "antenna.radiowaves.left.and.right",
                        title: NSLocalizedString("Allow refresh over cellular data", comment: ""),
                        subtitle: NSLocalizedString("Refresh uses Wi-Fi first; if Wi-Fi is off it refreshes over cellular data. Refresh only reinstalls provisioning profiles, so it uses very little cellular data. This switch also enables the cellular data dance, which needs two Shortcuts named TurnOffData and TurnOnData and does not work together with WireGuard EMP.", comment: ""),
                        isOn: Binding(
                            get: { isCellularRefreshEnabled },
                            set: { newValue in
                                isCellularRefreshEnabled = newValue
                                CellularRefreshManager.shared.setEnabled(newValue)
                            }
                        )
                    )
                    Divider()
                    // NVD Sideload 1.0 build 5: nut mo man huong dan
                    // tu dong hoa Phim tat 23:00 (bat VPN -> gia han
                    // -> tat VPN). iOS khong cho app bat VPN tu nen
                    // nen phai nho Phim tat.
                    SwiftUI.Button(action: { showingShortcutGuide = true }) {
                        HStack(spacing: 12) {
                            Image(systemName: "clock.badge.questionmark")
                                .foregroundColor(Color.nvdDoomAccent)
                                .font(.title3)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(NSLocalizedString("Automation Guide 23:00", comment: ""))
                                    .font(.headline)
                                Text(NSLocalizedString("Set up a Shortcuts automation to turn on the VPN at 23:00.", comment: ""))
                                    .font(.footnote)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .foregroundColor(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .sheet(isPresented: $showingShortcutGuide) {
                    NVDShortcutGuideView()
                }

                // NVD fix: bo ghi chu (5) ve tunnel VPN (nhac app cu).
            }
            .padding(16)
        }
        .background(Color.nvdDoomBackground)
        .navigationTitle(NSLocalizedString("Manage", comment: ""))
        .onAppear {
            checkVPNStatus()
            refreshPairingStatus()
            refreshAccountSummary()
            refreshLoopbackAddress()
            refreshCertificatesSummary()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            checkVPNStatus()
            // NVD fix: bo loadLastAttempt() (bo hien "lan gia han gan nhat").
            refreshPairingStatus()
            refreshAccountSummary()
            refreshLoopbackAddress()
            refreshCertificatesSummary()
        }
        // NVD Sideload 1.0 build 5 (bo sung): ket qua "Kiem tra ket noi".
        .alert(NSLocalizedString("Check Connection", comment: ""), isPresented: $showingConnectionCheckResult) {
            SwiftUI.Button(NSLocalizedString("OK", comment: ""), role: .cancel) { }
        } message: {
            Text(connectionCheckMessage ?? "")
        }
        // NVD Sideload 1.0 build 7: chon + nhap tep ghep noi
        // (DocumentPickerView co san, dung chung voi man Cau hinh
        // ket noi cu). File luu vao Documents rieng cua app qua
        // PairingFileManager — cho nay luon co san, khong phu thuoc
        // App Group, nen chay duoc ca khi cai bang cert doanh nghiep
        // hay trong LiveContainer.
        .sheet(isPresented: $showingPairingPicker) {
            DocumentPickerView(contentTypes: PairingFileManager.supportedContentTypes) { url in
                // NVD Sideload 1.0 build 8: dong sheet TRUOC khi hien
                // alert ket qua. Alert gan tren ManagementView nam
                // DUOI sheet nen khong hien duoc khi sheet con mo;
                // picker tu dismiss nhung binding SwiftUI van true
                // nen sheet ket lai, trong nhu nut Mo chet (build 7).
                // Ca truong hop Huy (url == nil) cung phai dong sheet.
                showingPairingPicker = false
                guard let url else { return }
                do {
                    try PairingFileManager.shared.importPairingFile(from: url)
                    refreshPairingStatus()
                    if let found = NVDDeviceUDIDResolver.localDeviceUDID(), found.source == .pairingFile {
                        pairingImportMessage = String(format: NSLocalizedString("Pairing file imported (UDID: %@). Open Manage → Account & Settings and tap “Retry” to register the device.", comment: ""), found.udid)
                    } else {
                        pairingImportMessage = NSLocalizedString("Pairing file imported, but the UDID could not be read from it. Try another file.", comment: "")
                    }
                } catch {
                    pairingImportMessage = String(format: NSLocalizedString("Could not import the pairing file: %@", comment: ""), error.localizedDescription)
                }
                showingPairingImportResult = true
            }
        }
        .alert(NSLocalizedString("Import Pairing File", comment: ""), isPresented: $showingPairingImportResult) {
            SwiftUI.Button(NSLocalizedString("OK", comment: ""), role: .cancel) { }
        } message: {
            Text(pairingImportMessage ?? "")
        }
        // NVD Sideload 1.0 build 15: man ghep doi tren may nay (iOS 27+).
        // Dong sheet goi refreshPairingStatus() de hang "Nhap tep ghep
        // noi" hien dung UDID tu tep ghep noi moi luu.
        .sheet(isPresented: $showingSelfPair) {
            NVDSelfPairView(onPaired: { refreshPairingStatus() })
        }
        // NVD Sideload 1.2 build 7: man quan ly chung chi. Dong sheet
        // thi tai lai tom tat (cert moi tao co the da lam mat dong
        // "Thieu chung chi ky").
        .sheet(isPresented: $showingCertificates, onDismiss: { refreshCertificatesSummary() }) {
            NVDCertificatesView()
        }
        .onAppear {
            // NVD 1.2 build 3 (muc 3): mo app luc chua ghep doi tren
            // iOS 27, hop de nghi tu ghep doi da mo san man nay khi
            // sang tab Quan ly.
            if AppBootManager.shared.pendingSelfPairRequest {
                AppBootManager.shared.pendingSelfPairRequest = false
                showingSelfPair = true
            }
        }
    }


    private func statusRow(title: String, value: String, valueColor: Color) -> some View
    {
        HStack(alignment: .top) {
            Text(title)
            Spacer()
            Text(value)
                .foregroundColor(valueColor)
                .multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
    }

    private func dashboardGroup<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View
    {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .foregroundColor(Color.nvdDoomAccent)
                Text(title)
                    .font(.headline)
            }
            content()
        }
        .padding(16)
        .background(Color.nvdDoomCard)
        .cornerRadius(16)
        .nvdBeamBorder(shape: .rounded(16), style: .small)
    }

    private func bigToggle(icon: String, title: String, subtitle: String, isOn: Binding<Bool>) -> some View
    {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .foregroundColor(Color.nvdDoomAccent)
                .font(.title3)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                Text(subtitle)
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
        }
    }

    // Giong het cach kiem tra o OnboardingView.LocalDevVPNStep — tai su dung, khong viet lai.
    private func checkVPNStatus()
    {
        // NVD Sideload 1.0 build 11: cap nhat ca trang thai "da cai
        // LocalDevVPN" (nut Tai/Bat/Tat doc @State nay — xem tren).
        isVPNInstalledState = UIApplication.shared.canOpenURL(vpnSchemeURL)
        let interfaces = Minimuxer.shared.network.activeInterfaces
        if interfaces.contains(where: { $0.name.lowercased().hasPrefix("utun") && $0.ip.hasPrefix("10.7.") })
        {
            isVPNConnected = true
            return
        }
        let targetIp = ConnectionConfig.shared.tunnelPeerIp ?? "10.7.0.1"
        isVPNConnected = !targetIp.isEmpty && Minimuxer.shared.core.testDeviceConnection(ifaddr: targetIp, timeout: 200)
    }


    // NVD Sideload 1.0 build 5 (bo sung): chay kiem tra ket noi giong
    // het ConnectionConfigView.runConnectionTest() — UDID-first
    // (MGCopyAnswer -> tep ghep noi -> ma Anisette), luu UDID that
    // vao Keychain, bao UDID + trang thai qua alert.
    private func runConnectionCheck() async
    {
        isCheckingConnection = true
        defer { isCheckingConnection = false }

        if let found = await NVDDeviceUDIDResolver.resolve(allowTunnel: true)
        {
            if found.isRealDeviceUDID
            {
                Keychain.shared.deviceUDID = found.udid
                connectionCheckMessage = String(format: NSLocalizedString("Connection successful — UDID: %@ (%@).", comment: ""), found.udid, found.source.displayName)
            }
            else
            {
                connectionCheckMessage = String(format: NSLocalizedString("Could not get the real UDID. Anisette ID: %@ — for reference only, not for device registration.", comment: ""), found.udid)
            }
        }
        else
        {
            connectionCheckMessage = NSLocalizedString("Could not connect to the device. Check that the VPN is on, the pairing file is imported, or the remote IP is correct.", comment: "")
        }
        showingConnectionCheckResult = true
    }

    // NVD Sideload 1.0 build 9: tom tat tai khoan cho hang "Tai khoan &
    // Cai dat" — ten team / Apple ID khi da dang nhap, khong thi bao
    // chua dang nhap (giong the ho so o man Cai dat cu).
    private func refreshAccountSummary()
    {
        Task {
            if let team = try? await AuthManager.shared.getAuthenticatedTeam(),
               AuthManager.shared.isAuthenticated,
               let appleID = AuthManager.shared.currentAppleID, !appleID.isEmpty
            {
                accountSummaryText = "\(team.name) • \(appleID)"
            }
            else
            {
                accountSummaryText = NSLocalizedString("Not signed in with an Apple ID", comment: "")
            }
        }
    }

    // NVD Sideload 1.2 build 7: tom tat chung chi cho hang "Chung chi" —
    // chi doc cert dang hoat dong trong Keychain tai cho (khong goi
    // portal), de tab Quan ly khong cham khi mo. Trang thai day du
    // (danh sach cert tren portal) nam trong man NVDCertificatesView.
    private func refreshCertificatesSummary()
    {
        guard AuthManager.shared.isAuthenticated else
        {
            certificatesSummaryText = NSLocalizedString("Not signed in with an Apple ID", comment: "")
            return
        }
        let hasActive = CertificateManager.shared.activeCertificate != nil
            || (try? CertificateManager.shared.loadActiveCertificate()) != nil
        certificatesSummaryText = hasActive
            ? NSLocalizedString("Active Signing Certificate", comment: "")
            : NSLocalizedString("Thiếu chứng chỉ ký", comment: "")
    }

    // NVD Sideload 1.0 build 9: dia chi VPN loopback hien thi — dia chi
    // override neu co, khong thi mac dinh 10.7.0.1.
    private func refreshLoopbackAddress()
    {
        let override = UserDefaults.standard.tunnelOverridePeerIp?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        loopbackAddressText = override.isEmpty ? AppConstants.Connection.defaultRemoteServerIP : override
    }

    // NVD Sideload 1.0 build 7: trang thai tep ghep noi — doc UDID
    // tai cho (khong cham tunnel) de biet file da nhap co dung khong.
    private func refreshPairingStatus()
    {
        if let found = NVDDeviceUDIDResolver.localDeviceUDID()
        {
            if found.source == .pairingFile
            {
                pairingStatusText = String(format: NSLocalizedString("Pairing file imported — UDID: %@", comment: ""), found.udid)
            }
            else
            {
                pairingStatusText = String(format: NSLocalizedString("Device UDID already available (%@) — no pairing file needed.", comment: ""), found.source.displayName)
            }
        }
        else
        {
            pairingStatusText = NSLocalizedString("No pairing file yet — tap to choose a .plist file from your computer.", comment: "")
        }
    }
}

// MARK: - NVD Sideload 1.0 build 5: man huong dan tu dong hoa Phim tat 23:00.
//
// iOS khong cho app bat VPN tu nen nen gio 23:00 phai nho app Phim tat:
// tu dong hoa chay 3 tac vu cua NVD Sideload theo thu tu — "Bat VPN"
// (mo LocalDevVPN len foreground qua URL scheme) -> "Gia han ngay"
// (gia han app) -> "Tat VPN" (tat LocalDevVPN de tiet kiem pin).
// File .shortcut cai 1 cham KHONG lam duoc (file .shortcut phai do Apple
// ky) — anh tao tu dong hoa theo cac buoc duoi day, chi mat 1 lan.
struct NVDShortcutGuideView: View
{
    @Environment(\.dismiss) private var dismiss

    var body: some View
    {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(NSLocalizedString("iOS does not let the app turn on the VPN from the background, so at 23:00 the Shortcuts app has to turn the VPN on first — then the app can refresh.", comment: ""))
                        .font(.subheadline)
                        .foregroundColor(.secondary)

                    Text(NSLocalizedString("Steps (do once):", comment: ""))
                        .font(.headline)
                    VStack(alignment: .leading, spacing: 10) {
                        stepRow(number: 1, text: NSLocalizedString("Open the Shortcuts app, go to the Automation tab, tap +.", comment: ""))
                        stepRow(number: 2, text: NSLocalizedString("Choose “Time of Day”, set 23:00, Daily, then Next.", comment: ""))
                        stepRow(number: 3, text: NSLocalizedString("Add an action: search “NVD Sideload”, choose “Bật VPN”.", comment: ""))
                        stepRow(number: 4, text: NSLocalizedString("Add an action: choose “Gia hạn ngay”.", comment: ""))
                        stepRow(number: 5, text: NSLocalizedString("Add an action: choose “Tắt VPN”.", comment: ""))
                        stepRow(number: 6, text: NSLocalizedString("Turn off “Ask Before Running”, then Done.", comment: ""))
                    }

                    Text(NSLocalizedString("Notes:", comment: ""))
                        .font(.headline)
                    VStack(alignment: .leading, spacing: 10) {
                        noteRow(text: NSLocalizedString("You need iOS 18 or later to see the “Bật VPN” and “Tắt VPN” actions (“Gia hạn ngay” is available from iOS 17). On iOS 16–17, replace steps 3 and 5 with the built-in “Open URLs” action: localdevvpn://enable?scheme=nvdsideload to turn on, localdevvpn://disable?scheme=nvdsideload to turn off.", comment: ""))
                        noteRow(text: NSLocalizedString("There is no one-tap shortcut file: a .shortcut file must be signed by Apple, so it cannot be made on this machine — follow the steps above, it only takes once.", comment: ""))
                        noteRow(text: NSLocalizedString("The app turns the VPN off after the refresh finishes; on a day with no network it postpones to the next day.", comment: ""))
                        noteRow(text: NSLocalizedString("If the refresh takes long (many apps), Shortcuts will open NVD Sideload to keep running — that is a Shortcuts limit, not a bug.", comment: ""))
                    }
                }
                .padding(16)
            }
            .background(Color.nvdDoomBackground)
            .navigationTitle(NSLocalizedString("Automation 23:00", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    SwiftUI.Button(NSLocalizedString("Done", comment: "")) { dismiss() }
                }
            }
        }
    }

    private func stepRow(number: Int, text: String) -> some View
    {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.headline)
                .foregroundColor(Color.nvdDoomOnAccent)
                .frame(width: 26, height: 26)
                .background(Color.nvdDoomAccent)
                .clipShape(Circle())
            Text(text)
                .font(.subheadline)
        }
    }

    private func noteRow(text: String) -> some View
    {
        HStack(alignment: .top, spacing: 8) {
            Text("•")
                .foregroundColor(Color.nvdDoomAccent)
            Text(text)
                .font(.footnote)
                .foregroundColor(.secondary)
        }
    }
}

// MARK: - NVD Sideload 1.0 build 15: ghep doi tren may nay (iOS 27+).
//
// iOS 27 cho phep may tu ghep doi voi mot app dong vai tro PairableHost:
// app quang ba _remotepairing-pairable-host._tcp qua Bonjour, nguoi dung
// cham "Ghep doi voi NVD Sideload" trong Cai dat › Quyen rieng tu & Bao
// mat › Che do nha phat trien roi nhap ma 6 so app hien. Toan bo bat tay
// SRP + luu tep ghep noi dung code pairing san co trong minimuxer
// (WirelessPairService → IdeviceGateway.startWirelessPair, FFI
// pairable_host_prepare / pairable_host_accept_fd) — KHONG viet lai
// giao thuc, KHONG dung code Zeus (dong ma nguon). Nguon cong khai:
// AltLoad docs/HOW-IT-WORKS.md (mirazbakis/AltLoad), huong dan GeoPort,
// README siboot (FrizzleM/siboot), FAQ AirCard-iOS — cung mot luong.
// Tep ghep noi luu dung ten PairingFile_RemoteRP.plist trong Documents
// de PairingFileManager doc nhu file da nhap tay. Gioi han that (ghi
// NOTES §18): bat tay day du chua kiem chung tren may that; neu may
// chua tung cap quyen Mang cuc bo thi iOS hoi quyen khi bat dau;
// accept() ben duoi co the ket lai neu nguoi dung khong cham muc ghep
// doi — stop() chi huy quang ba + huy task, trang thai UI duoc bao ve
// bang session guard.
final class NVDSelfPairModel: ObservableObject
{
    enum Phase
    {
        case idle
        case waiting
        case pin(String)
        case done(name: String, udid: String)
        case failed(String)
    }

    enum ReloadState
    {
        case notTried
        case reloading
        case ok
        case failed
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var reloadState: ReloadState = .notTried

    private var sessionID: UUID?
    private var timeoutTask: Task<Void, Never>?

    // Thoi gian cho toi da mot lan ghep doi: du cho nguoi dung mo Cai dat,
    // tim muc ghep doi, tat/bat lai Wi-Fi neu can, nhap ma.
    private static let pairingTimeoutNanoseconds: UInt64 = 180_000_000_000

    var isPairingInProgress: Bool
    {
        switch phase
        {
        case .waiting, .pin: return true
        case .idle, .done, .failed: return false
        }
    }

    func startPairing()
    {
        let session = UUID()
        sessionID = session
        reloadState = .notTried
        phase = .waiting
        debugLog("[NVDSelfPair] start session \(session.uuidString.prefix(8))")

        // WirelessPairService goi 2 callback nay tren MainActor (xem
        // WirelessPairService.swift: onPin/onReady deu boc Task @MainActor)
        // nen doi @Published o day la an toan cho SwiftUI. Guard session
        // de callback tre (sau khi dung / bat dau phien moi) khong lam
        // song lai trang thai cu.
        wirelessPairing.onPinReceived = { [weak self] pin in
            guard let self, session == self.sessionID else { return }
            UIPasteboard.general.string = pin
            debugLog("[NVDSelfPair] pin received, copied to clipboard")
            self.phase = .pin(pin)
        }
        wirelessPairing.onReadyToPair = { [weak self] serviceID, port in
            guard let self, session == self.sessionID else { return }
            debugLog("[NVDSelfPair] advertising ready: \(serviceID):\(port)")
        }

        let documentsPath = FileManager.default.documentsDirectory.path
        wirelessPairing.start(
            hostName: "NVD Sideload",
            hostModel: AppConstants.Minimuxer.defaultHostModel,
            outPath: documentsPath,
            resolveFileName: { _, _ in AppConstants.Pairing.remotePairingFileName }
        ) { [weak self] result in
            guard let self, session == self.sessionID else { return }
            self.timeoutTask?.cancel()
            self.timeoutTask = nil
            switch result {
            case .success(let device):
                self.handlePairingSuccess(device, session: session)
            case .failure(let error):
                debugLog("[NVDSelfPair] start failed: \(error)")
                self.phase = .failed(Self.friendlyPairingError(error))
            }
        }

        timeoutTask?.cancel()
        timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.pairingTimeoutNanoseconds)
            guard let self, !Task.isCancelled, session == self.sessionID, self.isPairingInProgress else { return }
            debugLog("[NVDSelfPair] timeout after 180s")
            self.stopPairing()
            self.phase = .failed(NSLocalizedString("Timed out — the phone did not tap the pair entry in Settings. Try again, and toggle Wi-Fi off and on while the code is showing.", comment: ""))
        }
    }

    func stopPairing()
    {
        sessionID = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        wirelessPairing.onPinReceived = nil
        wirelessPairing.onReadyToPair = nil
        wirelessPairing.stop()
        debugLog("[NVDSelfPair] stopped")
        if isPairingInProgress
        {
            phase = .idle
        }
    }

    private func handlePairingSuccess(_ device: MinimuxerPairedDevice, session: UUID)
    {
        // NVD 1.2 build 3 (muc 1): ghi nho NGAY LUC NAY — truoc day chi
        // duong nap lai minimuxer (bat dong bo, chay sau khi da bao
        // "xong") moi gan persistedActiveProtocol, nen neu tat app som
        // hoac nap lai loi thi co giao thuc van trong; luc mo app sau
        // fetchPairingFile() tra nil va app lai bat nhap file.
        PairingFileManager.shared.persistedActiveProtocol = .rppairing
        PairingFileManager.shared.preferredProtocol = .rppairing
        UserDefaults.standard.isPairingReset = false
        // Doc UDID tu tep ghep noi vua luu (PairingFileManager doc dung
        // ten PairingFile_RemoteRP.plist) de hien cho nguoi dung biet.
        let udid = NVDDeviceUDIDResolver.localDeviceUDID()?.udid ?? ""
        debugLog("[NVDSelfPair] paired: \(device.name), UDID: \(udid)")
        phase = .done(name: device.name, udid: udid)
        reloadState = .reloading
        Task { @MainActor in
            do {
                // Nap tep ghep noi moi vao gateway dang chay (dung ham
                // chuyen protocol co san: stop + startMinimuxer). Loi
                // o day KHONG lam mat ket qua ghep doi — tep da luu,
                // lan mo app sau se nap lai.
                try await minimuxerSwitchPairingProtocol(to: .rppairing)
                guard session == self.sessionID else { return }
                debugLog("[NVDSelfPair] minimuxer reloaded with new RP pairing file")
                self.reloadState = .ok
            } catch {
                guard session == self.sessionID else { return }
                debugLog("[NVDSelfPair] minimuxer reload after pairing failed (file saved): \(error)")
                self.reloadState = .failed
            }
        }
    }

    private static func friendlyPairingError(_ error: Error) -> String
    {
        let text = error.localizedDescription
        if text.localizedCaseInsensitiveContains("cancel") {
            return NSLocalizedString("Pairing was cancelled.", comment: "")
        }
        if text.localizedCaseInsensitiveContains("No pairing file") {
            return NSLocalizedString("No pairing file was returned by the phone.", comment: "")
        }
        if text.localizedCaseInsensitiveContains("prepare") {
            return NSLocalizedString("Could not start pairing — try again.", comment: "")
        }
        return String(format: NSLocalizedString("Pairing failed: %@", comment: ""), text)
    }
}

struct NVDSelfPairView: View
{
    var onPaired: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = NVDSelfPairModel()

    var body: some View
    {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(NSLocalizedString("Pair this iPhone with NVD Sideload right on the device — no computer, no pairing file. iOS 27 or later only.", comment: ""))
                        .font(.subheadline)
                        .foregroundColor(.secondary)

                    Text(NSLocalizedString("Steps:", comment: ""))
                        .font(.headline)
                    VStack(alignment: .leading, spacing: 10) {
                        stepRow(number: 1, text: NSLocalizedString("Tap “Start Pairing” below — the app shows a 6-digit code.", comment: ""))
                        stepRow(number: 2, text: NSLocalizedString("Open Settings › Privacy & Security › Developer Mode, scroll to the bottom and tap “Pair with NVD Sideload”.", comment: ""))
                        stepRow(number: 3, text: NSLocalizedString("Type the 6-digit code shown in the app into Settings, then wait for pairing to finish.", comment: ""))
                    }

                    Text(NSLocalizedString("Tip:", comment: ""))
                        .font(.headline)
                    VStack(alignment: .leading, spacing: 10) {
                        noteRow(text: NSLocalizedString("Do not see the pair entry? While the code is showing, turn Wi-Fi off and back on — the pair entry will appear. On cellular data, toggle Airplane Mode instead of Wi-Fi.", comment: ""))
                        noteRow(text: NSLocalizedString("Keep Wi-Fi on while pairing. If the phone asks for Local Network permission, tap Allow.", comment: ""))
                        noteRow(text: NSLocalizedString("On iOS 26 and below, use “Import Pairing File” instead — on-device pairing does not exist there.", comment: ""))
                    }

                    Divider()

                    switch model.phase
                    {
                    case .idle:
                        pairButton(title: NSLocalizedString("Start Pairing", comment: "")) { model.startPairing() }
                    case .waiting:
                        HStack(spacing: 10) {
                            ProgressView()
                            Text(NSLocalizedString("Waiting for the pair entry to be tapped in Settings…", comment: ""))
                                .font(.subheadline)
                        }
                        pairButton(title: NSLocalizedString("Stop Pairing", comment: "")) { model.stopPairing() }
                    case .pin(let code):
                        VStack(alignment: .center, spacing: 8) {
                            Text(code)
                                .font(.system(size: 48, weight: .bold, design: .monospaced))
                                .tracking(8)
                                .frame(maxWidth: .infinity)
                            Text(NSLocalizedString("Type this code into Settings.", comment: ""))
                                .font(.subheadline)
                            Text(NSLocalizedString("Code copied to clipboard — just paste it in Settings.", comment: ""))
                                .font(.footnote)
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 8)
                        pairButton(title: NSLocalizedString("Stop Pairing", comment: "")) { model.stopPairing() }
                    case .done(let name, let udid):
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 10) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(.green)
                                    .font(.title2)
                                Text(String(format: NSLocalizedString("Paired — %@", comment: ""), name))
                                    .font(.headline)
                            }
                            // NVD 1.2 build 3 (muc 4): file RP khong co
                            // UDID that nen UDID co the trong — khong
                            // hien "UDID: " trong.
                            if udid.isEmpty {
                                Text(NSLocalizedString("Pairing file saved.", comment: ""))
                                    .font(.subheadline)
                            } else {
                                Text(String(format: NSLocalizedString("Pairing file saved (UDID: %@).", comment: ""), udid))
                                    .font(.subheadline)
                            }
                            switch model.reloadState
                            {
                            case .notTried, .reloading:
                                HStack(spacing: 8) {
                                    ProgressView()
                                    Text(NSLocalizedString("Loading the pairing file into the connection…", comment: ""))
                                        .font(.footnote)
                                        .foregroundColor(.secondary)
                                }
                            case .ok:
                                Text(NSLocalizedString("Pairing file loaded — tap “Check Connection” in the Manage tab to verify.", comment: ""))
                                    .font(.footnote)
                                    .foregroundColor(.secondary)
                            case .failed:
                                Text(NSLocalizedString("Could not load the pairing file into the connection (usually because the VPN is off). The file is saved — turn on LocalDevVPN, then tap “Check Connection” in the Manage tab.", comment: ""))
                                    .font(.footnote)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .onAppear { onPaired() }
                        pairButton(title: NSLocalizedString("Done", comment: "")) { dismiss() }
                    case .failed(let message):
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 10) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundColor(.orange)
                                    .font(.title2)
                                Text(message)
                                    .font(.subheadline)
                            }
                        }
                        pairButton(title: NSLocalizedString("Try Again", comment: "")) { model.startPairing() }
                        pairButton(title: NSLocalizedString("Close", comment: "")) { dismiss() }
                    }
                }
                .padding(16)
            }
            .background(Color.nvdDoomBackground)
            .navigationTitle(NSLocalizedString("Pair on This iPhone", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SwiftUI.Button(NSLocalizedString("Close", comment: "")) { dismiss() }
                }
            }
            .onDisappear { model.stopPairing() }
        }
    }

    private func pairButton(title: String, action: @escaping () -> Void) -> some View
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

    private func stepRow(number: Int, text: String) -> some View
    {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.headline)
                .foregroundColor(Color.nvdDoomOnAccent)
                .frame(width: 26, height: 26)
                .background(Color.nvdDoomAccent)
                .clipShape(Circle())
            Text(text)
                .font(.subheadline)
        }
    }

    private func noteRow(text: String) -> some View
    {
        HStack(alignment: .top, spacing: 8) {
            Text("•")
                .foregroundColor(Color.nvdDoomAccent)
            Text(text)
                .font(.footnote)
                .foregroundColor(.secondary)
        }
    }
}
