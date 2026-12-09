//
//  MinimuxerWrapper.swift
//
//  Created by Magesh K on 22/02/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import Foundation
import Network
import Minimuxer
import MinimuxerCommon
import Combine

public var selectedGatewayBackendCache: GatewayBackend = .idevice
public var remotePairingPortCache: UInt16 = AppConstants.Minimuxer.remotePairingPort
public var deviceProbeTimeoutCache: Int = AppConstants.Minimuxer.defaultTCPProbeTimeoutMs

public func syncMinimuxerBackendFromUserDefaults() {
    let raw = UserDefaults.standard.minimuxerGatewayBackend
    selectedGatewayBackendCache = GatewayBackend(rawValue: raw) ?? .idevice

    let overridePort = UserDefaults.standard.remotePairingPortOverride
    if overridePort > 0 && overridePort <= 65535 {
        remotePairingPortCache = UInt16(overridePort)
    } else {
        let lastDiscovered = UserDefaults.standard.lastDiscoveredRemotePairingPort
        if lastDiscovered > 0 && lastDiscovered <= 65535 {
            remotePairingPortCache = UInt16(lastDiscovered)
        } else {
            remotePairingPortCache = AppConstants.Minimuxer.remotePairingPort
        }
    }

    let overrideTimeout = UserDefaults.standard.deviceProbeTimeoutOverride
    if overrideTimeout > 0 {
        deviceProbeTimeoutCache = overrideTimeout
    } else {
        deviceProbeTimeoutCache = AppConstants.Minimuxer.defaultTCPProbeTimeoutMs
    }

    minimuxer.set(MinimuxerParams(
        backend: selectedGatewayBackendCache,
        remotePairingPort: remotePairingPortCache,
        deviceProbeTimeout: deviceProbeTimeoutCache
    ))
}

var minimuxer: any MinimuxerFacade {
    Minimuxer.shared
}

func minimuxerPairingProtocol() -> PairingProtocol {
    minimuxer.core.pairingFileType
}

var ddiMountPath: String {
    FileManager.default.documentsDirectory.absoluteString
}

private func resolveDiscoveredRemotePairingPort() async -> UInt16? {
    guard UserDefaults.standard.isAutoRetryRemotePairingPortEnabled else {
        return nil
    }
    let overridePort = UserDefaults.standard.remotePairingPortOverride
    if overridePort > 0 && overridePort <= 65535 {
        return UInt16(overridePort)
    }
    if let resolved = await BonjourDiscoveryManager.resolveFirstService(
        ofType: AppConstants.Minimuxer.remotePairingDaemonServiceType,
        timeout: AppConstants.Bonjour.defaultDiscoveryTimeout,
        isPreferredCandidate: { res in
            res.interfaces.contains { $0.name == "lo0" || $0.name.hasPrefix("lo") }
        }
    ) {
        debugLog("[NVDSideload] Discovered RemotePairing port via Bonjour: \(resolved.port)")
        UserDefaults.standard.lastDiscoveredRemotePairingPort = Int(resolved.port)
        return resolved.port
    }
    return nil
}

private var lastRemotePairingPortResolveTime: Date = .distantPast
private var activeRemotePairingPortResolveTask: Task<UInt16?, Never>?

private func resolveDiscoveredRemotePairingPortThrottled() async -> UInt16? {
    let overridePort = UserDefaults.standard.remotePairingPortOverride
    if overridePort > 0 && overridePort <= 65535 {
        return UInt16(overridePort)
    }

    let now = Date()
    guard now.timeIntervalSince(lastRemotePairingPortResolveTime) > 5.0 else {
        return nil
    }

    if let inFlight = activeRemotePairingPortResolveTask {
        return await inFlight.value
    }

    let task = Task<UInt16?, Never> {
        defer {
            activeRemotePairingPortResolveTask = nil
            lastRemotePairingPortResolveTime = Date()
        }
        return await resolveDiscoveredRemotePairingPort()
    }
    activeRemotePairingPortResolveTask = task
    return await task.value
}

