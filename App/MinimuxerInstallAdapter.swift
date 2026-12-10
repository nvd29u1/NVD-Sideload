import Foundation

/// ĐIỂM NỐI M4 — adapter cài app qua minimuxer tunnel, chỉ biên dịch khi
/// SPM đã nối minimuxer.
/// Symbol thật đã kiểm chứng 10/12 (xem /tmp/m7-symbols.md):
/// - `Minimuxer.shared.core.sendIpaAfc(bundleId:ipaBytes:) async throws`
///   + `installIpa(bundleId:) async throws` (MinimuxerAPI, MinimuxerApi.swift;
///   MinimuxerImpl chuyển tiếp xuống gateway). Đúng 2 bước code cũ dùng để cài:
///   SendAppOperation gọi sendIpaAfc, InstallAppOperation gọi installIPA.
/// - `MinimuxerAPI.isPairingFileLoaded` (sync) để makeIfAvailable kiểm tra
///   gateway đã start ở M2 chưa — chưa start thì trả nil, InstallUseCase báo
///   .noInstallGateway.
/// CHƯA NỐI ĐƯỢC: `isAppInstalled` — KHÔNG có API public nào trong minimuxer
/// để hỏi máy "app này đã cài chưa" (chỉ có error case `.lookupApps` nội bộ,
/// không có method nào dùng instproxy). Giữ stub throw lỗi mô tả rõ; bước sau
/// cần hoặc thêm API lookup vào fork minimuxer, hoặc xác minh bằng cách khác
/// (vd mở URL scheme của app). InstallUseCase map mọi lỗi ở đây thành
/// .verificationFailed nên app không crash.
#if canImport(Minimuxer)
import Minimuxer

/// Lỗi nội bộ khi không kiểm tra được trạng thái installed — minimuxer chưa
/// có API public cho việc này (xem ghi chú trên).
private struct NVDInstallCheckUnavailable: Error {
    let bundleIdentifier: String
}

/// Adapter cài app qua minimuxer — chỉ lo cài đặt, không chạm UDID/pairing
/// (đường UDID/pairing nằm ở NVDMinimuxerGatewayAdapter + DeviceService, M2).
final class NVDMinimuxerInstallAdapter: NVDInstallGateway {
    private let log = NVDDiagnosticsLog.shared

    static func makeIfAvailable() -> NVDInstallGateway? {
        guard Minimuxer.shared.core.isPairingFileLoaded else {
            NVDDiagnosticsLog.shared.log(.tunnel,
                "cài: minimuxer chưa start (chưa có pairing file) — gateway = nil")
            return nil
        }
        return NVDMinimuxerInstallAdapter()
    }

    func installSignedIPA(at signedIPAURL: URL, bundleIdentifier: String) async throws {
        // ĐIỂM NỐI ĐÃ KIỂM CHỨNG: sendIpaAfc + installIpa (y hệt code cũ).
        let ipaBytes = try Data(contentsOf: signedIPAURL, options: .mappedIfSafe)
        do {
            try await Minimuxer.shared.core.sendIpaAfc(
                bundleId: bundleIdentifier, ipaBytes: ipaBytes)
            try await Minimuxer.shared.core.installIpa(bundleId: bundleIdentifier)
        } catch {
            log.log(.tunnel, "installSignedIPA \(bundleIdentifier) lỗi: \(error)")
            throw error
        }
    }

    func isAppInstalled(bundleIdentifier: String) async throws -> Bool {
        // CHƯA NỐI ĐƯỢC: minimuxer không có API public để hỏi trạng thái
        // installed (xem ghi chú đầu file). InstallUseCase map lỗi này thành
        // .verificationFailed(bundleIdentifier:) — không crash, không báo sai.
        log.log(.tunnel,
            "isAppInstalled \(bundleIdentifier): minimuxer chưa có API public kiểm tra installed")
        throw NVDInstallCheckUnavailable(bundleIdentifier: bundleIdentifier)
    }
}

#else

/// Chưa nối minimuxer (skeleton / VM Linux): không có gateway cài thật.
/// InstallUseCase nhận gateway = nil và trả lỗi .noInstallGateway
/// phân biệt được — app vẫn mở, vẫn xem log, không crash.
enum NVDMinimuxerInstallAdapter {
    static func makeIfAvailable() -> NVDInstallGateway? { nil }
}

#endif
