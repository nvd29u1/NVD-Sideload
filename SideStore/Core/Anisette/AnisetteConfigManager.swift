//  AnisetteConfigManager.swift
//  NVD Sideload
//
//  Created by Magesh K on 31/7/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import Foundation
import Darwin
import CryptoKit
import SideSign

public struct DetectedDeviceProfile: Sendable, Equatable {
    public let model: String
    public let osName: String
    public let osVersion: String
    public let buildVersion: String
    public let darwinVersion: String
    public let cfNetworkVersion: String
    public let clientInfo: String
    public let userAgent: String
    public let deviceID: String
    public let localUserID: String
    public let locale: String
    public let timeZone: String
    public let serialNumber: String
}

public struct AnisetteConfig: Codable, Equatable {
    public var clientInfo: String
    public var userAgent: String
    public var customDeviceID: String?
    public var customLocalUserID: String?
    public var customLocale: String?
    public var customTimeZone: String?
    public var customXcodeVersion: String?
    public var customSerialNumber: String?
    public var customRoutingInfo: String?
    
    public init(
        clientInfo: String,
        userAgent: String,
        customDeviceID: String? = nil,
        customLocalUserID: String? = nil,
        customLocale: String? = nil,
        customTimeZone: String? = nil,
        customXcodeVersion: String? = nil,
        customSerialNumber: String? = nil,
        customRoutingInfo: String? = nil
    ) {
        self.clientInfo = clientInfo
        self.userAgent = userAgent
        self.customDeviceID = customDeviceID
        self.customLocalUserID = customLocalUserID
        self.customLocale = customLocale
        self.customTimeZone = customTimeZone
        self.customXcodeVersion = customXcodeVersion
        self.customSerialNumber = customSerialNumber
        self.customRoutingInfo = customRoutingInfo
    }
}

