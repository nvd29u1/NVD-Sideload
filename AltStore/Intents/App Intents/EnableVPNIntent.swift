//
//  EnableVPNIntent.swift
//  AltStore
//
//  NVD Sideload 1.0 build 5: action Phim tat "Bat VPN" — bat LocalDevVPN
//  de tu dong hoa 23:00 co the gia han khi app khong mo duoc VPN tu nen.
//  iOS khong cho app bat VPN tu background (chi mo duoc app khac khi app
//  dang mo), nen buoc nay phai chay qua tu dong hoa Phim tat: action mo
//  LocalDevVPN len foreground qua OpenURLIntent (giong code bat/tat VPN
//  ngoai hien tai). Can iOS 18+ (OpenURLIntent); may iOS 16-17 dung tac vu
//  "Mo URL" co san cua Phim tat voi link localdevvpn://enable?scheme=nvdsideload.
//  File .shortcut cai 1 cham KHONG lam duoc tren may nay (file .shortcut
//  phai do Apple ky) — anh tao tu dong hoa theo huong dan trong tab Quan ly.

import AppIntents
import UIKit

struct EnableVPNIntent: AppIntent
{
    static var title: LocalizedStringResource = "Bật VPN"
    static var description = IntentDescription("Bật VPN vòng lặp để NVD Sideload kết nối với thiết bị và gia hạn ứng dụng.")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & OpensIntent
    {
        // Ghi dau: VPN do tu dong hoa bat — luot gia han sau do se tat
        // (xem RefreshVPNController.endVPNIfEnabledByShortcut).
        RefreshVPNController.shared.noteVPNEnabledByShortcut()
        return .result(opensIntent: OpenURLIntent(RefreshVPNController.currentProvider.enableURL ?? RefreshVPNController.vpnEnableURL))
    }
}
