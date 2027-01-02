//
//  ManagementView.swift
//  NVD Sideload
//
//  NVD Sideload 1.0 build 2: tab "Quan ly" dang control-center —
//  KHONG con List/Section kieu ban goc. Cau truc moi (build 10:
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
import UniformTypeIdentifiers

struct ManagementView: View
{
    @State private var useLocalVPN: Bool = UserDefaults.standard.useLocalVPN
    @State private var vpnOnlyDuringRefresh: Bool = UserDefaults.standard.nvdVPNOnlyDuringRefresh
    @State private var isVPNConnected = false
    // NVD Sideload 1.0 build 11: trang thai "da cai LocalDevVPN" phai
    // la @State, cap nhat lai moi lan checkVPNStatus() chay (onAppear,
    // quay lai foreground, sau khi bam nut VPN) — truoc day la computed
    // var chi doc luc body render nen nut "Tai..." cu hien mai du may
    // da tai roi, den khi co @State khac doi moi render lai.
    @State private var isVPNInstalledState: Bool = UIApplication.shared.canOpenURL(URL(string: "localdevvpn://")!)
    // NVD Sideload 1.2 build 10 (muc 6): bo man huong dan tu dong hoa
    // Phim tat 23:00 — muc "Huong dan tu dong hoa 23:00" khong con
    // hien o tab Quan ly nua (automation 23h la Phim tat cua anh tu
    // hen o ngoai, app khong giu ban huong dan nay nua).
    // NVD Sideload 1.0 build 5 (bo sung): nut "Kiem tra ket noi" tach
    // rieng — build 4 an man Cau hinh ket noi, anh dan dua lai nut
    // nay ra cho de thay. Dat o nhom Ket noi VPN (tab Quan ly).
    @State private var isCheckingConnection = false
    @State private var connectionCheckMessage: String?
    @State private var showingConnectionCheckResult = false
    // NVD Sideload 1.0 build 15: hang "Ghep doi tren may nay"
    // — tu ghep doi qua Cai dat, khong can may tinh (chi iOS 27).
    @State private var showingSelfPair = false
    // Build 50: bang chon cua muc Ghep noi duy nhat.
    @State private var showingPairingOptions = false
    // Ban iOS 18: nhap tep ghep noi tao tu may tinh (tu ghep doi
    // tren may chi co tu iOS 27).
    @State private var showingPairingImporter = false
    @State private var pairingImportMessage: String?
    @State private var showingPairingImportResult = false
    // NVD Sideload 1.2 build 10 (muc 5): dong phu cua hang "Ghep doi
    // tren may nay" — phai hien trang thai da ghep doi thay vi chi
    // hien huong dan chung. Cap nhat trong refreshPairingStatus()
    // (onAppear + quay lai foreground + ngay sau khi ghep doi xong).
    @State private var selfPairStatusText: String = NSLocalizedString("iOS 27+: pair in Settings without a computer.", comment: "")
    // NVD Sideload 1.0 build 9: gop Cai dat vao tab Quan ly — hang
    // "Tai khoan & Cai dat" mo man Cai dat cu (day len stack tab Quan ly).
    @State private var accountSummaryText: String = NSLocalizedString("Not signed in with an Apple ID", comment: "")
    // NVD Sideload 1.2 build 7: muc "Chung chi" — quan ly chung chi ky
    // cua Apple ID dang dang nhap (liet ke, thu hoi, tao moi). Mo man
    // NVDCertificatesView. Tom tat chi doc cert dang hoat dong trong
    // Keychain tai cho (khong goi portal) de tab khong cham khi mo.
    @State private var showingCertificates = false
    // Build 49: hai man cai dat Ky .p12 / Tai IPA mo tu Quan ly.
    @State private var showingSignSettings = false
    @State private var showingDownloadSettings = false
    @State private var certificatesSummaryText: String = NSLocalizedString("Manage the signing certificates of your Apple ID.", comment: "")
    // NVD Sideload 1.0 build 9: hang dia chi VPN loopback (chi hien thi).
    @State private var loopbackAddressText: String = AppConstants.Connection.defaultRemoteServerIP
    // NVD 1.2 build 29 (ban thu VPN du phong): duong VPN vong lap dang
    // chon + tep ho so dang chia se (Clash Mi YAML / WireGuard .conf).
    @State private var vpnProvider: String = UserDefaults.standard.nvdVPNProvider
    // NVD 1.2 build 29 (ban thu): ten phim tat du lieu di dong,
    // mac dinh "Tat 5G" / "Bat 5G", sua duoc trong tab Quan ly.
    // Gia tri cu "TurnOffData"/"TurnOnData" da luu tren may duoc
    // doi sang ten moi ngay khi mo tab (chi doi dung 2 ten cu).
    @State private var turnOffShortcutName: String = ManagementView.migratedShortcutName(
        current: UserDefaults.standard.turnOffDataShortcutName, old: "TurnOffData", new: "Tắt 5G")
    @State private var turnOnShortcutName: String = ManagementView.migratedShortcutName(
        current: UserDefaults.standard.turnOnDataShortcutName, old: "TurnOnData", new: "Bật 5G")

