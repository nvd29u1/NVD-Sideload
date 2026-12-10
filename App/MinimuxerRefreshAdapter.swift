import Foundation

/// ĐIỂM NỐI M5 — adapter gia hạn 1 app qua minimuxer + SideSign, chỉ biên dịch
/// khi SPM đã nối 2 thư viện.
/// Nối thật 10/12 (xem /tmp/m7-symbols.md): gia hạn = ký lại IPA đã lưu bằng
/// `NVDSideSignSigningAdapter.signIPA` (SideSign pipeline, M4) rồi cài qua
/// `NVDMinimuxerInstallAdapter.installSignedIPA` (minimuxer sendIpaAfc +
/// installIpa). Không có engine gia hạn riêng trong minimuxer/SideSign —
/// adapter này chỉ ghép 2 adapter đã nối sẵn lại với nhau.
/// Hạn mới: tài khoản miễn phí +7 ngày, trả phí +365 ngày (theo đúng
/// InstallUseCase.signAndInstall đã kiểm chứng My Apps hiện 7 NGÀY).
/// Chưa nối xong thì makeIfAvailable() trả nil và RefreshUseCase trả lỗi
/// .refreshNotLinked phân biệt được — không crash, không log lặng.
#if canImport(Minimuxer)
import Minimuxer

/// Adapter gia hạn — ký lại IPA đã lưu bằng cert trên máy (SideSign) rồi cài
/// qua tunnel minimuxer. Chỉ lo 1 app; thứ tự/tuần tự/NVD-cuối-cùng nằm ở
/// NVDRefreshUseCase (Core), không nằm ở đây.
final class NVDMinimuxerRefreshAdapter: NVDRefreshGateway {
    private let signing: NVDSigningService
    private let installGateway: NVDInstallGateway
    private let log = NVDDiagnosticsLog.shared

    init(signing: NVDSigningService, installGateway: NVDInstallGateway) {
        self.signing = signing
        self.installGateway = installGateway
    }

    static func makeIfAvailable() -> NVDRefreshGateway? {
        // Cần cả tunnel minimuxer đã start (M2) lẫn signing SideSign (M4);
        // thiếu 1 trong 2 thì trả nil để RefreshUseCase báo .refreshNotLinked.
        // (NVDSideSignSigningAdapter.makeIfAvailable() trả nil khi SideSign
        // chưa nối — xem nhánh #else trong SideSignAuthAdapter.swift.)
        guard Minimuxer.shared.core.isPairingFileLoaded,
              let signing = NVDSideSignSigningAdapter.makeIfAvailable(),
              let installGateway = NVDMinimuxerInstallAdapter.makeIfAvailable() else {
            NVDDiagnosticsLog.shared.log(.refresh,
                "gia hạn: thiếu minimuxer đã start hoặc signing SideSign — gateway = nil")
            return nil
        }
        return NVDMinimuxerRefreshAdapter(signing: signing, installGateway: installGateway)
    }

    func refreshApp(
        _ app: NVDInstalledApp,
        certificate: NVDCertificateInfo,
        account: NVDAppleAccount,
        teamID: String,
        udid: String,
        signedIPAURL: URL
    ) async throws -> Date {
        // ĐIỂM NỐI ĐÃ KIỂM CHỨNG: ký lại IPA đã lưu (kể cả IPA đã ký trước đó —
        // pipeline signIPA giải nén rồi ký lại từ đầu) rồi cài qua tunnel.
        // - App chứa extension (vd NVD Sideload): signIPA tự xử lý từng
        //   extension (mỗi extension 1 App ID + 1 profile) — xem SigningAdapter.
        // - Lỗi ký -> NVDRefreshError.refreshFailed qua UseCase;
        //   thiếu IPA -> UseCase đã chặn trước bằng .missingSignedIPA.
        let resignedURL = try await signing.signIPA(
            at: signedIPAURL, certificate: certificate, account: account,
            teamID: teamID, udid: udid)
        try await installGateway.installSignedIPA(
            at: resignedURL, bundleIdentifier: app.bundleIdentifier)
        log.log(.refresh, "Đã gia hạn \(app.bundleIdentifier) (ký lại + cài qua tunnel)")
        let days = account.isFreeAccount ? 7 : 365
        return Date().addingTimeInterval(TimeInterval(days * 86400))
    }
}

#else

/// Chưa nối minimuxer/SideSign (skeleton / VM Linux): không có gateway gia hạn thật.
/// RefreshUseCase nhận gateway = nil và trả lỗi .refreshNotLinked
/// phân biệt được — app vẫn mở, vẫn xem log, không crash.
enum NVDMinimuxerRefreshAdapter {
    static func makeIfAvailable() -> NVDRefreshGateway? { nil }
}

#endif
