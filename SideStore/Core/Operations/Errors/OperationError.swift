//
//  OperationError.swift
//  NVD Sideload
//
//  Created by Magesh K on 3/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import Foundation
import SideSign

public enum OperationError: LocalizedError, CustomNSError, Sendable, Equatable {
    case noInstalledApps
    case noSources
    case notAuthenticated
    case timedOut
    case unableToConnectSideJIT
    case unableToRespondSideJITDevice
    case unknownResult

    case cacheClearError(errors: [String])
    case certificateExpired(appName: String)
    case certificateRevoked(appName: String)
    case customCertificateExpired(appName: String, activeTeam: String)
    case customCertificateRevoked(appName: String, activeTeam: String)
    case forbidden(failureReason: String, file: String = #fileID, line: UInt = #line)
    case invalidApp(reason: String)
    case invalidPairingFile(reason: String)
    case invalidParameters(String)
    case invalidResponse(reason: String)
    case invalidVPN(reason: String)
    case minimuxerNotStarted(reason: String)
    case missingAppBundle(reason: String)
    case missingAppGroup(name: String)
    case missingInfoPlist(reason: String)
    case missingProvisioningProfile(reason: String)
    case missingUpdate(appName: String)
    case noConnection(reason: String)
    case noDevice(reason: String)
    case noVPN(reason: String)
    case notReachable(reason: String)
    case openAppFailed(name: String)
    case pairingNotComplete(reason: String)
    case pledgeInactive(appName: String)
    case SideJITIssue(error: String)
    case unknownUDID(reason: String)

    // NVD 1.2 build 1: loi dang nhap/Anisette than thien (port tu
    // SuperStore, chuoi tieng Viet — xem SignInFailure ben duoi).
    case anisetteServerUnavailable(attempted: Int, lastStatusCode: Int?)
    case anisetteIdentityRejected
    case anisetteIdentityMismatch
    case grandSlamIdentityRejected(code: Int)
    case signInRateLimited
    case signInEndpointUnavailable(statusCode: Int?)

    // NVD 1.2 build 1: loi khi bat LocalDevVPN de gia han (che do "chi
    // bat VPN khi gia han"). `reason` la cau tieng Viet day du.
    case refreshVPNFailed(reason: String)

    public static var cancelled: CancellationError { CancellationError() }

    public var rawDescription: String {
        switch self {
        case .noInstalledApps:
            return "There are no active sideloaded apps to refresh."
        case .noSources:
            return "There are no NVD Sideload sources."
        case .notAuthenticated:
            return "You are not signed in."
        case .timedOut:
            return "The operation timed out."
        case .unableToConnectSideJIT:
            return "Unable to connect to SideJITServer. Please check that you are on the same Wi-Fi of and your Firewall has been set correctly on your server."
        case .unableToRespondSideJITDevice:
            return "SideJITServer is unable to connect to your iDevice. Please make sure you have paired your iDevice by running 'SideJITServer -y', or try refreshing SideJITServer from Settings."
        case .unknownResult:
            return "The operation returned an unknown result."

        case .cacheClearError(let errors):
            return "An error occurred while clearing the cache: \(errors.joined(separator: "\n"))"
        case .certificateExpired(let appName):
            return "The signing certificate used to install “\(appName)” has expired. Please re-sign or reinstall the app."
        case .certificateRevoked(let appName):
            return "The signing certificate used to install “\(appName)” was revoked on the Apple Developer portal. Please re-sign or reinstall the app."
        case .customCertificateExpired(_, let activeTeam):
            return "Your active custom/third-party signing certificate (Team: \(activeTeam)) has expired.\n\nIf you did not intend to use a custom certificate, please reset it in Settings -> Advanced -> Certificates."
        case .customCertificateRevoked(_, let activeTeam):
            return "Your active custom/third-party signing certificate (Team: \(activeTeam)) was revoked on the Developer Portal.\n\nIf you did not intend to use a custom certificate, please reset it in Settings -> Advanced -> Certificates."
        case .forbidden(let reason, _, _):
            return reason
        case .invalidApp(let reason):
            return "The app is in an invalid format: \(reason)"
        case .invalidPairingFile(let reason):
            return "The current pairing file is invalid. Reason: \(reason)\n\nPlease make sure to input a valid pairing file! If the issue persists, replace your pairing with iloader or idevice_pair."
        case .invalidParameters(let msg):
            return "Invalid parameters: \n\(msg)"
        case .invalidResponse(let reason):
            return "Invalid server response: \(reason)"
        case .invalidVPN(let reason):
            return "VPN Connection Error:\n\(reason)\n\nPlease make sure \(RefreshVPNController.currentProvider.displayName) is connected and running properly."
        case .minimuxerNotStarted(let reason):
            return "Minimuxer has not been started yet: \(reason)\n\nPlease complete pairing or start minimuxer before performing operations."
        case .missingAppBundle(let reason):
            return "The app bundle could not be found: \(reason)"
        case .missingAppGroup(let name):
            return "NVD Sideload's shared app group “\(name)” could not be accessed."
        case .missingInfoPlist(let reason):
            return "The app's Info.plist could not be found: \(reason)"
        case .missingProvisioningProfile(let reason):
            return "A provisioning profile for the app could not be found: \(reason)"
        case .missingUpdate(let appName):
            return "No supported update could be found for “\(appName)”."
        case .noConnection(let reason):
            return "Network Connection Error:\n\(reason)\n\nPlease connect to Wi-Fi before attempting further operations."
        case .noDevice(let reason):
            return "Không tới được máy:\n\(reason)\n\nKiểm tra lại mục Cấu hình kết nối trong Cài đặt."
        case .noVPN(let reason):
            return "Lỗi kết nối VPN:\n\(reason)\n\nKiểm tra lại \(RefreshVPNController.currentProvider.displayName) đã kết nối chưa, hoặc bật đồng bộ qua Wi-Fi cho máy này rồi thử lại."
        case .notReachable(let reason):
            return reason.isEmpty ? "Device is not reachable at the specified IP or Endpoint." : reason
        case .openAppFailed(let name):
            return "NVD Sideload was denied permission to launch \(name)."
        case .pairingNotComplete(let reason):
            return "Pairing Required: \(reason)\n\nWithout pairing, NVD Sideload operations cannot connect to your device. Please pair this iPhone on the device."
        case .pledgeInactive(let appName):
            return "Your pledge is no longer active. Please renew it to continue using \(appName) normally."
        case .SideJITIssue(let error):
            return "An error occurred while using SideJIT: \(error)"
        case .unknownUDID(let reason):
            return "NVD Sideload could not determine this device's UDID: \(reason)\n\nPlease replace your pairing using iloader or idevice_pair."
        case .anisetteServerUnavailable(let attempted, let lastStatusCode):
            let statusText = lastStatusCode.map { " (mã HTTP cuối: \($0))" } ?? ""
            if attempted <= 1 {
                return "Máy chủ Anisette không phản hồi\(statusText).\n\nLỗi thường do máy chủ gặp sự cố, không phải do tài khoản. Thử lại sau vài phút hoặc chọn máy chủ khác trong Cài đặt → Máy chủ Anisette."
            }
            return "Đã thử \(attempted) máy chủ Anisette nhưng không máy chủ nào phản hồi\(statusText).\n\nLỗi thường do máy chủ gặp sự cố, không phải do tài khoản. Thử lại sau vài phút hoặc chọn máy chủ khác trong Cài đặt → Máy chủ Anisette."
        case .anisetteIdentityRejected:
            return "Apple từ chối danh tính máy dùng để đăng nhập (mã -80046).\n\nMáy chủ Anisette đã tạo dữ liệu danh tính mà Apple không còn chấp nhận, thường gặp ở máy chủ Anisette chạy trên Android.\n\nChuyển sang máy chủ Anisette chạy trên macOS hoặc bật On-Device Anisette trong Cài đặt → Máy chủ Anisette, rồi đăng nhập lại."
        case .anisetteIdentityMismatch:
            return "Apple từ chối đăng nhập vì dữ liệu Anisette không khớp với máy mà nó khai báo (mã -80045).\n\nLỗi này xảy ra khi dữ liệu danh tính và thông tin máy đến từ hai nguồn khác nhau.\n\nDùng một máy chủ Anisette cố định, đặt lại danh tính Anisette trong Cài đặt → Máy chủ Anisette, rồi đăng nhập lại."
        case .grandSlamIdentityRejected(let code):
            return "Apple chưa nhận danh tính máy dùng để đăng nhập (mã \(code)).\n\nLỗi ở bước đầu đăng nhập, trước khi kiểm tra mật khẩu, nên không phải sai mật khẩu hay tài khoản. Ứng dụng đã tự đổi danh tính và thử lại; vẫn lỗi thì chờ một lúc, đổi mạng rồi đăng nhập lại một lần, không thử lặp liên tục tránh bị Apple giới hạn."
        case .signInRateLimited:
            return "Apple đang giới hạn đăng nhập đối với tài khoản hoặc thiết bị này (mã -22411).\n\nĐã đăng nhập hoặc nhập mã xác minh quá nhiều lần trong thời gian ngắn. Thử lại liên tục sẽ kéo dài thời gian bị chặn.\n\nChờ khoảng 1 giờ rồi đăng nhập lại."
        case .signInEndpointUnavailable(let statusCode):
            let statusText = statusCode.map { " (HTTP \($0))" } ?? ""
            return "Máy chủ đăng nhập của Apple trả về trang lỗi thay vì phản hồi\(statusText).\n\nThường là sự cố tạm thời phía Apple hoặc máy chủ Anisette đang gặp sự cố.\n\nChờ một lát rồi thử lại, hoặc chọn máy chủ Anisette khác trong Cài đặt → Máy chủ Anisette."
        case .refreshVPNFailed(let reason):
            return reason
        }
    }

    public var errorDescription: String? {
        return self.failureReason
    }

    public var failureReason: String? {
        return NSLocalizedString(self.rawDescription, comment: "")
    }

    public var recoverySuggestion: String? {
        switch self {
        case .invalidPairingFile:
            return NSLocalizedString("Pair this iPhone on the device.", comment: "")
        case .invalidVPN, .noVPN:
            return String(format: NSLocalizedString("Make sure %@ is connected and running!", comment: ""), RefreshVPNController.currentProvider.displayName)
        case .noConnection:
            return NSLocalizedString("Connect to a Wi-Fi network, Bridge or a Wired network connection!", comment: "")
        case .anisetteServerUnavailable:
            return NSLocalizedString("Chọn máy chủ Anisette khác, hoặc thử lại sau.", comment: "")
        case .anisetteIdentityRejected, .anisetteIdentityMismatch:
            return NSLocalizedString("Dùng máy chủ Anisette chạy trên macOS hoặc On-Device Anisette, và không đổi máy chủ liên tục.", comment: "")
        case .grandSlamIdentityRejected:
            return NSLocalizedString("Chờ một lúc, đổi mạng rồi đăng nhập lại một lần.", comment: "")
        case .signInRateLimited:
            return NSLocalizedString("Chờ khoảng 1 giờ rồi đăng nhập lại.", comment: "")
        case .signInEndpointUnavailable:
            return NSLocalizedString("Thử lại sau, hoặc đổi máy chủ Anisette.", comment: "")
        default:
            return nil
        }
    }
}

// MARK: - NVD 1.2 build 1: phan loai loi dang nhap (port tu SuperStore)
//
// Dich loi tho tu Apple/may chu Anisette thanh 5 loi tieng Viet o tren.
// LECH BAT BUOC so voi SuperStore: classify() KHONG map "-45063" /
// "ADIProvisioningStart" thanh loi may chu — loi ADI local -45063
// thuoc ve build 6 (SignInOperation.isLocalADIError) va phai duoc
// kiem tra truoc moi phan loai nao o day.

public enum AppleSignInErrorCodes {
    public static let anisetteRejected = -80046
    public static let machineIdentityMismatch = -80045
    public static let rateLimited = -22411
    // GrandSlam buoc init, truoc kiem tra mat khau (hoc Freeside:
    // phan loai ro tung ma thay vi gop chung loi dang nhap).
    public static let grandSlamIdentityRejected = -20970
    public static let deviceIDMismatch = -22410
    public static let environmentMismatch = -29004
}

public enum SignInFailure {
    public enum Classification {
        case serverUnavailable(statusCode: Int?)
        case endpointUnavailable(statusCode: Int?)
        case identityRejected
        case identityMismatch
        case grandSlamIdentityRejected(code: Int)
        case rateLimited

