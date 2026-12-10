//
//  AppShortcuts.swift
//  AltStore
//
//  Created by Riley Testut on 8/23/22.
//  Copyright © 2022 Riley Testut. All rights reserved.
//

import AppIntents

@available(iOS 17, tvOS 17, *)
public struct ShortcutsProvider: AppShortcutsProvider
{
    public static var appShortcuts: [AppShortcut] {
        // NVD Sideload 1.0 build 5: 2 action VPN ("Bat VPN", "Tat VPN")
        // KHONG dang ky o day — AppShortcutsProvider doi literal
        // AppShortcut(...) (metadata extractor khong doc duoc dang
        // xay mang co dieu kien, run 7 loi "Expected an 'AppShortcut'
        // initialization call" o ExtractAppIntentsMetadata).
        // 2 action VPN la AppIntent doc lap (EnableVPNIntent/
        // DisableVPNIntent, co title + description), van hien trong
        // app Phim tat (tim "NVD Sideload" -> chon "Bat VPN" /
        // "Tat VPN") tren iOS 18+, an tren iOS 16-17 nho
        // @available(iOS 18) cua intent. "Gia han ngay" (iOS 17+)
        // + Install IPA giu nguyen.
        AppShortcut(intent: RefreshAllAppsIntent(),
                    phrases: [
                        "Gia hạn app với \(.applicationName)",
                        "Gia hạn tất cả app với \(.applicationName)",
                    ],
                    shortTitle: "Gia hạn ngay",
                    systemImageName: "arrow.triangle.2.circlepath")

        AppShortcut(intent: InstallIPAIntent(),
                    phrases: [
                        "Install IPA with \(.applicationName)",
                        "Install an IPA with \(.applicationName)",
                    ],
                    shortTitle: "Install IPA",
                    systemImageName: "square.and.arrow.down")
    }
    
    public static var shortcutTileColor: ShortcutTileColor {
        return .teal
    }
}
