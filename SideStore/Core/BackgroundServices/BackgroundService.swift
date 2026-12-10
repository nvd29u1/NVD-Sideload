//
//  BackgroundService.swift
//  NVD Sideload
//
//  Created by Magesh K on 15/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import Foundation

public protocol BackgroundService: Sendable {
    var isRunning: Bool { get }
    @discardableResult
    func start() -> Bool
    func stop()
    func prepare() async -> Bool
}

public extension BackgroundService {
    func prepare() async -> Bool { true }
}

public enum BackgroundServiceMode: String, CaseIterable, Sendable {
    case audio
    case location

    public var displayName: String {
        switch self {
        case .audio:
            return "Audio"
        case .location:
            return "Location"
        }
    }

    public var subtitle: String {
        switch self {
        case .audio:
            return "Silent keepalive background audio loop"
        case .location:
            return "Low-power keepalive background location"
        }
    }
}

public final class BackgroundServiceManager: @unchecked Sendable {
    public static var shared: any BackgroundService {
        service(for: UserDefaults.standard.backgroundServiceMode)
    }

    // NVD 1.2 build 22: keepalive CHI duoc bat trong luc dang gia han/cai
    // app (tam thoi, dem tham chieu), tu tat khi xong — ke ca loi/huy.
    // Khong bat khi mo app, khong bat khi vao nen, khong co cong tac tay.
    // (Truoc day bat mac dinh + bat lai moi lan vao nen nen app song
    // 17 tieng ruoi trong nen, ton pin.)
    private static let lock = NSLock()
    private static var temporaryKeepaliveCount = 0

    public static var isTemporaryKeepaliveActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return temporaryKeepaliveCount > 0
    }

    public static var isKeepaliveActive: Bool {
        isTemporaryKeepaliveActive
    }

    /// Bat keepalive tam thoi cho 1 tac vu (gia han/cai). Long nhau duoc
    /// nho dem tham chieu; chi tat khi tac vu cuoi cung goi end.
    public static func beginTemporaryKeepalive() {
        lock.lock()
        temporaryKeepaliveCount += 1
        let first = temporaryKeepaliveCount == 1
        lock.unlock()
        if first && !shared.isRunning {
            _ = shared.start()
        }
    }

    /// Tat keepalive tam thoi cua 1 tac vu. Khi het tac vu dang chay thi
    /// dung han dich vu — ke ca tac vu loi/huy (goi trong defer).
    public static func endTemporaryKeepalive() {
        lock.lock()
        temporaryKeepaliveCount = max(0, temporaryKeepaliveCount - 1)
        let done = temporaryKeepaliveCount == 0
        lock.unlock()
        if done {
            shared.stop()
        }
    }

    public static func service(for mode: BackgroundServiceMode) -> any BackgroundService {
        switch mode {
        case .audio:
            return BackgroundAudioService.shared
        case .location:
            return BackgroundLocationService.shared
        }
    }

    public static func stop() {
        lock.lock()
        temporaryKeepaliveCount = 0
        lock.unlock()
        shared.stop()
    }

    /// NVD 1.2 build 22: khong tu bat keepalive nua — chi tra ve trang
    /// thai keepalive tam thoi hien tai. Moi cho goi cu (mo app, vao
    /// nen, background fetch) deu vo hieu.
    @discardableResult
    public static func ensureBackgroundServicesStarted() -> Bool {
        return shared.isRunning && isTemporaryKeepaliveActive
    }

    private init() {}
}