private func isRetriableRemotePairingError(_ error: Error) -> Bool {
    if let minErr = error as? MinimuxerError {
        switch minErr {
        case .noDevice, .notReachable:
            return true
        default:
            return false
        }
    }
    if let opErr = error as? OperationError {
        switch opErr {
        case .noDevice, .notReachable, .unknownUDID:
            return true
        default:
            return false
        }
    }
    return true
}

// NVD 1.1 build 8: LocalDevVPN default peer fallback (upstream #1466).
// LocalDevVPN changed its address model in 08/2026 to /32 (tunnel 10.7.1.1/32,
// peer 10.7.0.1/32), which breaks minimuxer auto-discovery of the tunnel peer
// on iOS 16: no peer is ever derived, the device endpoint stays nil and
// fetchUDID fails with noDevice/DeviceEndpointNotInitialized. LocalDevVPN is a
// loopback reflector and lockdownd listens at its documented default peer
// 10.7.0.1:62078, so that IP is the fallback candidate.
// Fallback-only: applied only when the connection mode is the local VPN,
// auto-discovery found no reachable peer, and the user has NOT set a peer
// override of their own in Connection Config. A user override always wins,
// stays user-editable, and clearing it re-enables this fallback. The override
// persists (UserDefaults "TunnelOverridePeerIp") so the next endpoint refresh
// — e.g. when the VPN comes up — picks it up too. Needs proper testing.
//
// NVD 1.2 build 5: Wi-Fi-IP peer fallback — bước 2 của cùng fallback trên.
// 10.7.0.1 (bước 1) vẫn không tới được trên máy test: utun /32 chỉ route
// chính nó (10.7.1.1), không có route tới 10.7.0.1 nên probe cổng lockdownd
// luôn thất bại — override có cũng như không. Địa chỉ Wi-Fi của chính máy
// (en0) là địa chỉ duy nhất trong app có thể trả lời lockdownd khi bật đồng
// bộ qua Wi-Fi. Chỉ đổi override khi probe thật sự tới được địa chỉ Wi-Fi
// và 10.7.0.1 đã xác nhận không tới được — probe không được thì giữ nguyên,
// không đổi gì thêm. Không động vào override do người dùng tự đặt khác
// 10.7.0.1. Minimuxer vẫn tự probe lại override mới trước khi đặt endpoint
// nên bước này không thể làm hỏng trạng thái đang chạy.
func applyLocalDevVPNPeerFallbackIfNeeded() async -> Bool {
    guard ConnectionConfig.shared.useLocalVPN else { return false }

    var changed = false
    let currentOverride = ConnectionConfig.shared.overrideTunnelPeerIp.trimmingCharacters(in: .whitespacesAndNewlines)

    // Bước 1 (build 8): chưa có override + không dò được peer -> mặc định 10.7.0.1.
    if currentOverride.isEmpty && ConnectionConfig.shared.tunnelPeerReachable == false {
        debugLog("[NVDSideload] No reachable tunnel peer discovered (LocalDevVPN /32, see #1466); falling back to default peer 10.7.0.1")
        ConnectionConfig.shared.overrideTunnelPeerIp = "10.7.0.1"
        changed = true
    }

    // Bước 2 (build 5): override đang là 10.7.0.1 nhưng vẫn không tới được.
    if ConnectionConfig.shared.overrideTunnelPeerIp.trimmingCharacters(in: .whitespacesAndNewlines) == "10.7.0.1" {
        let port = minimuxer.gateway.servicePort
        let timeout = deviceProbeTimeoutCache
        let wifiIp = Minimuxer.shared.network.activeInterfaces.first(where: { $0.name == "en0" })?.ip ?? ""
        if !wifiIp.isEmpty, !wifiIp.hasPrefix("169.254."), wifiIp != "10.7.0.1",
           !NetworkUtils.testTCP(ip: "10.7.0.1", port: port, timeoutMs: timeout),
           NetworkUtils.testTCP(ip: wifiIp, port: port, timeoutMs: timeout) {
            debugLog("[NVDSideload] Default peer 10.7.0.1 unreachable, Wi-Fi IP \(wifiIp) answers lockdownd; using it as override peer")
            ConnectionConfig.shared.overrideTunnelPeerIp = wifiIp
            changed = true
        }
    }

    if changed {
        // Re-bind so minimuxer re-reads the override and refreshes the endpoint.
        await bindConnectionConfig()
    }
    return changed
}

