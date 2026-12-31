#if os(iOS)
import Foundation

/// Build 49: Ký .p12 dùng CHUNG tệp ghép nối Remote Pairing với NVD
/// Sideload (PairingFileManager, Documents/PairingFile_RemoteRP.plist).
/// Một chỗ nhập/ghép đôi duy nhất ở tab Quản lý; tab Ký không còn màn
/// ghép nối riêng. Tệp cũ rp_pairing_file.plist của bản cấy đầu tiên
/// được di trú sang chỗ chung nếu chỗ chung chưa có.
enum DeviceLink {
    static var pairingFile: URL { PairingFileManager.shared.pairingFileURL(for: .rppairing) }
    private static var legacyPairingFile: URL { SignPaths.support.appendingPathComponent("rp_pairing_file.plist") }

    static var isPaired: Bool {
        migrateLegacyPairingFileIfNeeded()
        return FileManager.default.fileExists(atPath: pairingFile.path)
    }

    private static func migrateLegacyPairingFileIfNeeded() {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: pairingFile.path),
              fm.fileExists(atPath: legacyPairingFile.path) else { return }
        do {
            try fm.copyItem(at: legacyPairingFile, to: pairingFile)
            PairingFileManager.shared.persistedActiveProtocol = .rppairing
            PairingFileManager.shared.preferredProtocol = .rppairing
            UserDefaults.standard.isPairingReset = false
        } catch {
            debugLog("[PairingFile] Legacy sign pairing migration failed: \(error)")
        }
    }

    static func check(address: String, port: Int) async throws -> String {
        _ = isPaired
        return try await Task.detached(priority: .userInitiated) {
            var out = [CChar](repeating: 0, count: 256)
            var err = [CChar](repeating: 0, count: 512)
            let rc = sayo_idev_check(DeviceLink.pairingFile.path, address, UInt16(clamping: port), &out, out.count, &err, err.count)
            if rc != 0 { throw SayoError(String(cString: err)) }
            return String(cString: out)
        }.value
    }

    final class ProgressBox {
        let fn: (Int, String) -> Void
        init(_ fn: @escaping (Int, String) -> Void) { self.fn = fn }
    }

    /// Uploads and installs the IPA through the tunnel; `progress` gets (percent, stage).
    static func install(ipa: URL, address: String, port: Int, progress: @escaping (Int, String) -> Void) async throws {
        guard isPaired else { throw SayoError(L("Pair this iPhone first in the Manage tab")) }
        let box = ProgressBox(progress)
        try await Task.detached(priority: .userInitiated) {
            let ctx = Unmanaged.passRetained(box).toOpaque()
            defer { Unmanaged<ProgressBox>.fromOpaque(ctx).release() }
            var err = [CChar](repeating: 0, count: 512)
            let cb: sayo_idev_progress_cb = { pct, stage, ctx in
                guard let ctx = ctx else { return }
                let b = Unmanaged<ProgressBox>.fromOpaque(ctx).takeUnretainedValue()
                let s = stage.map { String(cString: $0) } ?? ""
                DispatchQueue.main.async { b.fn(Int(pct), s) }
            }
            let rc = sayo_idev_install(DeviceLink.pairingFile.path, address, UInt16(clamping: port), ipa.path, cb, ctx, &err, err.count)
            if rc != 0 { throw SayoError(String(cString: err)) }
        }.value
    }
}
#endif
