import Foundation

/// Lỗi gia hạn (M5) — mỗi trường hợp một lỗi riêng.
/// NGUYÊN TẮC SỬA TẬN GỐC LỖI BUILD 10: lỗi UDID KHÔNG BAO GIỜ được dịch
/// thành lỗi VPN — `.noUDID` giữ nguyên lỗi UDID gốc (điểm gãy a–e),
/// `.noVPN` chỉ khi TCP probe tới peer utun thất bại sau 5 giây chờ.
public enum NVDRefreshError: Error, Equatable {
    /// VPN chưa kết nối sau tối đa 5 giây chờ (fail nhanh, không dò peer
    /// nhiều vòng, không đốt hết ngân sách 27 giây của Intent).
    case noVPN
    /// Không lấy được UDID thật — giữ nguyên lỗi UDID gốc, không dịch thành lỗi VPN.
    case noUDID(NVDUDIDError)
    case noCertificate
    case noAccount
    /// Chưa nối thư viện gia hạn (minimuxer/SideSign) trong Xcode.
    case refreshNotLinked
    /// Không còn IPA đã ký của app này trên máy (`Apps/<bundleID>/Refreshed.ipa`).
    case missingSignedIPA(bundleIdentifier: String)
    case refreshFailed(bundleIdentifier: String, message: String)
    /// Đã gia hạn xong app khác, còn NVD Sideload thì phải mở app để hoàn tất
    /// (dự phòng khi Intent hết ngân sách 27 giây — không phải đường chính).
    case selfRefreshPendingForeground

    public var userMessage: String {
        switch self {
        case .noVPN:
            return "LocalDevVPN chưa kết nối. Hãy bật LocalDevVPN rồi thử lại."
        case .noUDID(let error):
            return error.userMessage
        case .noCertificate:
            return "Thiếu chứng chỉ ký. Hãy tạo chứng chỉ mới ở mục Chứng chỉ."
        case .noAccount:
            return "Chưa đăng nhập Apple ID. Hãy đăng nhập rồi thử lại."
        case .refreshNotLinked:
            return "Chưa nối thư viện gia hạn (minimuxer). Cần làm bước nối dây trong Xcode."
        case .missingSignedIPA(let bundleID):
            return "Không còn bản IPA đã ký của \(bundleID) trên máy nên không gia hạn được. " +
                "Hãy cài lại app đó rồi thử lại."
        case .refreshFailed(let bundleID, let message):
            return "Gia hạn \(bundleID) thất bại: \(message)"
        case .selfRefreshPendingForeground:
            return "Đã gia hạn xong các app khác — mở app để gia hạn NVD Sideload."
        }
    }
}

/// Gateway gia hạn 1 app — implementation thật là adapter minimuxer + SideSign
/// (App/MinimuxerRefreshAdapter.swift): ký lại IPA đã lưu bằng cert trên máy
/// rồi cài qua tunnel. Core chỉ giữ protocol, KHÔNG bịa tên symbol.
/// Trả về ngày hết hạn mới của app (tài khoản miễn phí: +7 ngày).
public protocol NVDRefreshGateway: AnyObject {
    func refreshApp(
        _ app: NVDInstalledApp,
        certificate: NVDCertificateInfo,
        account: NVDAppleAccount,
        teamID: String,
        udid: String,
        signedIPAURL: URL
    ) async throws -> Date
}

/// Thông báo hoàn tất — implementation thật dùng UNUserNotificationCenter
/// (App/). Core chỉ giữ protocol để test được.
public protocol NVDRefreshNotifier: AnyObject {
    func scheduleCompletionNotification(title: String, body: String)
}

/// Đường dẫn IPA đã ký của 1 app đã cài — quy ước lưu từ M1/M4:
/// `Documents/Apps/<bundleID>/Refreshed.ipa`. Trả nil khi file không còn
/// trên máy (khi đó gia hạn báo `.missingSignedIPA`, không crash).
public enum NVDRefreshPaths {
    public static func signedIPAURL(
        for bundleIdentifier: String,
        in documentsDirectory: URL? = nil
    ) -> URL? {
        let base = documentsDirectory
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        guard let base else { return nil }
        let url = base
            .appendingPathComponent("Apps")
            .appendingPathComponent(bundleIdentifier)
            .appendingPathComponent("Refreshed.ipa")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
}

/// Kết quả gia hạn tất cả — từng app một dòng, không gộp lỗi.
public struct NVDRefreshReport: Equatable {
    public struct RefreshedApp: Equatable {
        public let bundleIdentifier: String
        public let newExpirationDate: Date
    }

