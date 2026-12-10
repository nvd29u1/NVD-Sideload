import Foundation

/// ĐIỂM NỐI M3/M4 — adapter SideSign thật, chỉ biên dịch khi SPM đã nối SideSign.
/// KHÔNG BỊA tên symbol — mọi lệnh gọi dưới đây đều đối chiếu với repo SideSign
/// đã clone (/tmp/sidesign, nhánh main) + code cũ, từng symbol ghi rõ file/dòng
/// trong /tmp/m7-symbols.md.
/// Symbol thật đã kiểm chứng 10/12 (xem /tmp/m7-symbols.md):
/// - Product "SideSign" (`import SideSign`), repo lekhanh9/SideSign, nhánh MAIN
///   (KHÔNG có nhánh master — clone mặc định về main, commit b8863a9).
/// - `DeveloperPortal.shared: DeveloperPortal` (DeveloperPortalAPI, Sendable).
/// - Auth: `DeveloperPortal.authenticate(appleID:password:anisetteData:xcodeVersion:
///   verificationHandler:) async throws -> AuthSession` — SRP trong
///   Authentication.swift; 2FA qua `VerificationHandler = (TwoFactorRequest)
///   async throws -> TwoFactorResponse`; `AuthSession(account:session:)`,
///   `Session(dsid:authToken:anisetteData:xcodeVersion:...)`.
/// - Anisette: `AnisetteDataManager.shared.fetchAnisetteData(mode:.remote(server:),
///   identifier:existingAdiBlob:headers:) async throws -> (AnisetteData, Data?)`;
///   `AnisetteRequestHeaders().with { $0.clientInfo = ... }` (AnisetteKit);
///   `AnisetteData` đầy đủ 11 field (machineID, oneTimePassword, localUserID,
///   routingInfo, deviceID, serialNumber, clientInfo, userAgent, clientTime,
///   locale, timeZone) — Core NVDAnisetteData chỉ có deviceID + serverURL nên
///   adapter phải giữ bản đầy đủ trong kho phiên (xem dưới).
/// - Teams: `DeveloperPortal.fetchTeams(for:account:session:) async throws -> [Team]`;
///   `Team.type == .free` (TeamType.free = 3).
/// - Cert: `fetchCertificates(for:team:session:) -> [X509Certificate]`
///   (`.name`, `.serialNumber` = serialNumberHex, `.expiryDate`);
///   `addCertificate(machineName:type: .development, to:team:session:) async throws -> KeyStore`;
///   `revokeCertificate(_:for:team:session:) async throws -> Bool`;
///   `KeyStore(certificate:privateKey:)`, `KeyStore.exportP12()`.
/// - Thiết bị: `fetchDevices(for:team:session:)`, `registerDevice(name:identifier:
///   type: .iPhone, team:session:)`; tên máy = `UIDevice.current.name` (code cũ).
/// - App ID: `fetchAppIDs(for:team:session:)`, `addAppID(withName:bundleIdentifier:
///   team:session:)`; profile: `downloadProvisioningProfile(for:isTeamProfile:
///   deviceType: .iPhone, team:session:)`.
/// - Ký: `AppBundleSigner(team:keyStore:).signApp(at:provisioningProfiles:)`
///   (CodeSignerAPI; typealias ALTSigner = AppBundleSigner trong code cũ);
///   `AppBundle(fileURL:)` + `.appExtensions`; `Archive.Reader.open(at:)` +
///   `entries()/readCurrentFile()/extractCurrentFile(to:)`; `Archive.Writer.
///   create(at:)` + `addFile(at:pathInZip:)` + `writeFile(path:data:permissions:)`;
///   `InfoPlistParser(data:)` (`.bundleIdentifier`, `.displayName`...).
/// - Lỗi: `DeveloperPortalError` (`.incorrectCredentials`, `.requiresTwoFactorAuthentication`,
///   `.incorrectVerificationCode`, `.tooManyCertificates`, `.maximumAppIDLimitReached`,
///   `.userCancelled`, `.invalidAnisetteData`, ...).
/// - xcodeVersion mặc định "26.0 (26A242)" (code cũ AnisetteConfigManager).
/// - Header Anisette mặc định: clientInfo
///   "<MacBookPro18,3> <Mac OS X;26.6;25F84> <com.apple.AuthKit/1 (com.apple.akd/1.0)>"
///   (code cũ AppConstants.Anisette.defaultClientInfo — chứa "Mac OS X;" bắt buộc).
/// HẠN CHẾ ĐÃ BIẾT (xem /tmp/m7-symbols.md): KeyStore (khóa riêng) hiện chỉ giữ
/// trong bộ nhớ của kho phiên — tắt app là mất khả năng ký bằng cert đã tạo
/// (phải tạo cert mới); bước sau phải lưu .p12 vào Keychain (mẫu code cũ
/// CertificateManager.saveX509Certificate). `isRunningAppCertificate` luôn
/// false — chưa nối serial của cert trong profile đang chạy.
#if canImport(SideSign)
import SideSign
#if canImport(UIKit)
import UIKit
#endif