        public var statusCode: Int? {
            switch self {
            case .serverUnavailable(let code), .endpointUnavailable(let code):
                return code
            default:
                return nil
            }
        }

        public var isServerSide: Bool {
            switch self {
            case .serverUnavailable, .endpointUnavailable:
                return true
            default:
                return false
            }
        }
    }

    public static func classify(_ error: Error) -> Classification? {
        let error = unwrapped(error)

        if let serverError = error as? SideSign.ServerError {
            switch serverError {
            case .underlyingError(let code, _):
                switch code {
                case AppleSignInErrorCodes.anisetteRejected:
                    return .identityRejected
                case AppleSignInErrorCodes.machineIdentityMismatch:
                    return .identityMismatch
                case AppleSignInErrorCodes.rateLimited:
                    return .rateLimited
                case AppleSignInErrorCodes.grandSlamIdentityRejected,
                     AppleSignInErrorCodes.deviceIDMismatch,
                     AppleSignInErrorCodes.environmentMismatch:
                    return .grandSlamIdentityRejected(code: code)
                default:
                    return nil
                }
            case .invalidResponseFormat(let raw), .badServerResponse(_, let raw):
                if looksLikeMarkup(raw) {
                    return .endpointUnavailable(statusCode: statusCode(in: raw))
                }
                return nil
            case .missingKey:
                return nil
            }
        }

        let nsCode = (error as NSError).code
        if nsCode == AppleSignInErrorCodes.grandSlamIdentityRejected
            || nsCode == AppleSignInErrorCodes.deviceIDMismatch
            || nsCode == AppleSignInErrorCodes.environmentMismatch {
            return .grandSlamIdentityRejected(code: nsCode)
        }

        if let anisetteError = error as? SideSign.AnisetteError {
            switch anisetteError {
            case .badServerResponse(let statusCode, let payload):
                if statusCode >= 500 || statusCode == 429 || statusCode <= 0 || looksLikeMarkup(payload) {
                    return .serverUnavailable(statusCode: statusCode > 0 ? statusCode : nil)
                }
                return nil
            case .invalidAnisetteData:
                return .serverUnavailable(statusCode: nil)
            default:
                return nil
            }
        }

        return nil
    }

