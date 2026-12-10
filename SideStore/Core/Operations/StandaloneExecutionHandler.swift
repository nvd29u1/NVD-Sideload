//
//  StandaloneExecutionHandler.swift
//  NVD Sideload
//
//  Created by Magesh K on 8/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import Foundation
import SideSign

protocol AnisetteServerHandler: AnyObject {
    func warnOutdatedAnisetteServer() async throws -> Bool
    // NVD 1.2 build 1: dong trang thai tien trinh Anisette (dang thu may
    // chu khac, dang lam moi danh sach...). Mac dinh rong de cac handler
    // cu khong can trien khai.
    func anisetteStatus(_ message: String) async
}

extension AnisetteServerHandler {
    func anisetteStatus(_ message: String) async {}
}

enum ProvisioningErrorDecision {
    case retry
    case cancel
    case skip
}

enum RevokeDecision {
    case keepExisting
    case revokeSelected([ALTX509Certificate])
}

protocol SignInHandler: AnyObject, CertificateProvisioningHandler, DeviceProvisioningHandler, CodeSignValidationHandler {
    func credentials() async throws -> (String, String)
    func verificationCode(for request: TwoFactorRequest) async throws -> TwoFactorResponse
    func accountRepair(url: URL, message: String) async -> AccountRepairDecision
    func handleSignInResult(_ result: Result<(ALTAccount, ALTAppleAPISession), Error>) async
    
    func resolveTeam(_ teams: [ALTTeam]) async throws -> ALTTeam
    func resolveProvisioningError(_ error: Error) async -> ProvisioningErrorDecision
    func resolvePostAuth() async

    // NVD 1.2 build 1: dong trang thai tien trinh dang nhap (dang thu lai
    // lan 2/3...). Chi SignInFlowHandler trien khai (duy nhat conformer).
    func signInStatus(_ message: String) async
    
    func resolveRevocation(certificates: [ALTX509Certificate], teamType: ALTTeamType) async throws -> RevokeDecision
    
    func showCertificateSkipAcknowledgment() async
    func showDeviceRegistrationSkipAcknowledgment() async
    
    func complete() async
}