/// Cầu 1 lần (one-shot signal): 1 bên chờ, 1 bên phát, an toàn khi task chờ
/// bị hủy — bên hủy resume bằng `cancelValue` nên continuation không bao giờ
/// bị rò (CheckedContinuation rò sẽ trap ở bản debug).
private final class NVDOneShotSignal<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T?
    private var continuation: CheckedContinuation<T, Never>?

    func send(_ value: T) {
        var cont: CheckedContinuation<T, Never>?
        lock.withLock {
            if let waiting = continuation {
                continuation = nil
                cont = waiting
            } else if stored == nil {
                stored = value
            }
        }
        cont?.resume(returning: value)
    }

    func wait(cancelValue: T) async -> T {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (cont: CheckedContinuation<T, Never>) in
                var immediate: T?
                lock.withLock {
                    if let value = stored {
                        stored = nil
                        immediate = value
                    } else {
                        continuation = cont
                    }
                }
                if let value = immediate { cont.resume(returning: value) }
            }
        } onCancel: {
            var cont: CheckedContinuation<T, Never>?
            lock.withLock { cont = continuation; continuation = nil }
            cont?.resume(returning: cancelValue)
        }
    }
}

/// Kho phiên SideSign dùng chung cho 4 adapter trong file này (App layer).
/// Giữ: AuthSession + Team sau đăng nhập, AnisetteData đầy đủ (để đăng nhập),
/// KeyStore theo serial (khóa riêng để ký), phiên auth đang chờ 2FA.
/// HẠN CHẾ: KeyStore chỉ ở bộ nhớ — tắt app là mất, xem ghi chú đầu file.
private final class NVDSideSignSessionStore: @unchecked Sendable {
    static let shared = NVDSideSignSessionStore()

    private let lock = NSLock()
    private var _authSession: AuthSession?
    private var _team: Team?
    private var _anisetteData: AnisetteData?
    private var _keyStores: [String: KeyStore] = [:]
    private var _pendingAuthTask: Task<AuthSession, Error>?
    private var _codeContinuation: CheckedContinuation<TwoFactorResponse, Error>?
    private var _twoFactorSignal: NVDOneShotSignal<[NVD2FAMethod]>?
    private var _rejectionSignal: NVDOneShotSignal<String>?

    private enum Keys {
        static let anisetteIdentifier = "NVD.AnisetteIdentifier.v1"
        static let anisetteAdiBlob = "NVD.AnisetteAdiBlob.v1"
    }

    var authSession: AuthSession? {
        get { lock.withLock { _authSession } }
        set { lock.withLock { _authSession = newValue } }
    }

    var team: Team? {
        get { lock.withLock { _team } }
        set { lock.withLock { _team = newValue } }
    }

    var anisetteData: AnisetteData? {
        get { lock.withLock { _anisetteData } }
        set { lock.withLock { _anisetteData = newValue } }
    }

    func keyStore(serialNumber: String) -> KeyStore? {
        lock.withLock { _keyStores[serialNumber] }
    }

    func storeKeyStore(_ keyStore: KeyStore) {
        lock.withLock { _keyStores[keyStore.certificate.serialNumber] = keyStore }
    }

    func removeKeyStore(serialNumber: String) {
        lock.withLock { _keyStores.removeValue(forKey: serialNumber) }
    }

    var pendingAuthTask: Task<AuthSession, Error>? {
        get { lock.withLock { _pendingAuthTask } }
        set { lock.withLock { _pendingAuthTask = newValue } }
    }

    /// Hủy phiên auth đang chờ 2FA (đăng nhập mới đè lên phiên cũ): hủy task +
    /// resume continuation mã đang treo bằng CancellationError để không rò.
    func cancelPendingAuth() {
        var task: Task<AuthSession, Error>?
        var cont: CheckedContinuation<TwoFactorResponse, Error>?
        lock.withLock {
            task = _pendingAuthTask
            _pendingAuthTask = nil
            cont = _codeContinuation
            _codeContinuation = nil
            _twoFactorSignal = nil
            _rejectionSignal = nil
        }
        task?.cancel()
        cont?.resume(throwing: CancellationError())
    }

    func setCodeContinuation(_ cont: CheckedContinuation<TwoFactorResponse, Error>) {
        var old: CheckedContinuation<TwoFactorResponse, Error>?
        lock.withLock { old = _codeContinuation; _codeContinuation = cont }
        old?.resume(throwing: CancellationError())
    }

    func resumeCode(with response: TwoFactorResponse) {
        var cont: CheckedContinuation<TwoFactorResponse, Error>?
        lock.withLock { cont = _codeContinuation; _codeContinuation = nil }
        cont?.resume(returning: response)
    }

    func newTwoFactorSignal() -> NVDOneShotSignal<[NVD2FAMethod]> {
        let signal = NVDOneShotSignal<[NVD2FAMethod]>()
        lock.withLock { _twoFactorSignal = signal }
        return signal
    }

    func signalTwoFactorRequested(_ methods: [NVD2FAMethod]) {
        lock.withLock { _twoFactorSignal }?.send(methods)
    }

    func newRejectionSignal() -> NVDOneShotSignal<String> {
        let signal = NVDOneShotSignal<String>()
        lock.withLock { _rejectionSignal = signal }
        return signal
    }

    func signalCodeRejected(_ message: String) {
        lock.withLock { _rejectionSignal }?.send(message)
    }