    public static func shouldRetryOnAnotherServer(_ error: Error) -> Bool {
        let error = unwrapped(error)

        if error is URLError {
            return true
        }
        if let anisetteError = error as? SideSign.AnisetteError {
            switch anisetteError {
            case .outdatedV1Server, .invalidURL:
                return true
            default:
                break
            }
        }
        guard let classification = classify(error) else {
            return false
        }
        switch classification {
        case .serverUnavailable, .endpointUnavailable:
            return true
        case .identityRejected, .identityMismatch, .grandSlamIdentityRejected, .rateLimited:
            return false
        }
    }

    public static func normalized(_ error: Error) -> Error {
        guard let classification = classify(error) else {
            return error
        }
        switch classification {
        case .serverUnavailable(let statusCode):
            return OperationError.anisetteServerUnavailable(attempted: 1, lastStatusCode: statusCode)
        case .endpointUnavailable(let statusCode):
            return OperationError.signInEndpointUnavailable(statusCode: statusCode)
        case .identityRejected:
            return OperationError.anisetteIdentityRejected
        case .identityMismatch:
            return OperationError.anisetteIdentityMismatch
        case .grandSlamIdentityRejected(let code):
            return OperationError.grandSlamIdentityRejected(code: code)
        case .rateLimited:
            return OperationError.signInRateLimited
        }
    }