public actor AnisetteConfigManager {
    public static let shared = AnisetteConfigManager()

    // Khi xoay danh tinh moi sau -29004, deviceID/localUserID tuy
    // chinh cu phai bi bo qua, khong thi danh tinh moi van mang
    // deviceID cu da bi Apple tu choi.
    private var ignoreStaleCustomIdentity = false
    public func setIgnoreStaleCustomIdentity(_ value: Bool) {
        ignoreStaleCustomIdentity = value
    }
    
    public nonisolated var anisetteIdentifier: String? {
        get { Keychain.shared.identifier }
        set { Keychain.shared.identifier = newValue }
    }
    
    public nonisolated var anisetteAdiBlob: String? {
        get { Keychain.shared.adiPb }
        set { Keychain.shared.adiPb = newValue }
    }
    
    // Hoc BariStore 1.7.7 (02/01/2027): moi danh tinh Anisette co
    // serial Mac rieng, sinh ngau nhien dang serial Mac tu 2021 va
    // giu nguyen theo danh tinh. Serial dung chung (C02000000000 da
    // bi Apple chan tu 01/01/2027, C02000010000 dung chung nhieu
    // nguoi) de bi chan tiep; serial rieng thi khong. Xoay danh
    // tinh (identifier doi) thi serial doi theo.
    private static let identitySerialKey = "nvdIdentitySerialNumber"
    private static let identitySerialOwnerKey = "nvdIdentitySerialOwner"

    public static func makeIdentitySerialNumber() -> String {
        let alphabet = Array("0123456789CDFGHJKLMNPQRTVWXY")
        return String((0..<10).map { _ in alphabet.randomElement()! })
    }

    /// Serial rieng cua danh tinh hien tai: chua co, thuoc danh
    /// tinh cu, hay van la serial dung chung thi sinh moi va luu.
    public nonisolated func identitySerialNumber() -> String {
        let owner: String = {
            if let stored = anisetteIdentifier, let parsed = UUID(uuidString: stored) {
                return parsed.uuidString.uppercased()
            }
            let generated = UUID()
            anisetteIdentifier = generated.uuidString
            return generated.uuidString.uppercased()
        }()
        let ud = UserDefaults.standard
        if ud.string(forKey: Self.identitySerialOwnerKey) == owner,
           let stored = ud.string(forKey: Self.identitySerialKey),
           !stored.isEmpty, stored != "0",
           stored != "C02000000000", stored != "C02000010000" {
            return stored
        }
        let generated = Self.makeIdentitySerialNumber()
        ud.set(generated, forKey: Self.identitySerialKey)
        ud.set(owner, forKey: Self.identitySerialOwnerKey)
        return generated
    }

    public func resolveDeviceIdentifier() -> UUID {
        if let storedId = anisetteIdentifier, !storedId.isEmpty {
            if let parsed = UUID(uuidString: storedId) {
                return parsed
            }
            if let data = Data(base64Encoded: storedId), data.count == 16 {
                let uuid = data.withUnsafeBytes { UUID(uuid: $0.load(as: uuid_t.self)) }
                return uuid
            }
        }
        let generated = UUID()
        anisetteIdentifier = generated.uuidString
        return generated
    }
    
    private nonisolated var configFileURL: URL {
        let libraryDirectory = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
        return libraryDirectory.appendingPathComponent("anisette-config.json")
    }
    
    private nonisolated var serverHeadersFileURL: URL {
        let libraryDirectory = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first!
        return libraryDirectory.appendingPathComponent("anisette-server-headers.json")
    }
    
    public func saveServerHeaders(_ headers: [String: String]) {
        var existing = loadServerHeaders()
        for (key, val) in headers {
            existing[key] = val
        }
        let encoder = Foundation.JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        if let data = try? encoder.encode(existing) {
            try? data.write(to: serverHeadersFileURL, options: .atomic)
        }
    }
    
    public nonisolated func loadServerHeaders() -> [String: String] {
        if let data = try? Data(contentsOf: serverHeadersFileURL),
           let headers = try? Foundation.JSONDecoder().decode([String: String].self, from: data) {
            return headers
        }
        return [:]
    }
    
    public nonisolated var isOfflineMode: Bool {
        get {
            UserDefaults.standard.isAnisetteOfflineMode
        }
        set {
            UserDefaults.standard.isAnisetteOfflineMode = newValue
        }
    }
    
    public nonisolated static func detectedDeviceProfile(deviceID: String? = nil) -> DetectedDeviceProfile {
        func sysctlString(_ name: String) -> String? {
            var size: Int = 0
            guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 1 else { return nil }
            var buffer = [CChar](repeating: 0, count: size)
            guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
            let value = String(cString: buffer).trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }

        let model = sysctlString("hw.machine") ?? "iPhone15,2"
        #if os(tvOS)
        let osName = "Apple TVOS"
        #elseif os(macOS)
        let osName = "Mac OS X"
        #else
        let osName = "iPhone OS"
        #endif

        let osVersion: String = {
            if let v = sysctlString("kern.osproductversion") { return v }
            let ver = ProcessInfo.processInfo.operatingSystemVersion
            return ver.patchVersion > 0
                ? "\(ver.majorVersion).\(ver.minorVersion).\(ver.patchVersion)"
                : "\(ver.majorVersion).\(ver.minorVersion)"
        }()
        let buildVersion = sysctlString("kern.osversion") ?? "20A362"
        let darwinVersion = sysctlString("kern.osrelease") ?? "22.0.0"
        let cfNetworkVersion = (Bundle(identifier: "com.apple.CFNetwork")?.infoDictionary?["CFBundleVersion"] as? String)
            ?? "1408.0.4"

        let clientInfo = "<\(model)> <\(osName);\(osVersion);\(buildVersion)> <com.apple.AuthKit/1 (com.apple.akd/1.0)>"
        let userAgent = "akd/1.0 CFNetwork/\(cfNetworkVersion) Darwin/\(darwinVersion)"

        let rawLocale = Locale.current.identifier
        let locale = rawLocale.isEmpty ? "en_US" : rawLocale.replacingOccurrences(of: "-", with: "_")
        let timeZone = TimeZone.current.abbreviation() ?? "UTC"

        let resolvedDeviceID: String = {
            if let explicit = deviceID?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
                return explicit.uppercased()
            }
            if let stored = Keychain.shared.identifier?.trimmingCharacters(in: .whitespacesAndNewlines),
               let parsed = UUID(uuidString: stored) {
                return parsed.uuidString.uppercased()
            }
            return ""
        }()
        let resolvedLocalUserID = resolvedDeviceID.isEmpty
            ? ""
            : Data(resolvedDeviceID.utf8).base64EncodedString()

        return DetectedDeviceProfile(
            model: model,
            osName: osName,
            osVersion: osVersion,
            buildVersion: buildVersion,
            darwinVersion: darwinVersion,
            cfNetworkVersion: cfNetworkVersion,
            clientInfo: clientInfo,
            userAgent: userAgent,
            deviceID: resolvedDeviceID,
            localUserID: resolvedLocalUserID,
            locale: locale,
            timeZone: timeZone,
            serialNumber: AppConstants.Anisette.defaultDeviceSerialNumber
        )
    }

    // NVD 1.2 build 6: `useDetectedProfile = false` = duong remote —
    // bo qua gia tri detected (iOS) de giu nguyen header Mac
    // (may chu/default literal build 7) nhu truoc day. Duong remote
    // van chay ca khi ODA dang bat (fallback build 4 khi ODA loi
    // -45061/-45063): neu de detected iOS lot vao header remote thi
    // du lieu Anisette tra ve doi sang dang iOS, doi ca GrandSlam
    // User-Agent dong bo theo — dung luong dang nhap da kiem chung
    // that ngay 5/12. Duong ODA (mac dinh) dung detected nhu
    // lekhanh9 59f880e2.
    public func loadConfig(useDetectedProfile: Bool = true) -> AnisetteConfig {
        let ud = UserDefaults.standard
        let isODA = useDetectedProfile && ud.useOnDeviceAnisette
        let devUUID = resolveDeviceIdentifier().uuidString.uppercased()
        let detected = Self.detectedDeviceProfile(deviceID: devUUID)

        let udClientInfo   = ud.customAnisetteClientInfo
        let udUserAgent    = ud.customAnisetteUserAgent
        let udDeviceID     = ud.customAnisetteDeviceID
        let udLocalUserID  = ud.customAnisetteLocalUserID
        let udLocale       = ud.customAnisetteLocale
        let udTimeZone     = ud.customAnisetteTimeZone
        let udXcodeVersion = ud.customAnisetteXcodeVersion
        let udSerialNumber = ud.customAnisetteSerialNumber
        let udRoutingInfo  = ud.customAnisetteRoutingInfo

        let fileConfig: AnisetteConfig? = {
            guard let data = try? Data(contentsOf: configFileURL),
                  let config = try? Foundation.JSONDecoder().decode(AnisetteConfig.self, from: data) else {
                return nil
            }
            return config
        }()

        let serverHeaders = loadServerHeaders()
        let serverClientInfo = serverHeaders["client_info"] ?? serverHeaders["clientInfo"] ?? serverHeaders["X-MMe-Client-Info"] ?? serverHeaders["X-Mme-Client-Info"]
        let serverUserAgent = serverHeaders["user_agent"] ?? serverHeaders["userAgent"] ?? serverHeaders["User-Agent"]
        let serverRoutingInfo = serverHeaders["X-Apple-I-MD-RINFO"] ?? serverHeaders["routingInfo"] ?? serverHeaders["customRoutingInfo"]

        // NVD 1.2 build 2 (port lekhanh9): thu tu du phong — cau
        // hinh nguoi dung (UserDefaults/file) truoc, header may chu
        // sau, literal mac dinh build 7 cuoi cung. Thu tu nay giu
        // quyen uu tien cho cau hinh nguoi dung dat tay; header may
        // chu chi la du phong khi chua co cau hinh.
        let rawClientInfo = (udClientInfo?.isEmpty == false ? udClientInfo : fileConfig?.clientInfo)
        var resolvedClientInfo = Self.normalizedClientInfo(rawClientInfo)
        if resolvedClientInfo.isEmpty {
            resolvedClientInfo = isODA ? detected.clientInfo : Self.normalizedClientInfo(serverClientInfo)
        }
        if resolvedClientInfo.isEmpty {
            resolvedClientInfo = AppConstants.Anisette.defaultClientInfo
        }

        let rawUserAgent = (udUserAgent?.isEmpty == false ? udUserAgent : fileConfig?.userAgent)?.trimmingCharacters(in: .whitespacesAndNewlines)
        var resolvedUserAgent = rawUserAgent ?? ""
        if resolvedUserAgent.isEmpty {
            resolvedUserAgent = isODA ? detected.userAgent : (serverUserAgent?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        }
        if resolvedUserAgent.isEmpty {
            resolvedUserAgent = AppConstants.Anisette.defaultUserAgent
        }

        let rawDeviceID     = ignoreStaleCustomIdentity ? nil : (udDeviceID?.isEmpty == false ? udDeviceID : fileConfig?.customDeviceID)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawLocalUserID  = ignoreStaleCustomIdentity ? nil : (udLocalUserID?.isEmpty == false ? udLocalUserID : fileConfig?.customLocalUserID)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawLocale       = (udLocale?.isEmpty == false ? udLocale : fileConfig?.customLocale)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawTimeZone     = (udTimeZone?.isEmpty == false ? udTimeZone : fileConfig?.customTimeZone)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedXcode   = (udXcodeVersion?.isEmpty == false ? udXcodeVersion : fileConfig?.customXcodeVersion)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawSerialNumber = (udSerialNumber?.isEmpty == false ? udSerialNumber : fileConfig?.customSerialNumber)?.trimmingCharacters(in: .whitespacesAndNewlines)

        let resolvedDeviceID     = (rawDeviceID?.isEmpty == false) ? rawDeviceID : (isODA ? detected.deviceID : nil)
        let resolvedLocalUserID  = (rawLocalUserID?.isEmpty == false) ? rawLocalUserID : (isODA ? detected.localUserID : nil)
        let resolvedLocale       = (rawLocale?.isEmpty == false) ? rawLocale : (isODA ? detected.locale : nil)
        let resolvedTimeZone     = (rawTimeZone?.isEmpty == false) ? rawTimeZone : (isODA ? detected.timeZone : nil)
        let resolvedSerialNumberRaw = (rawSerialNumber?.isEmpty == false) ? rawSerialNumber : (isODA ? detected.serialNumber : nil)
        // Tu 01/01/2027 Apple tra -20970 cho moi dang nhap gui serial
        // C02000000000 (SideInstaller 2.7.5). Hoc BariStore: serial
        // dung chung (ke ca C02000010000 cua build 54-56) deu doi
        // sang serial rieng cua danh tinh; chi giu serial nguoi dung
        // tu dat khac hai gia tri dung chung do.
        let resolvedSerialNumber: String? = {
            guard let raw = resolvedSerialNumberRaw, !raw.isEmpty,
                  raw != "0", raw != "C02000000000", raw != "C02000010000" else {
                return identitySerialNumber()
            }
            return raw
        }()

        let rawRoutingInfo = (udRoutingInfo?.isEmpty == false ? udRoutingInfo : fileConfig?.customRoutingInfo)?.trimmingCharacters(in: .whitespacesAndNewlines)
        // NVD 1.2 build 6: duong ODA de routingInfo trong (nil) nhu
        // lekhanh9 — CoreADI tu quyet; duong remote giu mac dinh
        // "33883392" cua build 2 (sua loi -80045).
        let resolvedRoutingInfo: String? = {
            if let rawRoutingInfo, !rawRoutingInfo.isEmpty { return rawRoutingInfo }
            if isODA { return nil }
            if let server = serverRoutingInfo?.trimmingCharacters(in: .whitespacesAndNewlines), !server.isEmpty { return server }
            return "33883392"
        }()

        return AnisetteConfig(
            clientInfo: resolvedClientInfo,
            userAgent: resolvedUserAgent,
            customDeviceID: resolvedDeviceID,
            customLocalUserID: resolvedLocalUserID,
            customLocale: resolvedLocale,
            customTimeZone: resolvedTimeZone,
            customXcodeVersion: resolvedXcode,
            customSerialNumber: resolvedSerialNumber,
            customRoutingInfo: resolvedRoutingInfo
        )
    }

    /// Cat khoang trang, gop dong vo tinh xuong dong, va chuan hoa
    /// client info (port lekhanh9, da cung hoa cho build 7).
    ///
    /// NVD 1.2 build 2 — BAO VE BUILD 7: Apple tra 503 voi header
    /// X-Mme-Client-Info chua "macOS;" tu 20/11/2026, phai la
    /// "Mac OS X;". Ham nay viet lai moi token "macOS;" thanh
    /// "Mac OS X;"; neu sau do van con "macOS" o dang khac thi tra
    /// ve chuoi trong de ben goi roi ve nguon du phong tiep theo
    /// (cuoi cung la literal mac dinh build 7). Nho vay khong
    /// duong nao trong loadConfig co the tra ra header chua
    /// "macOS;".
    public static func normalizedClientInfo(_ clientInfo: String?) -> String {
        guard let clientInfo = clientInfo else { return "" }
        var trimmed = clientInfo
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        if trimmed.isEmpty {
            return ""
        }
        if trimmed.contains("com.apple.dt.Xcode") {
            trimmed = trimmed.replacingOccurrences(of: "com.apple.dt.Xcode", with: "com.apple.akd")
        }
        if trimmed.range(of: "macOS;", options: .caseInsensitive) != nil {
            trimmed = trimmed.replacingOccurrences(of: "macOS;", with: "Mac OS X;", options: .caseInsensitive)
        }
        if trimmed.range(of: "macOS", options: .caseInsensitive) != nil {
            return ""
        }
        return trimmed
    }

    // NVD 1.2 build 6: `forRemote = true` = duong lay Anisette tu
    // may chu — bo qua gia tri detected (iOS) de giu nguyen header
    // Mac nhu truoc day (xem loadConfig).
    public func makeRequestHeaders(forRemote: Bool = false) -> AnisetteRequestHeaders {
        let config = loadConfig(useDetectedProfile: !forRemote)
        // NVD 1.2 build 2 (port lekhanh9, sua loi -80045): luon
        // dien deviceID/localUserID/routingInfo (truoc day chi dien
        // khi nguoi dung dat tay). deviceID mac dinh la UUID thiet
        // bi da luu (chu hoa); localUserID mac dinh la base64 cua
        // deviceID; routingInfo mac dinh "33883392".
        let resolvedDevID = (config.customDeviceID?.isEmpty == false ? config.customDeviceID : nil) ?? resolveDeviceIdentifier().uuidString.uppercased()
        let resolvedLU = (config.customLocalUserID?.isEmpty == false ? config.customLocalUserID : nil) ?? Data(resolvedDevID.utf8).base64EncodedString()
        let resolvedRinfo = (config.customRoutingInfo?.isEmpty == false ? config.customRoutingInfo : nil) ?? "33883392"
        return AnisetteRequestHeaders().with {
            $0.clientInfo = config.clientInfo.isEmpty ? AppConstants.Anisette.defaultClientInfo : config.clientInfo
            $0.userAgent  = config.userAgent.isEmpty ? AppConstants.Anisette.defaultUserAgent : config.userAgent
            $0.deviceID = resolvedDevID
            $0.localUserID = resolvedLU
            $0.routingInfo = resolvedRinfo
            if let loc = config.customLocale, !loc.isEmpty { $0.locale = loc }
            if let tz = config.customTimeZone, !tz.isEmpty { $0.timeZone = tz }
            // Danh tinh cap khong co so serial bi Apple tu choi
            // gan het (-29004); luon gui serial khi cap danh tinh
            // moi (SideInstaller 2.7.3), va la serial rieng cua
            // danh tinh thay vi serial dung chung (BariStore).
            let serial = config.customSerialNumber?.trimmingCharacters(in: .whitespacesAndNewlines)
            $0.serialNumber = (serial?.isEmpty == false && serial != "0" && serial != "C02000000000" && serial != "C02000010000") ? serial! : identitySerialNumber()
        }
    }

    public static func sha256HexUpper(_ value: String) -> String {
        let digest = SHA256.hash(data: Data(value.utf8))
        return digest.map { String(format: "%02X", $0) }.joined()
    }

    public func resolvedXcodeVersion() async -> String {
        return loadConfig().customXcodeVersion ?? "26.0 (26A242)"
    }
    
    public func saveConfig(_ config: AnisetteConfig) {
        let encoder = Foundation.JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        if let data = try? encoder.encode(config) {
            try? data.write(to: configFileURL, options: .atomic)
        }
        let ud = UserDefaults.standard
        ud.customAnisetteClientInfo   = config.clientInfo
        ud.customAnisetteUserAgent    = config.userAgent
        ud.customAnisetteDeviceID     = config.customDeviceID
        ud.customAnisetteLocalUserID  = config.customLocalUserID
        ud.customAnisetteLocale       = config.customLocale
        ud.customAnisetteTimeZone     = config.customTimeZone
        ud.customAnisetteXcodeVersion = config.customXcodeVersion
        ud.customAnisetteSerialNumber = config.customSerialNumber
        ud.customAnisetteRoutingInfo  = config.customRoutingInfo
    }
    
    public func importFromFile(url: URL) throws -> AnisetteConfig {
        let data = try Data(contentsOf: url)
        
        // Flexible decoding supporting both camelCase and snake_case
        let config: AnisetteConfig
        if let direct = try? Foundation.JSONDecoder().decode(AnisetteConfig.self, from: data) {
            config = direct
        } else {
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            guard let json = json else {
                throw NSError(domain: "AnisetteConfigManager", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid JSON format."])
            }
            
            let clientInfo = (json["clientInfo"] as? String) ?? (json["client_info"] as? String)
            let userAgent = (json["userAgent"] as? String) ?? (json["user_agent"] as? String)
            
            let customDeviceID = (json["customDeviceID"] as? String) ?? (json["custom_device_id"] as? String) ?? (json["deviceUniqueIdentifier"] as? String)
            let customLocalUserID = (json["customLocalUserID"] as? String) ?? (json["custom_local_user_id"] as? String) ?? (json["localUserID"] as? String)
            let customLocale = (json["customLocale"] as? String) ?? (json["custom_locale"] as? String) ?? (json["locale"] as? String)
            let customTimeZone = (json["customTimeZone"] as? String) ?? (json["custom_time_zone"] as? String) ?? (json["timeZone"] as? String)
            
            let customSerialNumber = (json["customSerialNumber"] as? String) ?? (json["custom_serial_number"] as? String) ?? (json["serialNumber"] as? String)
            let customRoutingInfo = (json["customRoutingInfo"] as? String) ?? (json["custom_routing_info"] as? String) ?? (json["routingInfo"] as? String)
            let customXcodeVersion = (json["customXcodeVersion"] as? String) ?? (json["custom_xcode_version"] as? String) ?? (json["xcodeVersion"] as? String)
            
            guard let finalClientInfo = clientInfo, !finalClientInfo.isEmpty,
                  let finalUserAgent = userAgent, !finalUserAgent.isEmpty else {
                throw NSError(domain: "AnisetteConfigManager", code: -2, userInfo: [NSLocalizedDescriptionKey: "Missing or empty required keys (clientInfo, userAgent)."])
            }
            
            config = AnisetteConfig(
                clientInfo: finalClientInfo,
                userAgent: finalUserAgent,
                customDeviceID: customDeviceID,
                customLocalUserID: customLocalUserID,
                customLocale: customLocale,
                customTimeZone: customTimeZone,
                customXcodeVersion: customXcodeVersion,
                customSerialNumber: customSerialNumber,
                customRoutingInfo: customRoutingInfo
            )
        }
        
        saveConfig(config)
        return config
    }
    
    public func exportConfigData() -> Data? {
        let config = loadConfig()
        let encoder = Foundation.JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        return try? encoder.encode(config)
    }
    
    @discardableResult
    public nonisolated func resetToDefaults() -> AnisetteConfig {
        let ud = UserDefaults.standard
        ud.customAnisetteClientInfo   = nil
        ud.customAnisetteUserAgent    = nil
        ud.customAnisetteDeviceID     = nil
        ud.customAnisetteLocalUserID  = nil
        ud.customAnisetteLocale       = nil
        ud.customAnisetteTimeZone     = nil
        ud.customAnisetteXcodeVersion = nil
        ud.customAnisetteSerialNumber = nil
        ud.customAnisetteRoutingInfo  = nil
        deleteConfigFile()

        if ud.useOnDeviceAnisette {
            let detected = Self.detectedDeviceProfile()
            return AnisetteConfig(
                clientInfo: detected.clientInfo,
                userAgent: detected.userAgent,
                customDeviceID: detected.deviceID.isEmpty ? nil : detected.deviceID,
                customLocalUserID: detected.localUserID.isEmpty ? nil : detected.localUserID,
                customLocale: detected.locale,
                customTimeZone: detected.timeZone,
                customSerialNumber: identitySerialNumber()
            )
        }

        // NVD 1.2 build 2 (port lekhanh9): khi dat lai mac dinh,
        // giu header may chu da luu lam du phong truoc khi roi ve
        // literal mac dinh build 7.
        let serverHeaders = loadServerHeaders()
        let serverClientInfo = serverHeaders["client_info"] ?? serverHeaders["clientInfo"] ?? serverHeaders["X-MMe-Client-Info"] ?? serverHeaders["X-Mme-Client-Info"]
        let serverUserAgent = serverHeaders["user_agent"] ?? serverHeaders["userAgent"] ?? serverHeaders["User-Agent"]

        let fallbackCI = Self.normalizedClientInfo(serverClientInfo)
        let resolvedCI = fallbackCI.isEmpty ? AppConstants.Anisette.defaultClientInfo : fallbackCI
        let fallbackUA = serverUserAgent?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedUA = fallbackUA.isEmpty ? AppConstants.Anisette.defaultUserAgent : fallbackUA

        let config = AnisetteConfig(
            clientInfo: resolvedCI,
            userAgent: resolvedUA
        )
        return config
    }
    
    public nonisolated func deleteConfigFile() {
        try? FileManager.default.removeItem(at: configFileURL)
    }
    
    public nonisolated func hasConfigFile() -> Bool {
        return FileManager.default.fileExists(atPath: configFileURL.path)
    }
}