    /// UUID ổn định cho Anisette (mẫu code cũ AnisetteConfigManager
    /// .resolveDeviceIdentifier — lưu bền, không sinh mới mỗi lần).
    var anisetteIdentifier: UUID {
        if let stored = UserDefaults.standard.string(forKey: Keys.anisetteIdentifier),
           let uuid = UUID(uuidString: stored) {
            return uuid
        }
        let generated = UUID()
        UserDefaults.standard.set(generated.uuidString, forKey: Keys.anisetteIdentifier)
        return generated
    }

    /// Adi blob (machine.dat) — lưu base64 như code cũ (anisetteAdiBlob).
    var anisetteAdiBlob: Data? {
        get {
            UserDefaults.standard.string(forKey: Keys.anisetteAdiBlob)
                .flatMap { Data(base64Encoded: $0) }
        }
        set {
            if let data = newValue {
                UserDefaults.standard.set(data.base64EncodedString(), forKey: Keys.anisetteAdiBlob)
            }
        }
    }
}

/// Adapter đăng nhập Apple ID (SRP/2FA) qua SideSign.
/// ĐIỂM NỐI ĐÃ KIỂM CHỨNG: `DeveloperPortal.shared.authenticate(appleID:password:
/// anisetteData:xcodeVersion:verificationHandler:) -> AuthSession`.
/// Cách nối 2FA vào protocol 2 bước của Core (signIn rồi submitTwoFactorCode):
/// - signIn chạy `authenticate` trong 1 Task riêng; khi SideSign gọi
///   verificationHandler lần đầu (`.selectDeliveryMethod`), adapter tự chọn
///   phương thức ưa thích để Apple gửi mã (`.requestTrustedDevice` /
///   `.requestSMS`), đồng thời báo cho signIn throw `.twoFactorRequired` —
///   Task auth vẫn treo trong handler chờ mã.
/// - submitTwoFactorCode đưa mã vào handler (`.verificationCode(code)`) rồi
///   chờ Task auth xong; mã sai thì SideSign gọi lại handler với `error != nil`
///   (vòng retry trong handle2FARequest) — adapter báo cho submit throw
///   `.wrongTwoFactorCode`, Task auth vẫn treo chờ mã mới (UseCase giữ state
///   .awaitingTwoFactor nên gọi lại submit được).
/// - Voice KHÔNG có trong NVD2FAMethod: handler trả `.cancel` để authenticate
///   throw `.userCancelled`, adapter dịch thành `.unknown` rõ ràng.
/// - Anisette đầy đủ lấy từ kho phiên (Anisette adapter đã stash khi fetch);
///   NVDAnisetteData của Core chỉ có deviceID nên KHÔNG đủ để dựng
///   SideSign AnisetteData (11 field) — thiếu là throw .anisetteUnavailable.
final class NVDSideSignAuthAdapter: NVDAppleAuthService {
    /// xcodeVersion mặc định (code cũ AnisetteConfigManager.resolvedXcodeVersion).
    private static let xcodeVersion = "26.0 (26A242)"

    static func makeIfAvailable() -> NVDAppleAuthService? {
        NVDSideSignAuthAdapter()
    }

    func signIn(email: String, password: String,
                anisette: NVDAnisetteData) async throws -> NVDAppleAccount {
        let store = NVDSideSignSessionStore.shared
        guard let fullAnisette = store.anisetteData,
              fullAnisette.deviceID == anisette.deviceID else {
            NVDDiagnosticsLog.shared.log(.auth,
                "signIn: không có Anisette đầy đủ khớp deviceID — cần lấy Anisette trước")
            throw NVDAuthError.anisetteUnavailable
        }
        // Đăng nhập mới hủy phiên auth cũ đang treo (nếu có).
        store.cancelPendingAuth()
        let signal = store.newTwoFactorSignal()
        let authTask = Task<AuthSession, Error> {
            try await DeveloperPortal.shared.authenticate(
                appleID: email,
                password: password,
                anisetteData: fullAnisette,
                xcodeVersion: Self.xcodeVersion,
                verificationHandler: { request in
                    try await Self.handleTwoFactorRequest(request, store: store)
                }
            )
        }
        store.pendingAuthTask = authTask

        enum Race { case done(AuthSession); case twoFactor([NVD2FAMethod]) }
        let first: Race
        do {
            first = try await withThrowingTaskGroup(of: Race.self) { group in
                group.addTask { .done(try await authTask.value) }
                group.addTask { .twoFactor(await signal.wait(cancelValue: [])) }
                guard let first = try await group.next() else {
                    throw NVDAuthError.unknown(message: "Đăng nhập kết thúc bất ngờ.")
                }
                group.cancelAll()
                return first
            }
        } catch let error as NVDAuthError {
            throw error
        } catch {
            throw Self.mapAuthError(error)
        }
        switch first {
        case .done(let session):
            return try await Self.finishSignIn(session: session)
        case .twoFactor(let methods):
            // Task auth vẫn treo trong verificationHandler chờ mã.
            throw NVDAuthError.twoFactorRequired(methods: methods)
        }
    }