func isDeviceUnreachableError(_ error: Error) -> Bool {
    if let minErr = error as? MinimuxerError {
        switch minErr {
        case .noDevice, .invalidVPN, .notReachable:
            return true
        default:
            return false
        }
    }
    if let opErr = error as? OperationError {
        switch opErr {
        case .noDevice, .invalidVPN, .notReachable:
            return true
        default:
            return false
        }
    }
    return false
}

private func withRemotePairingRetry<T>(_ operation: () async throws -> T) async throws -> T {
    do {
        return try await operation()
    } catch {
        guard UserDefaults.standard.isAutoRetryRemotePairingPortEnabled,
              minimuxer.gateway.pairingFileType == .rppairing,
              isRetriableRemotePairingError(error) else 
        {
            throw error
        }

        if let newPort = await resolveDiscoveredRemotePairingPortThrottled(), newPort != remotePairingPortCache {
            debugLog("[NVDSideload] Operation failed with retriable error (\(error)), updating RemotePairing port from \(remotePairingPortCache) -> \(newPort) and retrying...")
            remotePairingPortCache = newPort
            minimuxer.set(MinimuxerParams(remotePairingPort: newPort))
            return try await operation()
        }
        throw error
    }
}

public var minimuxerStatusPublisher: AnyPublisher<Result<Bool, Error>, Never> {
    minimuxer.core.statusPublisher
        .map { result in
            result.mapError { $0 as Error }
        }
        .eraseToAnyPublisher()
}

func bindConnectionConfig() async {
    defer { debugLog("[NVDSideload] bindTunnelConfig() completed") }

    debugLog("[NVDSideload] bindTunnelConfig() invoked")
    let config = ConnectionConfig.shared
    let configBinding = ConnectionConfigBinding(
        setTunnelIfaceIp: { value in Task { @MainActor in config.tunnelIfaceIp = value } },
        setTunnelPeerIp: { value in Task { @MainActor in config.tunnelPeerIp = value } },
        setTunnelPeerSubnetMask: { value in Task { @MainActor in config.tunnelPeerSubnetMask = value } },
        setTunnelPeerReachable: { value in Task { @MainActor in config.tunnelPeerReachable = value } },
        setTunnelIfaceSubnetMask: { value in Task { @MainActor in config.tunnelIfaceSubnetMask = value } },
        getRemoteServerIp: { config.remoteServerIp },
        setRemoteReachable: { value in Task { @MainActor in config.remoteReachable = value } },
        getOverrideTunnelPeerIp: { config.overrideTunnelPeerIp },
        setOverrideTunnelPeerReachable: { value in Task { @MainActor in config.overrideTunnelPeerReachable = value } },
        getConnectionMode: { config.useLocalVPN ? .localVPN : .remoteServer },
        resolveServicePort: { failed in
            guard UserDefaults.standard.isAutoRetryRemotePairingPortEnabled else {
                return failed
            }
            switch failed.protocolType {
                case .rppairing:
                    if let discovered = await resolveDiscoveredRemotePairingPort() {
                        remotePairingPortCache = discovered
                        minimuxer.set(MinimuxerParams(remotePairingPort: discovered))
                        return ServicePort(protocolType: .rppairing, port: discovered)
                    }
                    return failed
                case .lockdown:
                    return ServicePort(protocolType: .lockdown, port: AppConstants.Minimuxer.lockdowndPort)
                case .unknown:
                    return failed
            }
        }
    )
    await minimuxer.core.bindConnectionConfig(configBinding)
}

func getDeviceConnectionMode() async -> DeviceConnectionMode {
    return await minimuxer.core.getConnectionMode()
}

