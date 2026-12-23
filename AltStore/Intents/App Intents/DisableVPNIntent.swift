//
//  DisableVPNIntent.swift
//  AltStore
//
//  NVD Sideload 1.0 build 5: action Phim tat "Tat VPN" — buoc cuoi cua
//  tu dong hoa 23:00, tat LocalDevVPN sau khi gia han xong de tiet kiem
//  pin. Mo LocalDevVPN len foreground qua OpenURLIntent (giong code bat/tat
//  VPN ngoai hien tai) — buoc nay moi la cho tat chac chan, vi tat VPN
//  tu background (trong action "Gia han ngay") thuong bi iOS chan.
//  Can iOS 18+ (OpenURLIntent); may iOS 16-17 dung tac vu "Mo URL" co san
//  cua Phim tat voi link localdevvpn://disable?scheme=nvdsideload.

import AppIntents
import UIKit

struct DisableVPNIntent: AppIntent
{
    static var title: LocalizedStringResource = "Tắt VPN"
    static var description = IntentDescription("Tắt VPN vòng lặp sau khi NVD Sideload đã gia hạn xong, để tiết kiệm pin.")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & OpensIntent
    {
        RefreshVPNController.shared.clearVPNEnabledByShortcut()
        return .result(opensIntent: OpenURLIntent(RefreshVPNController.currentProvider.disableURL ?? RefreshVPNController.vpnDisableURL))
    }
}