    func submitTwoFactorCode(_ code: String) async throws -> NVDAppleAccount {
        let store = NVDSideSignSessionStore.shared
        guard let authTask = store.pendingAuthTask else {
            throw NVDAuthError.unknown(message: "Chưa tới bước nhập mã xác minh.")
        }
        let rejection = store.newRejectionSignal()
        store.resumeCode(with: .verificationCode(code))

        enum Race { case done(AuthSession); case rejected(String) }
        let first: Race
        do {
            first = try await withThrowingTaskGroup(of: Race.self) { group in
                group.addTask { .done(try await authTask.value) }
                group.addTask { .rejected(await rejection.wait(cancelValue: "")) }
                guard let first = try await group.next() else {
                    throw NVDAuthError.unknown(message: "Xác minh kết thúc bất ngờ.")
                }
                group.cancelAll()
                return first
            }
        } catch let error as NVDAuthError {
            throw error
        } catch {
            throw Self.mapAuthError(error)
        }
        switch first {
        case .done(let session):
            store.pendingAuthTask = nil
            return try await Self.finishSignIn(session: session)
        case .rejected(let message):
            // Mã sai — Task auth vẫn treo chờ mã mới, UseCase giữ state
            // .awaitingTwoFactor nên người dùng nhập lại được.
            NVDDiagnosticsLog.shared.log(.auth, "2FA: mã sai, Apple đòi nhập lại: \(message)")
            throw NVDAuthError.wrongTwoFactorCode
        }
    }

    /// Xử lý 1 lần gọi verificationHandler của SideSign (Authentication.swift
    /// handle2FARequest gọi handler trong vòng lặp: chọn phương thức -> gửi mã
    /// -> nhập mã -> sai thì hỏi lại với error != nil).
    private static func handleTwoFactorRequest(
        _ request: TwoFactorRequest,
        store: NVDSideSignSessionStore
    ) async throws -> TwoFactorResponse {
        switch request {
        case .selectDeliveryMethod(let preferredMode, let phoneNumbers):
            // Adapter tự chọn phương thức ưa thích để Apple gửi mã ngay —
            // Core không có bước chọn phương thức riêng.
            switch preferredMode {
            case .trustedDevice:
                store.signalTwoFactorRequested([.trustedDevice])
                return .requestTrustedDevice
            case .sms:
                store.signalTwoFactorRequested([.sms])
                guard let phoneID = phoneNumbers.first?.id else { return .cancel }
                return .requestSMS(phoneID: phoneID)
            case .voice:
                // NVD2FAMethod không có voice — hủy để signIn báo lỗi rõ.
                return .cancel
            }
        case .trustedDevice(let error),
             .sms(_, _, let error),
             .voice(_, _, let error):
            if let error {
                store.signalCodeRejected(error)
            }
            // Treo chờ mã từ submitTwoFactorCode.
            return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<TwoFactorResponse, Error>) in
                store.setCodeContinuation(cont)
            }
        }
    }

    /// Hoàn tất đăng nhập: lưu session + team, map sang NVDAppleAccount.
    /// Tài khoản miễn phí thường chỉ có 1 team — lấy team đầu tiên (mẫu bản cũ);
    /// tài khoản trả phí nhiều team thì bước sau cần màn chọn team.
    private static func finishSignIn(session: AuthSession) async throws -> NVDAppleAccount {
        let store = NVDSideSignSessionStore.shared
        store.authSession = session
        let teams: [Team]
        do {
            teams = try await DeveloperPortal.shared.fetchTeams(
                for: session.account, session: session.session)
        } catch {
            throw mapAuthError(error)
        }
        guard let team = teams.first else {
            throw NVDAuthError.appleServerError(
                message: "Tài khoản không thuộc team phát triển nào.")
        }
        store.team = team
        return NVDAppleAccount(
            name: session.account.name,
            email: session.account.appleID,
            teamID: team.identifier,
            isFreeAccount: team.type == .free
        )
    }

    private static func mapAuthError(_ error: Error) -> NVDAuthError {
        if let error = error as? NVDAuthError { return error }
        if error is CancellationError {
            return .unknown(message: "Đăng nhập đã bị hủy.")
        }
        guard let portalError = error as? DeveloperPortalError else {
            return .appleServerError(message: "\(error)")
        }
        switch portalError {
        case .incorrectCredentials:
            return .wrongPassword
        case .incorrectVerificationCode:
            return .wrongTwoFactorCode
        case .requiresTwoFactorAuthentication, .stepUpTwoFactorRequired:
            return .twoFactorRequired(methods: [.trustedDevice])
        case .invalidAnisetteData:
            return .anisetteUnavailable
        case .userCancelled:
            return .unknown(message: "Đã hủy đăng nhập/xác minh (Apple yêu cầu phương thức chưa hỗ trợ, vd cuộc gọi thoại).")
        case .tooManyAttempts(let cause):
            return .appleServerError(message: cause ?? "Đăng nhập quá nhiều lần, Apple khóa tạm.")
        default:
            return .appleServerError(message: portalError.localizedDescription)
        }
    }
}