    private static func migratedShortcutName(current: String, old: String, new: String) -> String
    {
        return current == old ? new : current
    }
    // Build 31: ten VPN dang chon de tieu de/mo ta muc cai dat doi
    // theo lua chon (Clash Mi / WireGuard / LocalDevVPN).
    private var vpnProviderDisplayName: String
    {
        switch vpnProvider {
        case "clashmi": return "Clash Mi"
        case "wireguard": return "WireGuard"
        default: return "LocalDevVPN"
        }
    }
    // Build 30: trang thai focus o nhap ten phim tat — khong tu focus
    // khi mo man hinh, cham ngoai / nut Xong thi an ban phim.
    private enum ShortcutNameField { case turnOff, turnOn }
    @FocusState private var focusedShortcutField: ShortcutNameField?
    // Build 49: may chu Anisette chung, hien thi cap nhat sau khi chon.
    @State private var anisetteDisplayText: String = NVDAnisetteSettings.modeDisplayString

    private let vpnSchemeURL = URL(string: "localdevvpn://")!
    private let vpnConnectURL = URL(string: "localdevvpn://enable?scheme=nvdsideload")!
    private let vpnDisableURL = URL(string: "localdevvpn://disable?scheme=nvdsideload")!
    private let appStoreURL = URL(string: "https://apps.apple.com/app/localdevvpn/id6755608044")!