public func isMinimuxerReady() async -> Result<Bool, MinimuxerError> {
    let isEnabled = CellularRefreshManager.shared.isEnabled
    // NVD 1.2 build 1 (Xarber §4.4): bo qua kiem tra Wi-Fi khi tunnel
    // LocalDevVPN dang mo — hotspot/airplane-mode loopback van toi duoc
    // thiet bi khi khong co Wi-Fi. Chi thay doi bao cao readiness, khong
    // cham discovery/peer (khong sua FetchUDID).
    let isTunnelUp = Minimuxer.shared.network.activeInterfaces.contains(where: { $0.name.lowercased().hasPrefix("utun") && $0.ip.hasPrefix("10.7.") })
    return await minimuxer.core.isReady(withNetworkCheck: !isEnabled && !isTunnelUp)
}

public func ensureMinimuxerReady() async throws {
    if CellularRefreshManager.shared.isEnabled && UserDefaults.standard.enableEMPforWireguard {
        throw OperationError.invalidVPN(
            reason: "WireGuard VPN is not supported with Cellular Refresh because iOS pauses the WireGuard tunnel when cellular data is toggled off."
        )
    }
    // NVD 1.1 build 9: the readiness check + LocalDevVPN /32 fallback below
    // used to run only when cellular refresh was OFF (build 8 guard). The test
    // device has cellular refresh ON, so ensureMinimuxerReady() returned
    // immediately on the real "Can thao tac" path (DeviceRegistrationFlow ->
    // safeFetchUDID -> ensureMinimuxerReady -> fetchUDID) and the 10.7.0.1
    // fallback never fired. isMinimuxerReady() already adapts its network
    // check to the cellular flag (withNetworkCheck: !isEnabled), so running
    // the check in both cases is safe; the EMProxy+cellular throw above stays.
    do {
        try await withRemotePairingRetry {
            if case .failure(let error) = await isMinimuxerReady() {
                throw error.asOperationError
            }
        }
    } catch {
        // NVD 1.0 build 12: LocalDevVPN /32 fallback — discovery found no
        // reachable tunnel peer; try the default peer 10.7.0.1 once, rồi
        // bind lại + kiểm tra lại một lần nữa dù fallback có đổi gì hay
        // không: lần refresh này minimuxer tự dò peer Wi-Fi (en0), nên
        // chỉ cần bind lại là endpoint có thể đã được đặt qua Wi-Fi
        // (vd vừa bật đồng bộ qua Wi-Fi, hoặc IP Wi-Fi vừa đổi DHCP).
        if isDeviceUnreachableError(error) {
            let _ = await applyLocalDevVPNPeerFallbackIfNeeded()
            await bindConnectionConfig()
            try await withRemotePairingRetry {
                if case .failure(let error) = await isMinimuxerReady() {
                    throw error.asOperationError
                }
            }
        } else {
            throw error
        }
    }
}

extension MinimuxerError {
    var asOperationError: OperationError {
        switch self {
        case .noDevice(let reason):             return .noDevice(reason: reason)
        case .noConnection(let reason):         return .noConnection(reason: reason)
        case .notReachable(let reason):         return .notReachable(reason: reason)
        case .noVPN(let reason):                return .noVPN(reason: reason)
        case .invalidVPN(let reason):           return .invalidVPN(reason: reason)
        case .invalidPairing(_, let reason):    return .invalidPairingFile(reason: reason)
        case .notStarted(let reason):           return .minimuxerNotStarted(reason: reason)
        case .pairingNotLoaded(let reason):            return .pairingNotComplete(reason: reason)
        case .connectionModeNotConfigured(let reason): return .invalidParameters(reason)
        default:                                       return .invalidParameters(self.description)
        }
    }
}