/// Adapter Anisette qua SideSign (AnisetteDataManager kèm theo).
/// ĐIỂM NỐI ĐÃ KIỂM CHỨNG: `AnisetteDataManager.shared.fetchAnisetteData(
/// mode: .remote(server:), identifier:existingAdiBlob:headers:)` (AnisetteKit
/// qua SideSign) — mẫu code cũ AnisetteProvider.fetchFromServer.
/// - identifier: UUID ổn định lưu bền (kho phiên, mẫu AnisetteConfigManager).
/// - existingAdiBlob: blob machine.dat lưu base64, lấy lại blob mới sau mỗi lần fetch.
/// - headers: clientInfo mặc định của code cũ (chứa "Mac OS X;" bắt buộc),
///   deviceID = UUID viết hoa, localUserID = base64(deviceID),
///   routingInfo = "33883392" (mặc định code cũ makeRequestHeaders).
/// - AnisetteData đầy đủ stash vào kho phiên để Auth adapter dùng khi đăng nhập.
/// - `fetchAnisetteData()` (không tham số) thử lần lượt 6 server trong
///   NVDAnisetteConfig.fallbackServers — vì SignInView dùng adapter trực tiếp,
///   không qua NVDAnisetteFailover. `fetchAnisetteData(for:)` là primitive
///   cho 1 server, để App nối NVDAnisetteFailover sau này nếu muốn.
final class NVDSideSignAnisetteAdapter: NVDAnisetteService {
    /// Header client-info mặc định (code cũ AppConstants.Anisette.defaultClientInfo).
    private static let defaultClientInfo =
        "<MacBookPro18,3> <Mac OS X;26.6;25F84> <com.apple.AuthKit/1 (com.apple.akd/1.0)>"

    static func makeIfAvailable() -> NVDAnisetteService? {
        NVDSideSignAnisetteAdapter()
    }

    /// Lấy Anisette từ 1 server — primitive cho NVDAnisetteFailover.
    func fetchAnisetteData(for serverURL: String) async throws -> NVDAnisetteData {
        guard let server = URL(string: serverURL) else {
            throw NVDAnisetteFailover.FailoverError.allServersFailed(serversTried: 0)
        }
        let store = NVDSideSignSessionStore.shared
        let (data, newAdiBlob) = try await AnisetteDataManager.shared.fetchAnisetteData(
            mode: .remote(server: server),
            identifier: store.anisetteIdentifier,
            existingAdiBlob: store.anisetteAdiBlob,
            headers: Self.requestHeaders()
        )
        if let newAdiBlob { store.anisetteAdiBlob = newAdiBlob }
        store.anisetteData = data
        return NVDAnisetteData(deviceID: data.deviceID, serverURL: server.absoluteString)
    }

    func fetchAnisetteData() async throws -> NVDAnisetteData {
        // Thử lần lượt 6 server, log từng server sống/chết; hết 6 mới throw.
        var lastError: Error?
        for serverURL in NVDAnisetteConfig.fallbackServers {
            NVDDiagnosticsLog.shared.log(.auth, "Anisette: thử server \(serverURL)")
            do {
                let data = try await fetchAnisetteData(for: serverURL)
                NVDDiagnosticsLog.shared.log(.auth, "Anisette: server \(serverURL) trả dữ liệu")
                return data
            } catch {
                lastError = error
                NVDDiagnosticsLog.shared.log(.auth, "Anisette: server \(serverURL) lỗi: \(error)")
            }
        }
        NVDDiagnosticsLog.shared.log(.auth,
            "Anisette: chết hết \(NVDAnisetteConfig.fallbackServers.count) server")
        _ = lastError
        throw NVDAnisetteFailover.FailoverError.allServersFailed(
            serversTried: NVDAnisetteConfig.fallbackServers.count)
    }

    private static func requestHeaders() -> AnisetteRequestHeaders {
        let store = NVDSideSignSessionStore.shared
        let deviceID = store.anisetteIdentifier.uuidString.uppercased()
        return AnisetteRequestHeaders().with {
            $0.clientInfo = defaultClientInfo
            $0.userAgent = Constants.Anisette.defaultUserAgent
            $0.deviceID = deviceID
            $0.localUserID = Data(deviceID.utf8).base64EncodedString()
            $0.routingInfo = "33883392"
        }
    }
}

/// Adapter chứng chỉ qua cổng Apple Developer (SideSign).
/// ĐIỂM NỐI ĐÃ KIỂM CHỨNG (DeveloperPortal, Certificates.swift):
/// - `fetchCertificates(for:team:session:) async throws -> [X509Certificate]`
///   (`.name`, `.serialNumber` = serialNumberHex, `.expiryDate`).
/// - `addCertificate(machineName:type: .development, to:team:session:)
///   async throws -> KeyStore` — `.development` được tài khoản miễn phí
///   (CertificateType.isFreeAccountSupported); KeyStore giữ khóa riêng vừa
///   tạo, adapter stash vào kho phiên để Signing adapter dùng.
/// - `revokeCertificate(_:for:team:session:) async throws -> Bool` — cần
///   X509Certificate nên phải fetch lại danh sách rồi tìm theo serial.
/// - Tên cert mới: `NVDCertificateInfo.newCertificateName(deviceName:)`
///   ("NVD Sideload - <tên máy>") làm machineName.
/// - `.tooManyCertificates` -> `.maximumCertificatesReached` (UseCase cũng
///   dịch text "Maximum number of certificates reached" — 2 lớp cùng đúng).
/// - `hasPrivateKeyOnDevice` = kho phiên có KeyStore của serial đó không.
/// - CHƯA NỐI: `isRunningAppCertificate` luôn false — chưa có serial của cert
///   trong profile đang chạy (code cũ lấy qua CodeSignValidator); UseCase
///   chặn thu hồi dựa trên cờ này nên bước sau phải nối thêm.
final class NVDSideSignCertificatesAdapter: NVDCertificatesService {
    static func makeIfAvailable() -> NVDCertificatesService? {
        NVDSideSignCertificatesAdapter()
    }