    /// Nhu normalized(), nhung giu lai tieu de goc cua loi (vd "Failed
    /// to Sign In" tren toast) thay vi de tieu de mac dinh.
    public static func normalizedForDisplay(_ error: Error) -> Error {
        let normalized = normalized(error)
        guard normalized is OperationError, !(error is OperationError),
              let title = (error as NSError).localizedTitle else {
            return normalized
        }
        return (normalized as NSError).withLocalizedTitle(title)
    }

    /// Tom tat ngan cho debug log: ma HTTP neu co, neu khong thi 120
    /// ky tu dau cua mo ta loi.
    public static func logSummary(_ error: Error) -> String {
        if let classification = classify(error), let statusCode = classification.statusCode {
            return "HTTP \(statusCode) (trang lỗi HTML)"
        }
        let description = error.localizedDescription
        if description.count > 120 {
            return String(description.prefix(120)) + "…"
        }
        return description
    }

    public static func looksLikeMarkup(_ payload: String) -> Bool {
        let head = payload.lowercased().prefix(512)
        return head.contains("<html") || head.contains("<!doctype") || head.contains("<body") || head.contains("<head")
    }

    /// Tìm mã HTTP trong payload (chỉ để hiển thị). NVD fix: chỉ nhận
    /// số 3 chữ số khi đứng sau "http" (vd "HTTP 503") — trước đây số
    /// 3 chữ số bất kỳ trong payload (vd base64) cũng bị đọc nhầm
    /// thành mã HTTP.
    public static func statusCode(in payload: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: #"http[^0-9]{0,10}([0-9]{3})\b"#, options: .caseInsensitive),
              let match = regex.firstMatch(in: payload, options: [], range: NSRange(location: 0, length: payload.utf16.count)),
              match.numberOfRanges > 1,
              let codeRange = Range(match.range(at: 1), in: payload),
              let code = Int(payload[codeRange]),
              (100...599).contains(code) else {
            return nil
        }
        return code
    }

    private static func unwrapped(_ error: Error) -> Error {
        if let wrapped = error as? ALTWrappedError {
            return unwrapped(wrapped.wrappedError)
        }
        return error
    }
}