func reinitializePairingData(pairingFile: String) async throws {
    defer { debugLog("[NVDSideload] reinitializePairingData(pairingFile) completed") }
    #if targetEnvironment(simulator)
    debugLog("[NVDSideload] reinitializePairingData(pairingFile) is no-op on simulator")
    #else
    debugLog("[NVDSideload] reinitializePairingData(pairingFile) invoked")
    try await withRemotePairingRetry {
        try await minimuxer.core.reinitializePairingData(pairingFile: pairingFile)
    }
    #endif
}

func minimuxerStart(_ pairingFile: String, preferred: PairingProtocol? = nil) async throws {
    defer { debugLog("[NVDSideload] minimuxerStart(pairingFile) completed") }
    #if targetEnvironment(simulator)
    debugLog("[NVDSideload] minimuxerStart(pairingFile) is no-op on simulator")
    await bindConnectionConfig()
    await minimuxer.network.start()
    #else
    await bindConnectionConfig()
    debugLog("[NVDSideload] minimuxerStart(pairingFile) invoked")
    try await withRemotePairingRetry {
        try await minimuxer.core.start(pairingFile: pairingFile, mountPath: ddiMountPath, preferred: preferred)
    }
    #endif
}

func minimuxerStop() async throws {
    defer { debugLog("[NVDSideload] minimuxerStop() completed") }
    #if targetEnvironment(simulator)
    debugLog("[NVDSideload] minimuxerStop() is no-op on simulator")
    #else
    debugLog("[NVDSideload] minimuxerStop() invoked")
    try await minimuxer.core.stop()
    #endif
}

func installProvisioningProfiles(_ profileData: Data) async throws {
    defer { debugLog("[NVDSideload] installProvisioningProfiles(profileData) completed") }
    #if targetEnvironment(simulator)
    debugLog("[NVDSideload] installProvisioningProfiles(profileData) is no-op on simulator")
    #else
    debugLog("[NVDSideload] installProvisioningProfiles(profileData) invoked")
    try await withRemotePairingRetry {
        try await minimuxer.core.installProvisioningProfile(profile: profileData)
    }
    #endif
}

func removeProvisioningProfile(_ id: String) async throws {
    defer { debugLog("[NVDSideload] removeProvisioningProfile(id) completed") }
    #if targetEnvironment(simulator)
    debugLog("[NVDSideload] removeProvisioningProfile(id) is no-op on simulator")
    #else
    debugLog("[NVDSideload] removeProvisioningProfile(id) invoked")
    try await withRemotePairingRetry {
        try await minimuxer.core.removeProvisioningProfile(id: id)
    }
    #endif
}

func removeApp(_ bundleId: String) async throws {
    defer { debugLog("[NVDSideload] removeApp(bundleId) completed") }
    #if targetEnvironment(simulator)
    debugLog("[NVDSideload] removeApp(bundleId) is no-op on simulator")
    #else
    debugLog("[NVDSideload] removeApp(bundleId) invoked")
    try await withRemotePairingRetry {
        try await minimuxer.core.removeApp(bundleId: bundleId)
    }
    #endif
}

func sendIpaAfc(_ bundleId: String, _ rawBytes: Data) async throws {
    defer { debugLog("[NVDSideload] sendIpaAfc(bundleId, rawBytes) completed") }
    #if targetEnvironment(simulator)
    debugLog("[NVDSideload] sendIpaAfc(bundleId, rawBytes) is no-op on simulator")
    #else
    debugLog("[NVDSideload] sendIpaAfc(bundleId, rawBytes) invoked")
    try await withRemotePairingRetry {
        try await minimuxer.core.sendIpaAfc(bundleId: bundleId, ipaBytes: rawBytes)
    }
    #endif
}

func sendAppBundleAfc(_ bundleId: String, at appURL: URL) async throws {
    defer { debugLog("[NVDSideload] sendAppBundleAfc(bundleId, appURL) completed") }
    #if targetEnvironment(simulator)
    debugLog("[NVDSideload] sendAppBundleAfc(bundleId, appURL) is no-op on simulator")
    #else
    debugLog("[NVDSideload] sendAppBundleAfc(bundleId, appURL) invoked")
    try await withRemotePairingRetry {
        try await minimuxer.core.sendAppBundleAfc(bundleId: bundleId, appURL: appURL)
    }
    #endif
}