    /// Team + Session đã đăng nhập — thiếu thì chưa đăng nhập, báo portalError
    /// (không phải .certificatesNotLinked: thư viện đã nối, chỉ chưa có phiên).
    private func portalSession() throws -> (Team, Session) {
        guard let team = NVDSideSignSessionStore.shared.team,
              let session = NVDSideSignSessionStore.shared.authSession?.session else {
            throw NVDCertificateError.portalError(
                message: "Chưa đăng nhập Apple ID — hãy đăng nhập trước.")
        }
        return (team, session)
    }

    func listCertificates(account: NVDAppleAccount) async throws -> [NVDCertificateInfo] {
        let (team, session) = try portalSession()
        let certs: [X509Certificate]
        do {
            certs = try await DeveloperPortal.shared.fetchCertificates(for: team, session: session)
        } catch {
            NVDDiagnosticsLog.shared.log(.auth, "listCertificates lỗi: \(error)")
            throw NVDCertificateError.portalError(message: "\(error)")
        }
        let store = NVDSideSignSessionStore.shared
        return certs.map { cert in
            NVDCertificateInfo(
                name: cert.name,
                serialNumber: cert.serialNumber,
                expirationDate: cert.expiryDate,
                hasPrivateKeyOnDevice: store.keyStore(serialNumber: cert.serialNumber) != nil,
                isRunningAppCertificate: false
            )
        }
    }

    func createCertificate(account: NVDAppleAccount,
                           deviceName: String) async throws -> NVDCertificateInfo {
        let (team, session) = try portalSession()
        let machineName = NVDCertificateInfo.newCertificateName(deviceName: deviceName)
        do {
            let keyStore = try await DeveloperPortal.shared.addCertificate(
                machineName: machineName, type: .development, to: team, session: session)
            NVDSideSignSessionStore.shared.storeKeyStore(keyStore)
            return NVDCertificateInfo(
                name: keyStore.certificate.name,
                serialNumber: keyStore.certificate.serialNumber,
                expirationDate: keyStore.certificate.expiryDate,
                hasPrivateKeyOnDevice: true,
                isRunningAppCertificate: false
            )
        } catch let error as DeveloperPortalError {
            if case .tooManyCertificates = error {
                throw NVDCertificateError.maximumCertificatesReached
            }
            throw NVDCertificateError.portalError(message: error.localizedDescription)
        } catch {
            throw NVDCertificateError.portalError(message: "\(error)")
        }
    }

    func revokeCertificate(_ certificate: NVDCertificateInfo,
                           account: NVDAppleAccount) async throws {
        let (team, session) = try portalSession()
        let certs = try await DeveloperPortal.shared.fetchCertificates(for: team, session: session)
        guard let target = certs.first(where: {
            $0.serialNumber.caseInsensitiveCompare(certificate.serialNumber) == .orderedSame
        }) else {
            throw NVDCertificateError.portalError(
                message: "Không tìm thấy chứng chỉ \(certificate.serialNumber) trên cổng Apple.")
        }
        do {
            _ = try await DeveloperPortal.shared.revokeCertificate(target, for: team, session: session)
        } catch {
            throw NVDCertificateError.portalError(message: "\(error)")
        }
        NVDSideSignSessionStore.shared.removeKeyStore(serialNumber: certificate.serialNumber)
    }
}

/// Adapter ký IPA qua SideSign.
/// ĐIỂM NỐI ĐÃ KIỂM CHỨNG:
/// - Đọc IPA: `Archive.Reader.open(at:)` + duyệt entry tìm
///   `Payload/*.app/Info.plist` (y hệt code cũ AppManager.readAppMetadata),
///   parse bằng `NVDIPAInfo.parseInfoPlist(_:)` của Core.
/// - Ký: `AppBundleSigner(team:keyStore:).signApp(at:provisioningProfiles:)`
///   (CodeSignerAPI; code cũ gọi qua typealias ALTSigner = AppBundleSigner).
/// - Pipeline trước khi ký (mẫu code cũ FetchProvisioningProfilesOperation +
///   DeviceRegistrationFlow, đúng thứ tự):
///   1. Team + Session từ kho phiên (team.identifier phải khớp teamID truyền vào).
///   2. KeyStore theo serial của cert — không có khóa riêng trên máy thì
///      `.noCertificate` (không bịa khóa).
///   3. Đăng ký thiết bị lên portal nếu UDID chưa có
///      (`fetchDevices` -> `registerDevice(name: UIDevice.current.name,
///      identifier: udid, type: .iPhone, ...)`) — profile team chỉ cài được
///      lên máy đã đăng ký.
///   4. Từng bundle (app chính + từng extension trong `AppBundle.appExtensions`):
///      tìm App ID (`fetchAppIDs`) hoặc tạo mới (`addAppID`), rồi tải profile
///      team (`downloadProvisioningProfile(for:isTeamProfile:deviceType:)`).
///   5. Giải nén IPA bằng Archive.Reader, ký thư mục .app, nén lại bằng
///      Archive.Writer -> IPA đã ký ở thư mục tạm.
/// - Map lỗi: `SignerError.missingProvisioningProfile` -> `.provisioningFailed`;
///   `.invalidApp` -> `.invalidIPA`; `DeveloperPortalError.
///   maximumAppIDLimitReached` -> `.appIDsExhausted(remaining: 0)`.
/// HẠN CHẾ ĐÃ BIẾT: Archive.Writer không giữ symlink (addFile đọc nội dung
/// file đích rồi ghi thành file thường) — app có framework symlink phức tạp
/// có thể ký xong nhưng chạy lỗi; cần kiểm chứng trên máy thật. Tên App ID
/// mới chỉ sanitize đơn giản (không dùng đúng hàm sanitizeAppIDName của code cũ).
final class NVDSideSignSigningAdapter: NVDSigningService {
    static func makeIfAvailable() -> NVDSigningService? {
        NVDSideSignSigningAdapter()
    }

