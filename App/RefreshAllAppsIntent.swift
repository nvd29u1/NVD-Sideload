import AppIntents
import Foundation

/// App Intent "Gia hạn ngay" (M5) — automation Phím tắt của anh gọi đúng tên này.
/// Automation 23:55 đã chốt (04:48 10/12/2026): kiểm tra Wi-Fi (đếm mục trong
/// Chi tiết mạng < 1 thì báo mất Wi-Fi, dừng) → Kết nối LocalDevVPN → Đợi 5s
/// → Kết nối lại → Đợi 5s → **Gia hạn ngay** → Đợi 5s → Ngắt kết nối VPN →
/// Đợi 5s → thông báo thành công → Ngắt kết nối lần nữa.
///
/// Khác biệt đã sửa so với build 9 cũ (theo hướng B đã chốt + chẩn đoán §28):
/// - Intent chạy tuần tự 1 nhóm, NVD Sideload cuối cùng — giữ NVD trong danh
///   sách gia hạn, KHÔNG tách ra.
/// - Chờ VPN tối đa 5 giây, không có VPN thì fail nhanh `.noVPN` (không dò
///   peer Wi-Fi nhiều vòng, không đốt hết ngân sách 27 giây).
/// - Lỗi UDID trả `.noUDID` nguyên vẹn, KHÔNG dịch thành lỗi VPN.
/// - Continuation LUÔN resume: nhánh `guard` không bao giờ `return` trơ —
///   mọi đường đi đều resume với kết quả hoặc lỗi thật (do/catch).
/// - Hết ngân sách 27 giây: đặt `presentsFinishedNotification = true` rồi xin
///   tiếp tục ở foreground trong do/catch — `CancellationError` bị nuốt,
///   KHÔNG ném ra Shortcuts.
struct NVDRefreshAllAppsIntent: AppIntent {
    static var title: LocalizedStringResource = "Gia hạn ngay"
    static var description = IntentDescription(
        "Gia hạn tất cả app đã cài, kể cả NVD Sideload. Chạy ngầm, chỉ hiện thông báo khi xong.")

    /// Không mở app khi chạy — chạy ngầm như bản gốc (§28 đã đối chiếu).
    static var openAppWhenRun: Bool = false