func installIPA(_ bundleId: String) async throws {
    defer { debugLog("[NVDSideload] installIPA(bundleId) completed") }
    #if targetEnvironment(simulator)
    debugLog("[NVDSideload] installIPA(bundleId) is no-op on simulator")
    #else
    debugLog("[NVDSideload] installIPA(bundleId) invoked")
    try await withRemotePairingRetry {
        try await minimuxer.core.installIpa(bundleId: bundleId)
    }
    #endif
}

func installAppBundle(_ bundleId: String, appName: String) async throws {
    defer { debugLog("[NVDSideload] installAppBundle(bundleId, appName) completed") }
    #if targetEnvironment(simulator)
    debugLog("[NVDSideload] installAppBundle(bundleId, appName) is no-op on simulator")
    #else
    debugLog("[NVDSideload] installAppBundle(bundleId, appName) invoked")
    try await withRemotePairingRetry {
        try await minimuxer.core.installAppBundle(bundleId: bundleId, appName: appName)
    }
    #endif
}

@discardableResult
func fetchUDID(forceLive: Bool = false) async throws -> String {
    defer { debugLog("[NVDSideload] fetchUDID() completed") }
    #if targetEnvironment(simulator)
    debugLog("[NVDSideload] fetchUDID() is no-op on simulator")
    return "00008030-001234567890ABCD"
    
    #else
    // NVD 1.2 build 5: cache chi duoc dung khi dung dang UDID that.
    // Gia tri sai dang (vd ma phien RP dang UUID con sot tu build 2)
    // thi validatedCachedUDID() xoa ngay va tra nil de fetch live lai
    // — khong bao gio dung ma sai de dang ky thiet bi hay ky lai.
    if !forceLive, let cachedUDID = NVDDeviceUDIDResolver.validatedCachedUDID() {
        debugLog("[NVDSideload] fetchUDID() returning cached UDID from Keychain: \(cachedUDID)")
        return cachedUDID
    }
    debugLog("[NVDSideload] fetchUDID() invoked (forceLive: \(forceLive))")
    return try await withRemotePairingRetry {
        let udid = try await minimuxer.core.fetchUDID()
        guard !udid.isEmpty else {
            throw OperationError.unknownUDID(reason: "Minimuxer returned empty UDID.")
        }
        // NVD 1.2 build 5: chi luu cache khi dung dang that — khong
        // de gia tri la nao lam ban cache cho lan sau. Gia tri live
        // tu lockdownd van tra ve nhu cu (lockdownd la nguon dung).
        if NVDDeviceUDIDResolver.isRealUDIDFormat(udid) {
            Keychain.shared.deviceUDID = udid
        } else {
            debugLog("[NVDSideload] fetchUDID() live UDID sai dang, khong luu cache.")
        }
        return udid
    }
    #endif
}

@discardableResult
func safeFetchUDID(forceLive: Bool = false) async throws -> String {
    try await ensureMinimuxerReady()
    return try await fetchUDID(forceLive: forceLive)
}

func debugApp(_ appId: String) async throws {
    defer { debugLog("[NVDSideload] debugApp(appId) completed") }
    #if targetEnvironment(simulator)
    debugLog("[NVDSideload] debugApp(appId) is no-op on simulator")
    #else
    debugLog("[NVDSideload] debugApp(appId) invoked")
    try await withRemotePairingRetry {
        try await minimuxer.core.debugApp(appId: appId)
    }
    #endif
}

func safeDebugApp(_ appId: String) async throws {
    try await ensureMinimuxerReady()
    try await debugApp(appId)
}

func attachDebugger(_ pid: UInt32) async throws {
    defer { debugLog("[NVDSideload] attachDebugger(pid) completed") }
    #if targetEnvironment(simulator)
    debugLog("[NVDSideload] attachDebugger(pid) is no-op on simulator")
    #else
    debugLog("[NVDSideload] attachDebugger(pid) invoked")
    try await withRemotePairingRetry {
        try await minimuxer.core.attachDebugger(pid: pid)
    }
    #endif
}

