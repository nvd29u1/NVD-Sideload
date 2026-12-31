//
//  NVDAnisetteSettings.swift
//  NVD Sideload
//
//  NVD Sideload 1.0 build 4: muc Anisette DON GIAN trong tab Cai dat
//  (1 hang, khong phai muc ky thuat sau da bo).
//  - Tu dong (mac dinh): dung server Anisette da kiem chung
//    https://mac-ani.jkcoxson.com + header `Mac OS X;`.
//    "Anisette cua iLoader" KHONG co endpoint cong khai nao: iLoader
//    (tool sideload PC) chi cho nguoi dung tu chon server (mac dinh
//    cua no la ani.sidestore.io, giao thuc v3) — khong co URL rieng
//    cua iLoader de dung lam mac dinh, nen KHONG bia URL; tu dong giu
//    server da kiem chung.
//  - Tuy chon: nguoi dung chon server trong danh sach (preset + danh
//    sach cuc bo) hoac nhap URL tuy chinh; chi doi server khi anh tu
//    chon — che do tu dong hoat dong ngay khong can cham gi.
//  Cai dat luu qua menuAnisetteURL san co (AnisetteProvider.fetchRemote
//  bat dau failover tu URL nay) nen khong doi duong lay Anisette.
//

import Foundation

enum NVDAnisetteSettings
{
    enum Mode: String
    {
        case automatic
        case custom
    }

    private static let modeKey = "nvdAnisetteMode"

    /// Server mac dinh da kiem chung (giong AppConstants).
    static var defaultServerURL: String { AppConstants.Anisette.Servers.defaultServerURL }