    /// Ngân sách Intent: 27 giây. Để lại 1 giây dự phòng.
    private static let intentDeadlineSeconds: TimeInterval = 26

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let report: NVDRefreshReport
        do {
            report = try await runWithDeadline()
        } catch let error as NVDRefreshError where error == .selfRefreshPendingForeground {
            // Dự phòng: NVD chưa gia hạn xong trong ngân sách — hẹn mở app.
            return .result(dialog: IntentDialog(stringLiteral: error.userMessage))
        } catch let error as NVDRefreshError {
            // Lỗi chặn toàn bộ (noVPN / noUDID / noAccount / noCertificate /
            // refreshNotLinked): hiện dialog, KHÔNG throw ra Shortcuts.
            return .result(dialog: IntentDialog(stringLiteral: error.userMessage))
        } catch {
            return .result(dialog: IntentDialog(
                stringLiteral: "Gia hạn thất bại: \(error.localizedDescription)"))
        }
        return .result(dialog: IntentDialog(stringLiteral: report.summaryDialog))
    }

    /// Chạy gia hạn với deadline 26 giây. Hết deadline thì CHỈ DỪNG CHỜ —
    /// task gia hạn (detached) VẪN CHẠY TIẾP ở nền, không bị hủy (đúng cơ
    /// chế bản gốc §28: hết ngân sách thì xin tiếp tục ở foreground,
    /// operation vẫn chạy, thông báo hoàn tất đã lên lịch từ lúc bắt đầu
    /// cài lại chính mình). Continuation chỉ resume 1 lần duy nhất.
    private func runWithDeadline() async throws -> NVDRefreshReport {
        let refreshTask = Task.detached { try await self.runRefresh() }
        do {
            return try await withCheckedThrowingContinuation { continuation in
                let state = NVDContinuationOnce<NVDRefreshReport>(continuation)
                Task {
                    do {
                        state.resume(with: .success(try await refreshTask.value))
                    } catch {
                        state.resume(with: .failure(error))
                    }
                }
                Task {
                    try? await Task.sleep(
                        nanoseconds: UInt64(Self.intentDeadlineSeconds * 1_000_000_000))
                    state.resume(with: .failure(NVDRefreshTimeout.timedOut))
                }
            }
        } catch is NVDRefreshTimeout {
            return try await continueInForegroundAfterTimeout()
        }
    }

    /// Hết 26 giây: đặt cờ thông báo hoàn tất trên operation ĐANG CHẠY rồi xin
    /// tiếp tục ở foreground. `CancellationError` (và mọi lỗi khác) bị nuốt
    /// trong do/catch — KHÔNG BAO GIỜ ném ra Shortcuts (lỗi build 8:
    /// CancellationError 1). Task gia hạn detached vẫn chạy tiếp ở nền.
    private func continueInForegroundAfterTimeout() async throws -> NVDRefreshReport {
        operationBox.operation?.presentsFinishedNotification = true
        do {
            try await requestToContinueInForeground()
        } catch {
            // Nuốt lỗi foreground-continue (kể cả CancellationError):
            // gia hạn vẫn chạy tiếp ở nền, thông báo hoàn tất đã được
            // lên lịch ngay khi bắt đầu cài lại chính mình.
            NVDDiagnosticsLog.shared.log(
                .refresh, "Hết ngân sách Intent, xin foreground thất bại (\(error)) — vẫn chạy nền")
        }
        // Trả report chờ: Intent kết thúc ở đây, phần còn lại chạy nền.
        return NVDRefreshReport(
            fatalError: .selfRefreshPendingForeground)
    }

    /// Chạy gia hạn qua continuation — LUÔN resume, không có đường `return` trơ.
    /// (Sửa rò continuation của build 9 cũ: nhánh guard không resume mà
    /// return trơ làm continuation treo tới hết deadline.)
    private func runRefresh() async throws -> NVDRefreshReport {
        try await withCheckedThrowingContinuation { continuation in
            Task {
                do {
                    let operation = makeRefreshOperation()
                    operationBox.operation = operation
                    let report = try await operation.run(
                        apps: loadInstalledApps(),
                        account: loadDefaultAccount(),
                        certificate: loadActiveCertificate(),
                        teamID: loadDefaultAccount()?.teamID ?? "")
                    continuation.resume(returning: report)
                } catch {
                    // Mọi lỗi đều resume với lỗi thật — không bao giờ treo.
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Hộp giữ operation đang chạy để nhánh timeout đặt được cờ
    /// `presentsFinishedNotification` lên đúng operation đó (struct Intent
    /// không tự giữ state thay đổi được trong perform()).
    private let operationBox = NVDRefreshOperationBox()

    /// Dựng operation từ dữ liệu trong App Group (chung với app chính).
    /// Chưa nối thư viện gia hạn thì gateway = nil → UseCase trả
    /// `.refreshNotLinked` phân biệt được.
    private func makeRefreshOperation() -> NVDRefreshOperation {
        let deviceService = NVDDeviceService(
            gateway: NVDMinimuxerGatewayAdapter.makeIfAvailable(),
            log: NVDDiagnosticsLog.shared)
        let useCase = NVDRefreshUseCase(
            vpnReadiness: { await NVDVPNProbe.check() },
            udidProvider: { try await deviceService.fetchUDID().udid },
            refreshGateway: NVDMinimuxerRefreshAdapter.makeIfAvailable(),
            log: NVDDiagnosticsLog.shared)
        return NVDRefreshOperation(useCase: useCase)
    }

    /// Đọc app đã cài từ NVDStore (App Group chung với app chính).
    private func loadInstalledApps() -> [NVDInstalledApp] {
#if canImport(CoreData)
        let store = NVDStore()
        do {
            try store.load()
        } catch {
            NVDDiagnosticsLog.shared.log(.refresh, "Intent: không nạp được NVDStore: \(error)")
            return []
        }
        return store.fetchInstalledApps().map { $0.toModel() }
#else
        return []
#endif
    }

    private func loadDefaultAccount() -> NVDAppleAccount? {
#if canImport(CoreData)
        let store = NVDStore()
        do {
            try store.load()
        } catch {
            return nil
        }
        return store.defaultAccount()?.toModel()
#else
        return nil
#endif
    }

    private func loadActiveCertificate() -> NVDCertificateInfo? {
#if canImport(CoreData)
        let store = NVDStore()
        do {
            try store.load()
        } catch {
            return nil
        }
        let certs = store.fetchCertificates().map { $0.toModel() }
        if let activeSerial = NVDActiveCertificate.activeSerialNumber() {
            return certs.first { $0.serialNumber == activeSerial }
        }
        return certs.first { $0.hasPrivateKeyOnDevice }
#else
        return nil
#endif
    }
}

/// Lỗi timeout nội bộ của Intent — chỉ dùng trong race deadline, không hiện cho người dùng.
private enum NVDRefreshTimeout: Error {
    case timedOut
}

/// Bọc CheckedContinuation để resume đúng 1 lần duy nhất — đường gia hạn
/// xong và đường hết deadline 26 giây đua nhau, chỉ bên nào tới trước
/// mới được resume (bên kia bị chặn, không crash "resumed twice").
private final class NVDContinuationOnce<T>: @unchecked Sendable {
    private let continuation: CheckedContinuation<T, Error>
    private let lock = NSLock()
    private var resumed = false

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    func resume(with result: Result<T, Error>) {
        lock.lock()
        defer { lock.unlock() }
        guard !resumed else { return }
        resumed = true
        continuation.resume(with: result)
    }
}

/// Hộp giữ operation đang chạy (xem chú thích ở `operationBox` trong Intent).
private final class NVDRefreshOperationBox {
    var operation: NVDRefreshOperation?
}