func safeAttachDebugger(_ pid: UInt32) async throws {
    try await ensureMinimuxerReady()
    try await attachDebugger(pid)
}

func dumpProfiles(_ docsPath: String, mode: ProfileDumpMode = .zip) async throws -> String {
    defer { debugLog("[NVDSideload] dumpProfiles(docsPath) completed") }
    #if targetEnvironment(simulator)
    debugLog("[NVDSideload] dumpProfiles(docsPath) is no-op on simulator")
    return ""
    #else
    debugLog("[NVDSideload] dumpProfiles(docsPath) invoked")
    return try await withRemotePairingRetry {
        try await minimuxer.core.dumpProfiles(docsPath: docsPath, mode: mode)
    }
    #endif
}

func safeDumpProfiles(_ docsPath: String, mode: ProfileDumpMode = .zip) async throws -> String {
    try await ensureMinimuxerReady()
    return try await dumpProfiles(docsPath, mode: mode)
}

func minimuxerSetLogging(_ enabled: Bool) {
    defer { debugLog("[NVDSideload] minimuxerSetLogging(enabled) completed") }
    debugLog("[NVDSideload] minimuxerSetLogging(enabled) invoked")
    #if !targetEnvironment(simulator)
    minimuxer.core.setLogging(enabled)
    #endif
}

public func minimuxerGetDeviceProbeTimeout() -> Int {
    #if targetEnvironment(simulator)
    return deviceProbeTimeoutCache
    #else
    return minimuxer.core.deviceProbeTimeout
    #endif
}

public func minimuxerSetDeviceProbeTimeout(_ timeoutMs: Int) {
    defer { debugLog("[NVDSideload] minimuxerSetDeviceProbeTimeout(\(timeoutMs)) completed") }
    debugLog("[NVDSideload] minimuxerSetDeviceProbeTimeout(\(timeoutMs)) invoked")
    deviceProbeTimeoutCache = timeoutMs
    UserDefaults.standard.deviceProbeTimeoutOverride = (timeoutMs == AppConstants.Minimuxer.defaultTCPProbeTimeoutMs) ? 0 : timeoutMs
    #if !targetEnvironment(simulator)
    minimuxer.set(MinimuxerParams(deviceProbeTimeout: timeoutMs))
    #endif
}

extension Result {
    var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }
}

func minimuxerSwitchPairingProtocol(to proto: PairingProtocol) async throws {
    defer { debugLog("[NVDSideload] minimuxerSwitchPairingProtocol(.\(proto)) completed") }
    debugLog("[NVDSideload] minimuxerSwitchPairingProtocol(.\(proto)) invoked")
    PairingFileManager.shared.persistedActiveProtocol = proto
    #if !targetEnvironment(simulator)
    try await withRemotePairingRetry {
        debugLog("[NVDSideload] switchPairingProtocol(to: \(proto.rawValue)) entered")
        guard let pf = PairingFileManager.shared.fetchPairingFile(for: proto) else {
            throw MinimuxerError.pairingNotLoaded("Missing pairing file for \(proto.rawValue)")
        }
        try await minimuxerStop()
        try await AppBootManager.shared.startMinimuxer(pairingFile: pf)
    }
    #endif
}

public struct MinimuxerPairedDevice: Codable, Sendable {
    public let name: String
    public let model: String
    public let pairingFilePath: String
    
    public init(name: String, model: String, pairingFilePath: String) {
        self.name = name
        self.model = model
        self.pairingFilePath = pairingFilePath
    }
}

public final class WirelessPairWrapper {
    public static let shared = WirelessPairWrapper()
    
    private init() {}
    
    public var onPinReceived: ((String) -> Void)? {
        get {
            #if !targetEnvironment(simulator)
            return minimuxer.wirelessPair.onPinReceived
            #else
            return nil
            #endif
        }
        set {
            #if !targetEnvironment(simulator)
            minimuxer.wirelessPair.onPinReceived = newValue
            #endif
        }
    }
    