    public struct FailedApp: Equatable {
        public let bundleIdentifier: String
        public let error: NVDRefreshError
    }

    /// Lỗi chặn toàn bộ (vd hết 5 giây vẫn không có VPN, hoặc không lấy
    /// được UDID) — khi có fatalError thì không app nào được thử gia hạn.
    public let fatalError: NVDRefreshError?
    public let refreshed: [RefreshedApp]
    public let failed: [FailedApp]
    /// NVD Sideload đã được gia hạn trong lần này (app tự cài lại chính mình).
    public let selfRefreshed: Bool

    public init(
        fatalError: NVDRefreshError? = nil,
        refreshed: [RefreshedApp] = [],
        failed: [FailedApp] = [],
        selfRefreshed: Bool = false
    ) {
        self.fatalError = fatalError
        self.refreshed = refreshed
        self.failed = failed
        self.selfRefreshed = selfRefreshed
    }

    public var totalAttempted: Int { refreshed.count + failed.count }

    /// Dialog kết quả hiện cho người dùng (trong app + Intent).
    public var summaryDialog: String {
        if let fatalError {
            return fatalError.userMessage
        }
        if refreshed.isEmpty && failed.isEmpty {
            return "Không có app nào cần gia hạn."
        }
        var text = "Đã gia hạn \(refreshed.count)/\(totalAttempted) app."
        if selfRefreshed {
            text += " NVD Sideload sẽ tự cài lại — chỉ hiện thông báo khi xong."
        }
        if !failed.isEmpty {
            text += " Lỗi: " + failed.map { "\($0.bundleIdentifier): \($0.error.userMessage)" }
                .joined(separator: "; ")
        }
        return text
    }
}

/// UseCase gia hạn tất cả (M5) — tuần tự 1 nhóm, NVD cuối cùng.
///
/// - Chờ VPN tối đa 5 giây (probe mỗi 0,5 giây, tối đa 10 lần): chưa nối
///   thì fail nhanh `.noVPN`, KHÔNG dò peer Wi-Fi nhiều vòng.
/// - Lấy UDID 1 lần duy nhất rồi dùng chung cho mọi app; lỗi UDID trả
///   `.noUDID` nguyên vẹn, KHÔNG dịch thành lỗi VPN.
/// - Chạy tuần tự 1 nhóm (không song song theo tài khoản như build 9 cũ):
///   app lỗi thì ghi lại rồi gia hạn tiếp app sau, không dừng cả nhóm.
/// - NVD Sideload luôn gia hạn CUỐI CÙNG (hướng B đã chốt — giữ NVD trong
///   danh sách gia hạn, không tách ra): thông báo hoàn tất được lên lịch
///   NGAY khi bắt đầu cài lại chính mình (cơ chế bản gốc §28 đã đối chiếu),
///   vì lúc app tự cài lại thì tiến trình có thể bị thay thế.
/// - Wi-Fi trước, Wi-Fi tắt thì 4G (4G mặc định bật, không công tắc).
/// - KHÔNG hẹn giờ trong app — automation 23:55 là Phím tắt của anh ở ngoài.
public final class NVDRefreshUseCase {
    public static let selfBundleIdentifier = "com.NVD.sideload"
    /// Chờ VPN tối đa 5 giây (build 9 đã sửa đúng).
    public static let maxVPNWaitSeconds: TimeInterval = 5
    /// Khoảng giữa 2 lần probe VPN.
    public static let vpnProbeInterval: TimeInterval = 0.5

    private let vpnReadiness: () async -> NVDVPNReadiness
    private let udidProvider: () async throws -> String
    private let refreshGateway: NVDRefreshGateway?
    private let networkPath: () -> NVDNetworkPath
    private let sleep: (TimeInterval) async throws -> Void
    private let notifier: NVDRefreshNotifier?
    private let documentsDirectory: URL?
    private let log: NVDDiagnosticsLog