    func readIPAInfo(at ipaURL: URL) throws -> NVDIPAInfo {
        // ĐIỂM NỐI ĐÃ KIỂM CHỨNG: Archive.Reader + NVDIPAInfo.parseInfoPlist.
        let reader: Archive.Reader
        do {
            reader = try Archive.Reader.open(at: ipaURL)
        } catch {
            throw NVDSigningError.invalidIPA(message: "Không mở được IPA: \(error)")
        }
        var plistData: Data?
        do {
            try reader.goToFirstFile()
            repeat {
                let filename = try reader.currentFilename()
                let components = filename.components(separatedBy: "/")
                if components.count == 3 && components[0] == "Payload"
                    && components[1].hasSuffix(".app") && components[2] == "Info.plist" {
                    plistData = try reader.readCurrentFile()
                    break
                }
            } while reader.goToNextFile()
        } catch {
            throw NVDSigningError.invalidIPA(message: "Không đọc được IPA: \(error)")
        }
        guard let data = plistData else {
            throw NVDSigningError.invalidIPA(message: "IPA thiếu Payload/*.app/Info.plist.")
        }
        return try NVDIPAInfo.parseInfoPlist(data)
    }

    func signIPA(at ipaURL: URL, certificate: NVDCertificateInfo,
                 account: NVDAppleAccount, teamID: String,
                 udid: String) async throws -> URL {
        let store = NVDSideSignSessionStore.shared
        guard let team = store.team,
              let session = store.authSession?.session else {
            throw NVDSigningError.signingFailed(
                message: "Chưa đăng nhập Apple ID — hãy đăng nhập trước.")
        }
        guard team.identifier == teamID else {
            throw NVDSigningError.provisioningFailed(
                message: "Team của phiên đăng nhập (\(team.identifier)) khác teamID yêu cầu (\(teamID)).")
        }
        guard let keyStore = store.keyStore(serialNumber: certificate.serialNumber) else {
            NVDDiagnosticsLog.shared.log(.sign,
                "Ký: không có khóa riêng của cert \(certificate.serialNumber) trên máy")
            throw NVDSigningError.noCertificate
        }
        let info = try readIPAInfo(at: ipaURL)
        NVDDiagnosticsLog.shared.log(.sign,
            "Ký: \(info.name) (\(info.bundleIdentifier)) bằng cert \(certificate.serialNumber)")
        do {
            try await Self.ensureDeviceRegistered(udid: udid, team: team, session: session)
            let extractedDir = try Self.extractIPA(at: ipaURL)
            defer { try? FileManager.default.removeItem(at: extractedDir) }
            guard let appURL = Self.mainAppURL(in: extractedDir),
                  let appBundle = AppBundle(fileURL: appURL) else {
                throw NVDSigningError.invalidIPA(
                    message: "Không tìm thấy thư mục .app trong Payload sau khi giải nén.")
            }
            let bundles = ([appBundle] + Array(appBundle.appExtensions))
                .sorted { $0.bundleIdentifier < $1.bundleIdentifier }
            var profiles: [ProvisioningProfile] = []
            for bundle in bundles {
                let appID = try await Self.ensureAppID(
                    for: bundle, team: team, session: session)
                let profile = try await DeveloperPortal.shared.downloadProvisioningProfile(
                    for: appID, isTeamProfile: true, deviceType: .iPhone,
                    team: team, session: session)
                profiles.append(profile)
            }
            let signer = AppBundleSigner(team: team, keyStore: keyStore)
            try await signer.signApp(at: appURL, provisioningProfiles: profiles)
            let signedURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("NVD-signed-\(UUID().uuidString).ipa")
            try Self.zipDirectory(extractedDir, to: signedURL)
            NVDDiagnosticsLog.shared.log(.sign, "Ký xong: \(signedURL.lastPathComponent)")
            return signedURL
        } catch let error as NVDSigningError {
            throw error
        } catch {
            throw Self.mapSigningError(error)
        }
    }

    /// Đăng ký UDID lên portal nếu chưa có (mẫu DeviceRegistrationFlow).
    private static func ensureDeviceRegistered(udid: String, team: Team, session: Session) async throws {
        let devices = try await DeveloperPortal.shared.fetchDevices(for: team, session: session)
        if devices.contains(where: {
            $0.identifier.caseInsensitiveCompare(udid) == .orderedSame
        }) {
            return
        }
        #if canImport(UIKit)
        let deviceName = await MainActor.run { UIDevice.current.name }
        #else
        let deviceName = "iPhone"
        #endif
        do {
            _ = try await DeveloperPortal.shared.registerDevice(
                name: deviceName, identifier: udid, type: .iPhone, team: team, session: session)
        } catch let error as DeveloperPortalError {
            // Đua đăng ký (máy đã đăng ký giữa chừng) thì coi như đã có.
            if case .deviceAlreadyRegistered = error { return }
            throw error
        }
    }