    static var mode: Mode
    {
        get
        {
            guard let raw = UserDefaults.standard.string(forKey: modeKey),
                  let mode = Mode(rawValue: raw) else { return .automatic }
            return mode
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: modeKey) }
    }

    /// URL server dang dung: tu dong -> server mac dinh; tuy chon -> URL da chon.
    static var currentServerURL: String
    {
        mode == .automatic ? defaultServerURL : UserDefaults.standard.menuAnisetteURL
    }

    /// Chuoi hien o hang Anisette: "Tu dong" hoac host cua server tuy chon.
    static var modeDisplayString: String
    {
        switch mode
        {
        case .automatic:
            return NSLocalizedString("Automatic", comment: "")
        case .custom:
            return URL(string: UserDefaults.standard.menuAnisetteURL)?.host ?? UserDefaults.standard.menuAnisetteURL
        }
    }

    /// Danh sach server Anisette du phong (hoc ∞Sideload, REPORT.md
    /// §8.2 — 6 server giong het). Chi gom server da kiem chung:
    /// - 5 server dau: kiem chung bang curl ngay 7/12 09:55 tu may
    ///   nay — GET / tra 200 + du lieu Anisette that (header
    ///   X-Apple-I-MD, trang "Anisette Status" voi lillq).
    /// - NVD 1.2 build 24: bo 2 server cua du an goc (IPA khong chua ten
    ///   du an goc).
    /// Mac dinh van mac-ani.jkcoxson.com (anh da chot jcoxson).
    /// - NVD 1.2 build 34: them ani.zeejb.com (mang ZeeNode, Anisette
    ///   tren Mac that) o vi tri thu hai sau mac dinh. Kiem chung
    ///   27/12/2026: GET https://ani.zeejb.com/ tra 200 JSON header
    ///   Anisette cung dang mac-ani (X-Apple-I-MD, X-Mme-Device-Id...),
    ///   http chuyen huong sang https. Luc kiem chung backend bao
    ///   fallback-iloader, chua co bang chung tot hon mac-ani nen
    ///   khong doi mac dinh.
    static let fallbackServers: [AnisetteServerItem] = [
        AnisetteServerItem(name: "Mac Anisette (mặc định)", address: "https://mac-ani.jkcoxson.com"),
        AnisetteServerItem(name: "Anisette ZeeNode (Mac thật)", address: "https://ani.zeejb.com"),
        AnisetteServerItem(name: "Anisette jkcoxson", address: "https://ani.jkcoxson.com"),
        AnisetteServerItem(name: "Anisette lillq", address: "https://anisette.lillq.me"),
        AnisetteServerItem(name: "Anisette npeg", address: "https://ani.npeg.us"),
    ]

    /// Cac server cho picker: preset da biet + danh sach cuc bo (khu trung theo dia chi).
    static func knownServers() async -> [AnisetteServerItem]
    {
        var servers: [AnisetteServerItem] = fallbackServers
        let local = await AnisetteServersManager.shared.loadLocalServers()
        for item in local where !servers.contains(where: { $0.address == item.address })
        {
            servers.append(item)
        }
        return servers
    }

    /// Dat che do + server. Tu dong: tra menuAnisetteURL ve mac dinh.
    /// Tuy chon: them server vao danh sach cuc bo (neu chua co) roi dat
    /// menuAnisetteURL — fetchRemote se failover tu URL nay.
    static func apply(mode: Mode, serverAddress: String?) async
    {
        self.mode = mode
        switch mode
        {
        case .automatic:
            UserDefaults.standard.menuAnisetteURL = defaultServerURL
        case .custom:
            guard let address = serverAddress, !address.isEmpty else { return }
            var items = await AnisetteServersManager.shared.loadLocalServers()
            if !items.contains(where: { $0.address == address })
            {
                items.append(AnisetteServerItem(name: URL(string: address)?.host ?? address, address: address))
                await AnisetteServersManager.shared.saveLocalServers(items)
            }
            UserDefaults.standard.menuAnisetteURL = address
        }
    }

    /// Build 49: mot may chu Anisette duy nhat o Quan ly dung chung
    /// gia han / Ky .p12 / Tai IPA. Dat dong bo (khong can danh sach
    /// cuc bo) de moi cong cu doc cung currentServerURL.
    static func setSharedServer(address: String)
    {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == defaultServerURL
        {
            mode = .automatic
            UserDefaults.standard.menuAnisetteURL = defaultServerURL
        }
        else
        {
            mode = .custom
            UserDefaults.standard.menuAnisetteURL = trimmed
        }
    }

    /// Di tru may chu rieng cua tab Tai IPA (key AnisetteServerURL cu)
    /// sang cho chung mot lan, roi xoa key cu.
    static func migrateLegacyDownloadServer(_ legacy: String)
    {
        let trimmed = legacy.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if mode == .automatic && trimmed != defaultServerURL
        {
            setSharedServer(address: trimmed)
        }
    }

    /// Dam bao ca danh sach du phong luon co trong danh sach cuc bo:
    /// danh sach nay rong tren may moi cai (khong con nguon dong bo
    /// tu xa) thi fetchRemote se nem noServersConfigured khi can
    /// fallback remote. Goi idempotent khi mo tab Cai dat (va tu
    /// fetchRemote neu danh sach rong) — chi ghi cac dia chi chua co,
    /// va giu nguyen menuAnisetteURL cua nguoi dung (saveLocalServers
    /// tu dat lai URL khi URL hien tai khong nam trong danh sach).
    static func ensureFallbackServersPresent() async
    {
        var items = await AnisetteServersManager.shared.loadLocalServers()
        let missing = fallbackServers.filter { fallback in
            !items.contains(where: { $0.address == fallback.address })
        }
        guard !missing.isEmpty else { return }
        let currentURL = UserDefaults.standard.menuAnisetteURL
        // Giu dung thu tu du phong da dinh (build 34: ZeeNode thu hai
        // sau mac dinh) thay vi chen may chu moi len dau danh sach;
        // may chu tuy chinh cua nguoi dung giu o cuoi.
        let custom = items.filter { item in
            !fallbackServers.contains(where: { $0.address == item.address })
        }
        items = fallbackServers + custom
        await AnisetteServersManager.shared.saveLocalServers(items)
        UserDefaults.standard.menuAnisetteURL = currentURL
    }
}