    public init(
        vpnReadiness: @escaping () async -> NVDVPNReadiness,
        udidProvider: @escaping () async throws -> String,
        refreshGateway: NVDRefreshGateway? = nil,
        networkPath: @escaping () -> NVDNetworkPath = { .wifi },
        sleep: @escaping (TimeInterval) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) },
        notifier: NVDRefreshNotifier? = nil,
        documentsDirectory: URL? = nil,
        log: NVDDiagnosticsLog = .shared
    ) {
        self.vpnReadiness = vpnReadiness
        self.udidProvider = udidProvider
        self.refreshGateway = refreshGateway
        self.networkPath = networkPath
        self.sleep = sleep
        self.notifier = notifier
        self.documentsDirectory = documentsDirectory
        self.log = log
    }

    /// Gia hạn tất cả app. Không bao giờ throw lỗi chặn toàn bộ ra ngoài —
    /// lỗi chặn trả về trong `report.fatalError` để Intent/UI hiện dialog
    /// thay vì crash hoặc treo continuation.
    public func refreshAll(
        apps: [NVDInstalledApp],
        account: NVDAppleAccount?,
        certificate: NVDCertificateInfo?,
        teamID: String
    ) async -> NVDRefreshReport {
        // 1. Tài khoản + chứng chỉ phải có TRƯỚC khi chạm VPN/UDID.
        guard let account else {
            log.log(.refresh, "Gia hạn: chưa đăng nhập Apple ID")
            return NVDRefreshReport(fatalError: .noAccount)
        }
        guard let certificate else {
            log.log(.refresh, "Gia hạn: thiếu chứng chỉ ký")
            return NVDRefreshReport(fatalError: .noCertificate)
        }

        // 2. Chờ VPN tối đa 5 giây, fail nhanh nếu không nối được.
        //    (Không dò peer Wi-Fi nhiều vòng — đó là chỗ đốt hết ngân sách
        //    27 giây của Intent ở build 9 cũ.)
        let vpnConnected = await waitForVPN()
        guard vpnConnected else {
            log.log(.refresh, "Gia hạn: hết 5 giây vẫn không có VPN — fail nhanh .noVPN")
            return NVDRefreshReport(fatalError: .noVPN)
        }

        // 3. Lấy UDID 1 lần, dùng chung cho mọi app. Lỗi UDID giữ nguyên.
        let udid: String
        do {
            udid = try await udidProvider()
        } catch let error as NVDUDIDError {
            log.log(.refresh, "Gia hạn: không lấy được UDID thật — \(error.userMessage)")
            return NVDRefreshReport(fatalError: .noUDID(error))
        } catch {
            log.log(.refresh, "Gia hạn: lỗi UDID không rõ: \(error)")
            return NVDRefreshReport(fatalError: .noUDID(.noRealUDIDAvailable))
        }
        log.log(.refresh, "Gia hạn: đã có UDID thật, bắt đầu gia hạn \(apps.count) app")

        // 4. Đường mạng: Wi-Fi trước, Wi-Fi tắt thì 4G (4G mặc định bật).
        switch networkPath() {
        case .wifi:
            log.log(.refresh, "Gia hạn qua Wi-Fi")
        case .cellular:
            log.log(.refresh, "Wi-Fi tắt, gia hạn qua 4G")
        }

        // 5. Tuần tự 1 nhóm, NVD Sideload CUỐI CÙNG (hướng B đã chốt).
        let ordered = apps.sorted { lhs, rhs in
            let lhsIsSelf = lhs.bundleIdentifier == Self.selfBundleIdentifier
            let rhsIsSelf = rhs.bundleIdentifier == Self.selfBundleIdentifier
            if lhsIsSelf != rhsIsSelf { return rhsIsSelf }
            return false
        }
        var refreshed: [NVDRefreshReport.RefreshedApp] = []
        var failed: [NVDRefreshReport.FailedApp] = []
        var selfRefreshed = false

        for app in ordered {
            let isSelf = app.bundleIdentifier == Self.selfBundleIdentifier
            if isSelf {
                // Thông báo hoàn tất lên lịch NGAY khi bắt đầu cài lại
                // chính mình (cơ chế bản gốc §28 đã đối chiếu) — vì lúc
                // app tự cài lại thì tiến trình có thể bị thay thế.
                notifier?.scheduleCompletionNotification(
                    title: "NVD Sideload",
                    body: "Đã gia hạn xong.")
                log.log(.refresh, "Gia hạn NVD Sideload (cuối cùng) — đã lên lịch thông báo hoàn tất")
            }
            do {
                let newExpiry = try await refreshOne(
                    app: app, account: account, certificate: certificate,
                    teamID: teamID, udid: udid)
                refreshed.append(NVDRefreshReport.RefreshedApp(
                    bundleIdentifier: app.bundleIdentifier, newExpirationDate: newExpiry))
                if isSelf { selfRefreshed = true }
                log.log(.refresh, "Đã gia hạn \(app.bundleIdentifier)")
            } catch let error as NVDRefreshError {
                failed.append(NVDRefreshReport.FailedApp(
                    bundleIdentifier: app.bundleIdentifier, error: error))
                log.log(.refresh, "Gia hạn \(app.bundleIdentifier) lỗi: \(error.userMessage)")
            } catch {
                failed.append(NVDRefreshReport.FailedApp(
                    bundleIdentifier: app.bundleIdentifier,
                    error: .refreshFailed(bundleIdentifier: app.bundleIdentifier, message: "\(error)")))
                log.log(.refresh, "Gia hạn \(app.bundleIdentifier) lỗi không rõ: \(error)")
            }
        }

        let report = NVDRefreshReport(
            refreshed: refreshed, failed: failed, selfRefreshed: selfRefreshed)
        log.log(.refresh, "Gia hạn xong: \(report.summaryDialog)")
        return report
    }

    /// Gia hạn 1 app: cần IPA đã ký còn trên máy, không có thì báo
    /// `.missingSignedIPA` riêng cho app đó, không dừng cả nhóm.
    private func refreshOne(
        app: NVDInstalledApp,
        account: NVDAppleAccount,
        certificate: NVDCertificateInfo,
        teamID: String,
        udid: String
    ) async throws -> Date {
        guard let gateway = refreshGateway else {
            log.log(.refresh, "Gia hạn \(app.bundleIdentifier): chưa nối thư viện gia hạn")
            throw NVDRefreshError.refreshNotLinked
        }
        guard let signedIPAURL = NVDRefreshPaths.signedIPAURL(
            for: app.bundleIdentifier, in: documentsDirectory) else {
            log.log(.refresh, "Gia hạn \(app.bundleIdentifier): không còn IPA đã ký trên máy")
            throw NVDRefreshError.missingSignedIPA(bundleIdentifier: app.bundleIdentifier)
        }
        do {
            return try await gateway.refreshApp(
                app, certificate: certificate, account: account,
                teamID: teamID, udid: udid, signedIPAURL: signedIPAURL)
        } catch let error as NVDRefreshError {
            throw error
        } catch {
            throw NVDRefreshError.refreshFailed(
                bundleIdentifier: app.bundleIdentifier, message: "\(error)")
        }
    }

    /// Chờ VPN nối, tối đa 5 giây. Probe lần đầu ngay, sau đó mỗi 0,5 giây.
    /// Trả true ngay khi nối được; hết 5 giây vẫn chưa nối thì false.
    private func waitForVPN() async -> Bool {
        let maxPolls = Int(Self.maxVPNWaitSeconds / Self.vpnProbeInterval) + 1
        for poll in 0..<maxPolls {
            if poll > 0 {
                try? await sleep(Self.vpnProbeInterval)
            }
            let readiness = await vpnReadiness()
            if readiness.isConnected {
                if poll > 0 {
                    log.log(.refresh, "VPN đã nối sau \(poll) lần probe")
                }
                return true
            }
        }
        return false
    }
}

/// Operation bọc UseCase cho Intent — giữ cờ `presentsFinishedNotification`
/// theo đúng mẫu bản gốc cũ: khi Intent hết ngân sách 27 giây thì đặt cờ
/// này rồi xin tiếp tục ở foreground; thông báo hoàn tất vẫn được lên lịch
/// ngay khi bắt đầu cài lại chính mình, không chờ tới lúc xong.
public final class NVDRefreshOperation {
    public var presentsFinishedNotification = false

    private let useCase: NVDRefreshUseCase
    private let notifier: NVDRefreshNotifier?

    public init(useCase: NVDRefreshUseCase, notifier: NVDRefreshNotifier? = nil) {
        self.useCase = useCase
        self.notifier = notifier
    }

    public func run(
        apps: [NVDInstalledApp],
        account: NVDAppleAccount?,
        certificate: NVDCertificateInfo?,
        teamID: String
    ) async -> NVDRefreshReport {
        let report = await useCase.refreshAll(
            apps: apps, account: account, certificate: certificate, teamID: teamID)
        if presentsFinishedNotification {
            notifier?.scheduleCompletionNotification(
                title: "NVD Sideload",
                body: report.summaryDialog)
        }
        return report
    }
}