    public var onReadyToPair: ((String, Int) -> Void)? {
        get {
            #if !targetEnvironment(simulator)
            return minimuxer.wirelessPair.onReadyToPair
            #else
            return nil
            #endif
        }
        set {
            #if !targetEnvironment(simulator)
            minimuxer.wirelessPair.onReadyToPair = newValue
            #endif
        }
    }
    
    public var onRequestPin: ((@escaping (String) -> Void) -> Void)? {
        get {
            #if !targetEnvironment(simulator)
            return minimuxer.wirelessPair.onRequestPin
            #else
            return nil
            #endif
        }
        set {
            #if !targetEnvironment(simulator)
            minimuxer.wirelessPair.onRequestPin = newValue
            #endif
        }
    }
    
    // NVD Sideload 1.0 build 15: start() them hostName/hostModel tuy chon
    // (mac dinh nhu cu) de man ghep doi tren may nay quang ba ten
    // "NVD Sideload" — muc trong Cai dat se hien "Ghep doi voi
    // NVD Sideload" thay vi ten cu. Khong doi hanh vi cu khi
    // khong truyen tham so.
    public func start(
        hostName: String = AppConstants.Minimuxer.defaultHostName,
        hostModel: String = AppConstants.Minimuxer.defaultHostModel,
        outPath: String,
        resolveFileName: (@Sendable (String, String) -> String)? = nil,
        completion: @escaping (Result<MinimuxerPairedDevice, Error>) -> Void
    ) {
        debugLog("[WirelessPairWrapper] start(hostName: '\(hostName)', outPath: '\(outPath)')")
        #if !targetEnvironment(simulator)
        minimuxer.wirelessPair.start(hostName: hostName, hostModel: hostModel, outPath: outPath, resolveFileName: resolveFileName) { result in
            debugLog("[WirelessPairWrapper] start callback received: result=\(result)")
            switch result {
            case .success(let device):
                completion(.success(MinimuxerPairedDevice(
                    name: device.name,
                    model: device.model,
                    pairingFilePath: device.pairingFilePath
                )))
            case .failure(let error):
                completion(.failure(error))
            }
        }
        #else
        completion(.failure(OperationError.invalidParameters("Wireless pairing is not supported on simulator.")))
        #endif
    }

    public func trigger(
        targetIp: String,
        targetPort: UInt16,
        hostName: String = AppConstants.Minimuxer.defaultHostName,
        hostModel: String = AppConstants.Minimuxer.defaultHostModel,
        outPath: String,
        resolveFileName: (@Sendable (String, String) -> String)? = nil,
        completion: @escaping (Result<MinimuxerPairedDevice, Error>) -> Void
    ) {
        debugLog("[WirelessPairWrapper] trigger(targetIp: '\(targetIp)', targetPort: \(targetPort), hostName: '\(hostName)', hostModel: '\(hostModel)', outPath: '\(outPath)')")
        #if !targetEnvironment(simulator)
        minimuxer.wirelessPair.trigger(
            targetIp: targetIp,
            targetPort: targetPort,
            hostName: hostName,
            hostModel: hostModel,
            outPath: outPath,
            resolveFileName: resolveFileName
        ) { result in
            debugLog("[WirelessPairWrapper] trigger callback received: result=\(result)")
            switch result {
            case .success(let device):
                completion(.success(MinimuxerPairedDevice(
                    name: device.name,
                    model: device.model,
                    pairingFilePath: device.pairingFilePath
                )))
            case .failure(let error):
                completion(.failure(error))
            }
        }
        #else
        completion(.failure(OperationError.invalidParameters("Wireless pairing is not supported on simulator.")))
        #endif
    }
    
    public func stop() {
        debugLog("[WirelessPairWrapper] stop() invoked")
        #if !targetEnvironment(simulator)
        minimuxer.wirelessPair.stop()
        #endif
    }
}

let wirelessPairing = WirelessPairWrapper.shared