    var body: some View
    {
        ScrollView {
            // Build 52 (iOS 18): quay lai VStack thuong. Build 51
            // dung LazyVStack de bot beam ngoai man hinh nhung van
            // lag, mot phan vi Lazy dung/huy view nang (Menu, o
            // nhap, Toggle) ngay trong luc vuot gay giat. Build 52
            // da tat han beam dong (vien tinh, xem
            // BeamConfiguration) nen dung san 8 nhom mot luc khong
            // con ton khung hinh, vuot chi con dich chuyen layer.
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
                            // NVD 1.2 build 10 (muc 4): bo icon khoa o
                            // day — tieu de nhom ben tren da co icon
                            // "key.fill", de them 1 cai nua thi hien 2
                            // cai khoa chong nhau.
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



                // Build 49: mot may chu Anisette duy nhat o Quan ly
                // dung chung gia han / Ky .p12 / Tai IPA.
                dashboardGroup(title: "Máy chủ Anisette", icon: "server.rack") {
                    Menu {
                        SwiftUI.Button(action: {
                            Task {
                                await NVDAnisetteSettings.apply(mode: .automatic, serverAddress: nil)
                                anisetteDisplayText = NVDAnisetteSettings.modeDisplayString
                            }
                        }) {
                            Label("Tự động (mặc định)", systemImage: "wand.and.stars")
                        }
                        ForEach(NVDAnisetteSettings.fallbackServers, id: \.address) { server in
                            SwiftUI.Button(action: {
                                Task {
                                    await NVDAnisetteSettings.apply(mode: .custom, serverAddress: server.address)
                                    anisetteDisplayText = NVDAnisetteSettings.modeDisplayString
                                }
                            }) {
                                Text(server.name)
                            }
                        }
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Máy chủ đang dùng")
                                    .font(.headline)
                                Text(anisetteDisplayText)
                                    .font(.footnote)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down")
                                .foregroundColor(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    Text("Dùng chung cho gia hạn, Ký .p12 và Tải IPA.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                // Build 49: cai dat Ky .p12 + Tai IPA gop vao Quan ly
                // (anh chot 09:25 31/12) — hai tab do khong con muc
                // Cai dat rieng nua.
                dashboardGroup(title: "Cài đặt Ký .p12", icon: "signature") {
                    SwiftUI.Button(action: { showingSignSettings = true }) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Cài đặt ký và cài đặt ứng dụng")
                                    .font(.headline)
                                Text("Cách cài, nén IPA, dung lượng tạm và nhật ký cài đặt.")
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

                dashboardGroup(title: "Cài đặt Tải IPA", icon: "arrow.down.circle") {
                    SwiftUI.Button(action: { showingDownloadSettings = true }) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Cài đặt tải IPA")
                                    .font(.headline)
                                Text("Chia sẻ Wi-Fi, vùng tìm kiếm và máy chủ.")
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
                dashboardGroup(title: vpnProviderDisplayName, icon: "network") {
                    bigToggle(
                        icon: "power",
                        title: String(format: NSLocalizedString("Auto-enable %@", comment: ""), vpnProviderDisplayName),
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
                        subtitle: String(format: NSLocalizedString("When \"Only enable VPN during refresh\" is on, %@ is switched on for the refresh and off again afterwards. It only applies to the loopback VPN connection mode, not a remote server.", comment: ""), vpnProviderDisplayName),
                        isOn: Binding(
                            get: { vpnOnlyDuringRefresh },
                            set: { newValue in
                                vpnOnlyDuringRefresh = newValue
                                UserDefaults.standard.nvdVPNOnlyDuringRefresh = newValue
                            }
                        )
                    )
                    // NVD 1.2 build 29 (ban thu): chon duong VPN vong
                    // lap — Clash Mi / LocalDevVPN / WireGuard. Mac
                    // dinh giu LocalDevVPN nhu cu; chi doi khi nguoi
                    // dung cham chon o day.
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        Text(NSLocalizedString("Loopback VPN Provider", comment: ""))
                            .font(.headline)
                        Text(NSLocalizedString("LocalDevVPN was removed from the App Store. Clash Mi and WireGuard are backup loopback VPNs; the current default stays until you switch here.", comment: ""))
                            .font(.footnote)
                            .foregroundColor(.secondary)
                        vpnProviderRow(
                            id: "clashmi",
                            title: "Clash Mi",
                            subtitle: NSLocalizedString("Recommended backup. Works on Wi-Fi and mobile data; the app turns it on only during refresh and install.", comment: "")
                        )
                        vpnProviderRow(
                            id: "localdevvpn",
                            title: "LocalDevVPN",
                            subtitle: NSLocalizedString("Current default. Works on Wi-Fi and mobile data if already installed; no longer on the App Store.", comment: "")
                        )
                        vpnProviderRow(
                            id: "wireguard",
                            title: "WireGuard",
                            subtitle: NSLocalizedString("Wi-Fi only. Turn it on manually or with On-Demand in WireGuard; it does not work on mobile data.", comment: "")
                        )
                    }
                    if vpnProvider == "clashmi"
                    {
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            Text(NSLocalizedString("Clash Mi setup: 1) Install Clash Mi from the App Store. 2) Add the loopback profile below. 3) Allow the VPN configuration when iOS asks. Then refresh as usual; the app switches Clash Mi on and off by itself.", comment: ""))
                                .font(.footnote)
                                .foregroundColor(.secondary)
                            vpnActionButton(title: NSLocalizedString("Add Clash Mi Loopback Profile", comment: "")) {
                                shareClashProfile()
                            }
                            vpnActionButton(title: isVPNConnected ? NSLocalizedString("Disable Clash Mi", comment: "") : NSLocalizedString("Enable Clash Mi", comment: "")) {
                                UIApplication.shared.open(URL(string: isVPNConnected ? "clash://disconnect?background=true" : "clash://connect?background=true")!)
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { checkVPNStatus() }
                            }
                            if !UIApplication.shared.canOpenURL(URL(string: "clash://")!)
                            {
                                vpnActionButton(title: NSLocalizedString("Get Clash Mi on App Store", comment: "")) {
                                    UIApplication.shared.open(URL(string: "https://apps.apple.com/search?term=Clash%20Mi")!)
                                }
                            }
                        }
                    }
                    if vpnProvider == "wireguard"
                    {
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            Text(NSLocalizedString("WireGuard setup: 1) Install WireGuard from the App Store. 2) Share the tunnel profile below into WireGuard. 3) Turn the tunnel on manually, or enable On-Demand for Wi-Fi. Wi-Fi only; mobile data does not work on this path.", comment: ""))
                                .font(.footnote)
                                .foregroundColor(.secondary)
                            vpnActionButton(title: NSLocalizedString("Share WireGuard Tunnel Profile", comment: "")) {
                                shareWireGuardProfile()
                            }
                            if !UIApplication.shared.canOpenURL(URL(string: "wireguard://")!)
                            {
                                vpnActionButton(title: NSLocalizedString("Get WireGuard on App Store", comment: "")) {
                                    UIApplication.shared.open(URL(string: "https://apps.apple.com/search?term=WireGuard")!)
                                }
                            }
                        }
                    }
                    // NVD Sideload 1.0 build 9: hang dia chi VPN loopback
                    // (chi hien thi; hoc ∞Sideload) — dia chi override
                    // neu co, khong thi mac dinh 10.7.0.1.
                    Divider()
                    statusRow(
                        title: NSLocalizedString("VPN loopback address", comment: ""),
                        value: loopbackAddressText,
                        valueColor: .secondary
                    )
                    // NVD 1.2 build 29 (ban thu): o nhap ten phim tat
                    // tat/bat du lieu di dong. Luu ngay khi sua vao
                    // UserDefaults turnOff/turnOnDataShortcutName;
                    // CellularRefreshManager doc ten nay va ma hoa
                    // URL shortcuts://run-shortcut bang URLComponents
                    // (dau tieng Viet + khoang trang duoc ma hoa dung).
                    Divider()
                    VStack(alignment: .leading, spacing: 8) {
                        Text(NSLocalizedString("Mobile Data Shortcut Names", comment: ""))
                            .font(.headline)
                        Text(NSLocalizedString("Names of the Shortcuts that turn mobile data off and on during refresh. Rename the shortcuts in the Shortcuts app to match, or edit the names here.", comment: ""))
                            .font(.footnote)
                            .foregroundColor(.secondary)
                        HStack(spacing: 8) {
                            Text(NSLocalizedString("Turn data off", comment: ""))
                                .font(.subheadline)
                            TextField("Tắt 5G", text: $turnOffShortcutName)
                                .focused($focusedShortcutField, equals: .turnOff)
                                .submitLabel(.done)
                                .onSubmit { focusedShortcutField = nil }
                                .textFieldStyle(.roundedBorder)
                                .autocorrectionDisabled(true)
                                .onChange(of: turnOffShortcutName) { newValue in
                                    UserDefaults.standard.turnOffDataShortcutName = newValue
                                }
                        }
                        HStack(spacing: 8) {
                            Text(NSLocalizedString("Turn data on", comment: ""))
                                .font(.subheadline)
                            TextField("Bật 5G", text: $turnOnShortcutName)
                                .focused($focusedShortcutField, equals: .turnOn)
                                .submitLabel(.done)
                                .onSubmit { focusedShortcutField = nil }
                                .textFieldStyle(.roundedBorder)
                                .autocorrectionDisabled(true)
                                .onChange(of: turnOnShortcutName) { newValue in
                                    UserDefaults.standard.turnOnDataShortcutName = newValue
                                }
                        }
                    }
                    .onAppear {
                        // Ghi ten da doi (neu con ten cu) xuong
                        // UserDefaults de lan gia han sau dung ten moi.
                        UserDefaults.standard.turnOffDataShortcutName = turnOffShortcutName
                        UserDefaults.standard.turnOnDataShortcutName = turnOnShortcutName
                    }
                    Divider()
                    if vpnProvider == "localdevvpn" && isVPNInstalledState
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
                    else if vpnProvider == "localdevvpn"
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
                                // NVD 1.2 build 10 (muc 7): song Siri
                                // thay vong xoay ben trong nut.
                                NVDButtonSiriWave()
                                    .frame(width: 64, height: 20)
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
                    Divider()
                    // Build 50: mot muc Ghep noi duy nhat — trang thai
                    // ngay tren hang, bam vao mo bang chon ghep doi
                    // tren may / nhap tep (dung chung Ky .p12 + Tai IPA).
                    SwiftUI.Button(action: { showingPairingOptions = true }) {
                        HStack(spacing: 12) {
                            Image(systemName: "wifi")
                                .foregroundColor(Color.nvdDoomAccent)
                                .font(.title3)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Ghép nối")
                                    .font(.headline)
                                Text(selfPairStatusText)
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

                // Build 50: Gioi thieu xuong cuoi Quan ly.
                dashboardGroup(title: "Giới thiệu", icon: "info.circle") {
                    NVDAboutContent()
                }

                // NVD 1.2 build 10 (muc 6): bo han nhom "Gia han tu
                // dong" — cong tac "Cho phep gia han qua 4G", dong
                // tieu de "Gia han tu dong" va muc "Huong dan tu dong
                // hoa 23:00". Gia han qua 4G mac dinh BAT (khong can
                // cong tac): gia tri mac dinh moi trong registerDefaults
                // + maintenance pass 12 cho may da cai. Logic gia han
                // Wi-Fi truoc, Wi-Fi tat thi 4G giu nguyen
                // (CellularRefreshManager khong doi). Automation 23h
                // la Phim tat cua anh tu hen o ngoai.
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
            SwiftUI.Button("Sao chép") { UIPasteboard.general.string = connectionCheckMessage ?? "" }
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
        // NVD Sideload 1.0 build 15: man ghep doi tren may nay (iOS 27+).
        // Dong sheet goi refreshPairingStatus() de hang "Nhap tep ghep
        // noi" hien dung UDID tu tep ghep noi moi luu.
        // Build 50: bang chon muc Ghep noi — trang thai + hai cach
        // ghep (tren may / nhap tep) trong mot muc duy nhat.
        .sheet(isPresented: $showingPairingOptions) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Ghép nối")
                    .font(.title2.bold())
                Text(selfPairStatusText)
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                Text(NSLocalizedString("Shared with Sign .p12 and Download IPA.", comment: ""))
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    if #available(iOS 27.0, *) {
                        SwiftUI.Button(action: {
                            showingPairingOptions = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { showingSelfPair = true }
                        }) {
                            Label(NSLocalizedString("Pair on This iPhone", comment: ""), systemImage: "wifi")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.plain)
                    }
                    SwiftUI.Button(action: {
                        showingPairingOptions = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { showingPairingImporter = true }
                    }) {
                        Label(NSLocalizedString("Import pairing file", comment: ""), systemImage: "doc.badge.plus")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.plain)
                Spacer()
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.nvdDoomBackground)
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showingSelfPair) {
            NVDSelfPairView(onPaired: { refreshPairingStatus() })
        }
        .fileImporter(isPresented: $showingPairingImporter, allowedContentTypes: [.data, .propertyList, .xml, .plainText]) { result in
            importPairingFile(result)
        }
        .alert("Nhập tệp ghép nối", isPresented: $showingPairingImportResult) {
            SwiftUI.Button(NSLocalizedString("OK", comment: ""), role: .cancel) { }
        } message: {
            Text(pairingImportMessage ?? "")
        }
        // NVD Sideload 1.2 build 7: man quan ly chung chi. Dong sheet
        // thi tai lai tom tat (cert moi tao co the da lam mat dong
        // "Thieu chung chi ky").
        .sheet(isPresented: $showingCertificates, onDismiss: { refreshCertificatesSummary() }) {
            NVDCertificatesView()
        }
        // Build 49: cai dat Ky .p12 / Tai IPA (gop vao Quan ly).
        .sheet(isPresented: $showingSignSettings) {
            SignSettingsView()
                .environmentObject(SignAppState.shared)
        }
        .sheet(isPresented: $showingDownloadSettings) {
            SettingView()
        }
        .scrollDismissesKeyboard(.immediately)
        .background {
            // Cham vung trong ngoai o nhap thi an ban phim; cham vao
            // o nhap/nut bam thi view con xu ly truoc, khong bi an.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { focusedShortcutField = nil }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                SwiftUI.Button(NSLocalizedString("Done", comment: "")) {
                    focusedShortcutField = nil
                }
            }
        }
        .onAppear {
            // Build 30: khong de ban phim tu bat khi mo tab Quan ly.
            focusedShortcutField = nil
            // NVD 1.2 build 3 (muc 3): mo app luc chua ghep doi tren
            // iOS 27, hop de nghi tu ghep doi da mo san man nay khi
            // sang tab Quan ly.
            if AppBootManager.shared.pendingSelfPairRequest {
                AppBootManager.shared.pendingSelfPairRequest = false
                showingSelfPair = true
            }
        }
    }


    // Build 29: hang chon duong VPN + nut hanh dong + chia se ho so.
    private func vpnProviderRow(id: String, title: String, subtitle: String) -> some View
    {
        SwiftUI.Button(action: {
            vpnProvider = id
            UserDefaults.standard.nvdVPNProvider = id
            // WireGuard can EMProxy lam may chu vong lap; hai duong kia
            // tu dao goi tin nen tat EMProxy de khong tranh cong 51820.
            UserDefaults.standard.enableEMPforWireguard = (id == "wireguard")
            if id == "wireguard"
            {
                Task { try? await startEMProxy() }
            }
            checkVPNStatus()
        }) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: vpnProvider == id ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(Color.nvdDoomAccent)
                    .font(.title3)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline)
                        .foregroundColor(.primary)
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
                Spacer()
            }
        }
        .buttonStyle(.plain)
    }

    private func vpnActionButton(title: String, action: @escaping () -> Void) -> some View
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

    private func shareClashProfile()
    {
        // Ho so vong lap Clash Mi: chi 10.7.0.1/32 di qua tun va duoc
        // dao ve chinh may; ghi ca route-address lan
        // inet4-route-address de Clash Mi khong lay tuyen mac dinh
        // (thanh VPN toan ham) tren iOS 27.
        let yaml = """
        mode: rule
        ipv6: false
        proxies:
          - name: TrucTiep
            type: direct
        proxy-groups:
          - name: NVD
            type: select
            proxies:
              - TrucTiep
        rules:
          - MATCH,DIRECT
        dns:
          enable: true
          ipv6: false
          enhanced-mode: redir-host
          fake-ip-range: 10.7.1.1/16
          nameserver:
            - 1.1.1.1
            - 8.8.8.8
            - 9.9.9.9
            - tls://1.1.1.1
            - tls://8.8.8.8
        tun:
          enable: true
          stack: gvisor
          mtu: 1280
          auto-route: true
          dns-hijack:
            - any:53
          loopback-address:
            - 10.7.0.1
          route-address:
            - 10.7.0.0/16
            - 172.19.0.0/16
            - fdfe:dcbe:9876::/126
          route-exclude-address:
            - 0.0.0.0/0
          inet4-route-address:
            - 10.7.0.0/16
            - 172.19.0.0/16
          inet6-route-address:
            - fdfe:dcbe:9876::/126
          inet4-route-exclude-address:
            - 0.0.0.0/0
        """
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("NVD-Loopback.yaml")
        try? yaml.write(to: url, atomically: true, encoding: .utf8)
        presentShareFile(url)
    }

    // Build 56/57: trinh bay bang chia se truc tiep bang UIKit.
    // Ban cu gan shareFileURL + showingShareFile trong cung mot
    // lan cap nhat roi .sheet(isPresented:) doc shareFileURL:
    // sheet mo voi noi dung trong (man trang toan man hinh tren
    // iPhone 11 iOS 27.0.1, anh bao 02/01/2027). Trinh bay thang
    // UIActivityViewController tu view controller tren cung thi
    // khong con dua trang thai SwiftUI.
    private func presentShareFile(_ url: URL)
    {
        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first,
              var top = window.rootViewController
        else { return }
        while let presented = top.presentedViewController
        {
            top = presented
        }
        if let popover = activity.popoverPresentationController
        {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        top.present(activity, animated: true)
    }

    private func shareWireGuardProfile()
    {
        // Cau hinh duong ham vong lap san co trong bundle
        // (NVDSideload.conf). Khong ghi noi dung tep ra log.
        if let bundled = Bundle.main.url(forResource: "NVDSideload", withExtension: "conf")
        {
            presentShareFile(bundled)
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
        if interfaces.contains(where: { $0.name.lowercased().hasPrefix("utun") && (vpnProvider == "clashmi" || $0.ip.hasPrefix("10.7.")) })
        {
            isVPNConnected = true
            return
        }
        // NVD 1.2 build 13: chi tinh peer loopback 10.7.* — truoc day
        // tunnelPeerIp co the la override IP Wi-Fi nen bao "VPN da ket
        // noi" ca khi LocalDevVPN tat.
        let peer = ConnectionConfig.shared.tunnelPeerIp ?? ""
        let targetIp = peer.hasPrefix("10.7.") ? peer : "10.7.0.1"
        isVPNConnected = Minimuxer.shared.core.testDeviceConnection(ifaddr: targetIp, timeout: 200)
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
                connectionCheckMessage = String(format: NSLocalizedString("Connection successful — UDID: %@ (%@).", comment: ""), found.udid, found.source.displayName) + "\n\n" + nvdConnectionDiagnostics()
            }
            else
            {
                connectionCheckMessage = String(format: NSLocalizedString("Could not get the real UDID. Anisette ID: %@ — for reference only, not for device registration.", comment: ""), found.udid)
                    + "\n\n" + nvdConnectionDiagnostics()
            }
        }
        else
        {
            connectionCheckMessage = NSLocalizedString("Could not connect to the device. Check that the VPN is on, the pairing file is imported, or the remote IP is correct.", comment: "")
                + "\n\n" + nvdConnectionDiagnostics()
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

    // NVD Sideload 1.2 build 10 (muc 2): dia chi VPN loopback hien
    // thi — peer utun do minimuxer suy ra tu giao dien utun
    // (ConnectionConfig.tunnelPeerIp, vd 10.7.0.1), KHONG phai dia
    // chi override. Truoc day doc overrideTunnelPeerIp — ma fallback
    // peer build 5 co the ghi de thanh dia chi Wi-Fi LAN cua may
    // (vd 192.168.100.186) khi 10.7.0.1 khong toi duoc, nen hang nay
    // hien nham dia chi LAN thay cho loopback. Chi nhan peer thuoc
    // dai loopback 10.7.* cua LocalDevVPN; khong co peer hop le thi
    // mac dinh 10.7.0.1. Override Wi-Fi van la duong ket noi du phong
    // hop le ben duoi (minimuxer dung no lam endpoint khi can), chi
    // la khong phai dia chi loopback de hien o day.
    // Ban iOS 18: doc tep ghep noi nguoi dung chon, luu qua
    // PairingFileManager (tu nhan Lockdown/Remote Pairing), nap
    // vao minimuxer ngay. Loi hien tieng Viet ro rang.
    private func importPairingFile(_ result: Result<URL, Error>)
    {
        switch result {
        case .failure(let error):
            pairingImportMessage = "Không đọc được tệp đã chọn: \(error.localizedDescription)"
            showingPairingImportResult = true
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let contents = try String(contentsOf: url, encoding: .utf8)
                let parsed = try PairingFileManager.shared.savePairingFile(contents: contents)
                PairingFileManager.shared.persistedActiveProtocol = parsed.mode
                PairingFileManager.shared.preferredProtocol = parsed.mode
                refreshPairingStatus()
                pairingImportMessage = "Đã nhập tệp ghép nối. Đang kết nối kiểm tra qua hầm VPN đang chọn."
                showingPairingImportResult = true
                Task {
                    try? await AppBootManager.shared.startMinimuxer(pairingFile: contents)
                    await MainActor.run { refreshPairingStatus() }
                }
            } catch {
                pairingImportMessage = "Không nhập được tệp ghép nối: \(error.localizedDescription)"
                showingPairingImportResult = true
            }
        }
    }

    private func refreshLoopbackAddress()
    {
        let peer = ConnectionConfig.shared.tunnelPeerIp?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        loopbackAddressText = (!peer.isEmpty && peer.hasPrefix("10.7.")) ? peer : AppConstants.Connection.defaultRemoteServerIP
    }

    // NVD Sideload 1.0 build 7: trang thai tep ghep noi — doc UDID
    // tai cho (khong cham tunnel) de biet file da nhap co dung khong.
    // NVD 1.2 build 10 (muc 5): them trang thai cho hang "Ghep doi
    // tren may nay" (iOS 27+). Tep RP do tu ghep doi tao ra KHONG co
    // khoa UDID (chi co "identifier" dang UUID — build 3 co tinh
    // khong doc) nen khong the doi co UDID moi bao "da ghep doi":
    // chi can tep ghep noi con tren may (hasPairingFile — doc lai tu
    // Documents moi lan mo tab/quay lai foreground, nen trang thai
    // khong mat sau khi mo lai app) thi hien "Da ghep doi — NVD".
    private func refreshPairingStatus()
    {
        if PairingFileManager.shared.hasPairingFile()
        {
            selfPairStatusText = NSLocalizedString("Paired — NVD", comment: "")
        }
        else
        {
            if #available(iOS 27.0, *) {
                selfPairStatusText = NSLocalizedString("iOS 27+: pair in Settings without a computer.", comment: "")
            } else {
                selfPairStatusText = "Chưa ghép đôi. Nhập tệp ghép nối tạo từ máy tính."
            }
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
                                Text(String(format: NSLocalizedString("Could not load the pairing file into the connection (usually because the VPN is off). The file is saved — turn on %@, then tap “Check Connection” in the Manage tab.", comment: ""), RefreshVPNController.currentProvider.displayName))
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