    /// Tìm App ID theo bundle ID, chưa có thì tạo mới (mẫu
    /// FetchProvisioningProfilesOperation.registerAppID).
    private static func ensureAppID(for bundle: AppBundle, team: Team, session: Session) async throws -> AppID {
        let appIDs = try await DeveloperPortal.shared.fetchAppIDs(for: team, session: session)
        if let existing = appIDs.first(where: {
            $0.bundleIdentifier.lowercased() == bundle.bundleIdentifier.lowercased()
        }) {
            return existing
        }
        return try await DeveloperPortal.shared.addAppID(
            withName: sanitizeAppIDName(bundle.name, bundleIdentifier: bundle.bundleIdentifier),
            bundleIdentifier: bundle.bundleIdentifier, team: team, session: session)
    }

    /// Tên App ID chỉ giữ chữ/số/khoảng trắng/gạch — sanitize đơn giản, chưa
    /// dùng đúng hàm sanitizeAppIDName của code cũ (xem báo cáo M7).
    private static func sanitizeAppIDName(_ name: String, bundleIdentifier: String) -> String {
        let cleaned = name
            .components(separatedBy: CharacterSet.alphanumerics.union(.whitespaces).inverted)
            .joined(separator: " ")
            .split(separator: " ").joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? bundleIdentifier : String(cleaned.prefix(64))
    }

    /// Giải nén IPA ra thư mục tạm bằng Archive.Reader.
    private static func extractIPA(at ipaURL: URL) throws -> URL {
        let reader = try Archive.Reader.open(at: ipaURL)
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NVD-sign-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try reader.goToFirstFile()
        repeat {
            let filename = try reader.currentFilename()
            let destination = dir.appendingPathComponent(filename)
            // Tạo thư mục cha trước — Archive chỉ tạo thư mục khi gặp đúng
            // entry thư mục, còn file có thể tới trước trong central directory.
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try reader.extractCurrentFile(to: destination)
        } while reader.goToNextFile()
        return dir
    }

    /// Thư mục .app trong Payload sau khi giải nén.
    private static func mainAppURL(in extractedDir: URL) -> URL? {
        let payload = extractedDir.appendingPathComponent("Payload")
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: payload, includingPropertiesForKeys: nil) else { return nil }
        return entries.first(where: { $0.pathExtension == "app" })
    }

    /// Nén lại thư mục đã ký thành IPA bằng Archive.Writer.
    private static func zipDirectory(_ dir: URL, to ipaURL: URL) throws {
        let writer = try Archive.Writer.create(at: ipaURL)
        let enumerator = FileManager.default.enumerator(
            at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [])
        var paths: [URL] = []
        while let url = enumerator?.nextObject() as? URL { paths.append(url) }
        paths.sort { $0.path < $1.path }
        for url in paths {
            let relative = url.path.replacingOccurrences(of: dir.path + "/", with: "")
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            if isDir.boolValue {
                try writer.writeFile(path: relative + "/", data: nil, permissions: 0o755)
            } else {
                try writer.addFile(at: url, pathInZip: relative)
            }
        }
        try writer.close()
    }

    private static func mapSigningError(_ error: Error) -> NVDSigningError {
        if let error = error as? NVDSigningError { return error }
        if let error = error as? SignerError {
            switch error {
            case .missingProvisioningProfile:
                return .provisioningFailed(message: error.localizedDescription)
            case .invalidApp, .missingAppBundle, .missingInfoPlist:
                return .invalidIPA(message: error.localizedDescription)
            case .unknown:
                return .signingFailed(message: error.localizedDescription)
            }
        }
        if let error = error as? DeveloperPortalError {
            switch error {
            case .maximumAppIDLimitReached:
                return .appIDsExhausted(remaining: 0)
            case .incorrectCredentials:
                return .signingFailed(message: "Phiên đăng nhập hết hạn — hãy đăng nhập lại.")
            default:
                return .signingFailed(message: error.localizedDescription)
            }
        }
        return .signingFailed(message: "\(error)")
    }
}

#else

/// Chưa nối SideSign (skeleton / VM Linux): không có service thật.
/// UseCase nhận service = nil và trả lỗi "chưa nối dây" phân biệt được —
/// app vẫn mở, vẫn xem log, không crash. Cụ thể: NVDSignInUseCase.signIn
/// throw NVDAuthError.authNotLinked, NVDCertificatesUseCase throw
/// NVDCertificateError.certificatesNotLinked, NVDInstallUseCase throw
/// NVDInstallError.signing(.signingNotLinked) khi service tương ứng là nil.
enum NVDSideSignAuthAdapter {
    static func makeIfAvailable() -> NVDAppleAuthService? { nil }
}

enum NVDSideSignAnisetteAdapter {
    static func makeIfAvailable() -> NVDAnisetteService? { nil }
}

enum NVDSideSignCertificatesAdapter {
    static func makeIfAvailable() -> NVDCertificatesService? { nil }
}

enum NVDSideSignSigningAdapter {
    static func makeIfAvailable() -> NVDSigningService? { nil }
}

#endif
