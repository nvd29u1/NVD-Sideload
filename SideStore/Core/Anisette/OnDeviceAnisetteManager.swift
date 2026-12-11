//
//  OnDeviceAnisetteManager.swift
//  NVD Sideload
//
//  Created by Magesh K on 18/08/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import Foundation
import SideSign

public actor OnDeviceAnisetteManager {
    public static let shared = OnDeviceAnisetteManager()

    private let provider: AnisetteDataManager

    private init() {
        let baseDir: URL?
        if let sharedDir = FileManager.default.altstoreSharedDirectory {
            baseDir = sharedDir.appendingPathComponent(AppConstants.Anisette.hiddenBaseDirectoryName, isDirectory: true)
        } else {
            // NVD 1.2 build 24: doi ten thu muc cu (giu adi.pb, khong phai
            // dang nhap/2FA lai).
            let appSupport = FileManager.default.applicationSupportDirectory
            let oldDir = appSupport.appendingPathComponent(AppConstants.Anisette.previousAppSupportSubdirectory, isDirectory: true)
            let newDir = appSupport.appendingPathComponent(AppConstants.Anisette.appSupportSubdirectory, isDirectory: true)
            // NVD 1.2 build 25: build 24 bo qua buoc doi ten vi
            // AnisetteServersManager da tao san thu muc moi -> ODA tao
            // danh tinh ADI moi, lech voi identifier trong Keychain ->
            // Apple bao -29004. Chuyen dung thu muc .anisette cu (1 lan).
            let fm = FileManager.default
            let hidden = AppConstants.Anisette.hiddenBaseDirectoryName
            let oldHidden = oldDir.appendingPathComponent(hidden, isDirectory: true)
            let newHidden = newDir.appendingPathComponent(hidden, isDirectory: true)
            let flagKey = "nvdODADirMigratedB25"
            if !UserDefaults.standard.bool(forKey: flagKey) {
                if fm.fileExists(atPath: oldHidden.path) {
                    try? fm.createDirectory(at: newDir, withIntermediateDirectories: true)
                    try? fm.removeItem(at: newHidden)
                    try? fm.moveItem(at: oldHidden, to: newHidden)
                }
                UserDefaults.standard.set(true, forKey: flagKey)
            }
            baseDir = newDir
                .appendingPathComponent(AppConstants.Anisette.hiddenBaseDirectoryName, isDirectory: true)
        }
        self.provider = AnisetteDataManager(baseDirectory: baseDir)
    }

    public nonisolated var baseAnisetteDirectory: URL? {
        provider.baseAnisetteDirectory
    }

    public nonisolated var librariesDirectory: URL? {
        provider.libsDir
    }

    public nonisolated var provisioningDirectory: URL? {
        provider.provisioningDir
    }

    public func isReady() async -> Bool {
        provider.isReady()
    }

    public func fetchAnisetteData() async throws -> ALTAnisetteData {
        debugLog("[OnDeviceAnisetteManager] [Fetch] Fetching on-device Anisette headers...")

        let identifierUUID = await AnisetteConfigManager.shared.resolveDeviceIdentifier()

        var headers = await AnisetteConfigManager.shared.makeRequestHeaders()
        // Never inject remote Mac defaults into on-device iOS CoreADI unless explicitly overridden by user:
        // Phase 1 (provisioning + init/complete/2FA) MUST match native iOS `adid` (`detected.clientInfo`),
        // while Phase 2 (`apptokens` + Developer Portal) automatically switches to Mac inside SideSign.
        if UserDefaults.standard.customAnisetteClientInfo?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
            headers.clientInfo = nil
        } else if let rawCI = headers.clientInfo {
            headers.clientInfo = rawCI
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        }
        if UserDefaults.standard.customAnisetteUserAgent?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
            headers.userAgent = nil
        }
        if UserDefaults.standard.customAnisetteRoutingInfo?.isEmpty != false {
            headers.routingInfo = nil
        }

        let sourceURLString = UserDefaults.standard.menuAnisetteList.isEmpty ? AnisetteServersManager.defaultSource : UserDefaults.standard.menuAnisetteList
        let sourceURL = URL(string: sourceURLString) ?? AppConstants.Anisette.defaultODAMetadataURL
        let fallbackURL = AppConstants.Anisette.defaultODAMetadataURL

        let mode = AnisetteMode.remoteODA(sourceURL: sourceURL, fallbackURL: fallbackURL)

        // Pass existingAdiBlob: nil so on-device CoreADI (`Library/adi.pb`, ~445 bytes) stays
        // strictly isolated from remote V3 macOS `Keychain.shared.adiPb` (~651 bytes).
        var (anisetteData, _) = try await provider.fetchAnisetteData(
            mode: mode,
            identifier: identifierUUID,
            existingAdiBlob: nil,
            headers: headers
        )

        if let targetClientInfo = headers.clientInfo, !targetClientInfo.isEmpty, anisetteData.clientInfo.isEmpty {
            anisetteData.clientInfo = targetClientInfo
        }
        if let targetUserAgent = headers.userAgent, !targetUserAgent.isEmpty, anisetteData.userAgent.isEmpty {
            anisetteData.userAgent = targetUserAgent
        }
        if anisetteData.routingInfo.isEmpty {
            anisetteData.routingInfo = (headers.routingInfo?.isEmpty == false ? headers.routingInfo! : "17106176")
        }
        if anisetteData.localUserID.isEmpty || anisetteData.localUserID.contains("0000000000") {
            let devID = anisetteData.deviceID.isEmpty ? identifierUUID.uuidString.uppercased() : anisetteData.deviceID
            anisetteData.localUserID = AnisetteConfigManager.sha256HexUpper(devID)
        }

        debugLog("[OnDeviceAnisetteManager] [Fetch] SUCCESS (On-Device Unicorn TCI): ClientInfo=\(anisetteData.clientInfo), RINFO=\(anisetteData.routingInfo), DeviceID=\(anisetteData.deviceID)")
        return anisetteData
    }
}
