//
//  AuthManager.swift
//  NVD Sideload
//
//  Created by Magesh K on 1/8/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

@preconcurrency import UIKit
import Foundation
import SideSign
import CoreData

public final class AuthManager: @unchecked Sendable {
    public static let shared = AuthManager()
    
    private var portalProxy: DeveloperPortalProxyWithAuth {
        DeveloperPortalProxy.shared as! DeveloperPortalProxyWithAuth
    }
    
    private init() {}
    
    private var team: ALTTeam?
    private var session: ALTAppleAPISession?
    private let stateLock = NSLock()

    // NVD 1.2 build 1 (multi-account): cache phien/team theo tung tai
    // khoan (khoa theo Account.identifier). `team`/`session` o tren giu
    // lam cache cua tai khoan mac dinh (active) — code cu doc qua cac
    // ham khong tham so se thay hanh vi y nhu cu. Pipeline chay dong
    // thoi (withThrowingTaskGroup) nen doc/ghi dict phai qua lock, khong
    // duoc dung bien "tai khoan hien tai" dung chung.
    private var teamsByAccount: [String: ALTTeam] = [:]
    private var sessionsByAccount: [String: ALTAppleAPISession] = [:]
    // NVD 1.2 build 1: team identifier -> account identifier. Team giai
    // tu DB (ALTTeam(identifier:name:type:)) khong mang account, nen
    // DeveloperPortalProxy tra accountID qua bang nay khi can lay phien.
    private var teamAccountIDs: [String: String] = [:]
    private let accountStateLock = NSLock()

    /// Account identifier cua mot team (neu biet) — dung de lay phien
    /// dung tai khoan cho cac cuoc goi Developer Portal.
    public func accountID(forTeamIdentifier teamID: String) -> String? {
        accountStateLock.withLock { teamAccountIDs[teamID] }
    }

    public var isAuthenticated: Bool {
        let hasEmail = Keychain.shared.appleIDEmailAddress != nil
        let hasPassword = Keychain.shared.appleIDPassword != nil
        let hasToken = Keychain.shared.appleIDXcodeToken != nil
        return hasEmail && (hasPassword || hasToken)
    }
    
    public var currentAppleID: String? {
        get { Keychain.shared.appleIDEmailAddress }
        set { Keychain.shared.appleIDEmailAddress = newValue }
    }
    
    public var password: String? {
        get { Keychain.shared.appleIDPassword }
        set { Keychain.shared.appleIDPassword = newValue }
    }
    
    public var adsid: String? {
        get { Keychain.shared.appleIDAdsid }
        set { Keychain.shared.appleIDAdsid = newValue }
    }
    
    public var xcodeToken: String? {
        get { Keychain.shared.appleIDXcodeToken }
        set { Keychain.shared.appleIDXcodeToken = newValue }
    }

    public var idmsToken: String? {
        get { Keychain.shared.appleIDIdmsToken }
        set { Keychain.shared.appleIDIdmsToken = newValue }
    }

    public var petToken: String? {
        get { Keychain.shared.appleIDPetToken }
        set { Keychain.shared.appleIDPetToken = newValue }
    }

    public var sessionKey: Data? {
        get { Keychain.shared.appleIDSessionKey }
        set { Keychain.shared.appleIDSessionKey = newValue }
    }

    public var tokenCookie: Data? {
        get { Keychain.shared.appleIDTokenCookie }
        set { Keychain.shared.appleIDTokenCookie = newValue }
    }

    public var xcodeTokenExpirationDate: Date? {
        get {
            guard let raw = Keychain.shared.appleIDTokenExpirationDate else { return nil }
            return ISO8601DateFormatter().date(from: raw)
        }
        set {
            Keychain.shared.appleIDTokenExpirationDate = newValue.map { ISO8601DateFormatter().string(from: $0) }
        }
    }

    /// Luu phien vua dang nhap/xac thuc xong vao slot global (tai
    /// khoan mac dinh) + cache trong bo nho — port lekhanh9 59f880e2
    /// (GrandSlam apptokens: idmsToken/petToken/sessionKey/
    /// tokenCookie/han token de tu gia han khong can 2FA).
    public func persistSession(_ session: ALTAppleAPISession) {
        self.adsid = session.dsid
        self.xcodeToken = session.authToken
        self.idmsToken = session.idmsToken
        self.petToken = session.petToken
        self.sessionKey = session.sessionKey
        self.tokenCookie = session.tokenCookie
        self.xcodeTokenExpirationDate = session.expirationDate
        self.stateLock.withLock {
            self.session = session
        }
    }

    /// NVD 1.2 build 6 (da tai khoan): nhu persistSession nhung ghi
    /// vao khoang rieng cua tai khoan do, khong cham slot global
    /// (slot global chi dong bo khi tai khoan nay la mac dinh —
    /// mirrorCredentialsToGlobal). Dung khi gia han phien cua mot
    /// tai khoan cu the; SignInOperation ghi thang vao struct
    /// AccountCredentials theo luong hien co cua no.
    public func persistSession(_ session: ALTAppleAPISession, forAccountID accountID: String) {
        var credentials = Keychain.shared.credentials(forAccount: accountID) ?? Keychain.AccountCredentials()
        credentials.adsid = session.dsid
        credentials.xcodeToken = session.authToken
        credentials.idmsToken = session.idmsToken
        credentials.petToken = session.petToken
        credentials.sessionKey = session.sessionKey
        credentials.tokenCookie = session.tokenCookie
        credentials.tokenExpirationDate = session.expirationDate.map { ISO8601DateFormatter().string(from: $0) }
        Keychain.shared.setCredentials(credentials, forAccount: accountID)
        accountStateLock.withLock {
            self.sessionsByAccount[accountID] = session
        }
    }

    private var canSilentlyRefresh: Bool {
        let hasAppTokenCreds = (self.idmsToken != nil || self.petToken != nil)
            && self.sessionKey != nil
            && self.tokenCookie != nil
        let hasCredentials = (self.currentAppleID?.isEmpty == false) && (self.password?.isEmpty == false)
        return hasAppTokenCreds || hasCredentials
    }

    private func canSilentlyRefresh(forAccountID accountID: String) -> Bool {
        guard let credentials = Keychain.shared.credentials(forAccount: accountID) else { return false }
        let hasAppTokenCreds = (credentials.idmsToken != nil || credentials.petToken != nil)
            && credentials.sessionKey != nil
            && credentials.tokenCookie != nil
        let hasCredentials = (credentials.email?.isEmpty == false) && (credentials.password?.isEmpty == false)
        return hasAppTokenCreds || hasCredentials
    }

    private func tokenExpirationDate(forAccountID accountID: String) -> Date? {
        guard let raw = Keychain.shared.credentials(forAccount: accountID)?.tokenExpirationDate else { return nil }
        return ISO8601DateFormatter().date(from: raw)
    }
    
    public var hasStoredPassword: Bool {
        return Keychain.shared.appleIDPassword != nil
    }
    
    public var hasStoredXcodeToken: Bool {
        return Keychain.shared.appleIDXcodeToken != nil
    }
    
    /// Dang xuat mot tai khoan. Khong tham so = tai khoan mac dinh (hanh
    /// vi cu: xoa cert tuy chon, huy kich hoat account/team active, xoa
    /// thong tin dang nhap global). Co accountID = chi dang xuat tai
    /// khoan do: xoa cache + thong tin dang nhap + cert rieng cua no, huy
    /// kich hoat account/team cua no; khong cham tai khoan mac dinh,
    /// khong cham Anisette.
    public func signOut(
        accountID: String? = nil,
        keepCertificate: Bool = false,
        keepAnisetteData: Bool = true,
        keepAnisetteHeaders: Bool = true,
        keepSideSignHeaders: Bool = true
    ) async {
        if let accountID {
            accountStateLock.withLock {
                self.sessionsByAccount[accountID] = nil
                self.teamsByAccount[accountID] = nil
            }
            Keychain.shared.removeCredentials(forAccount: accountID)
            await DatabaseManager.shared.deactivateAccountAndTeam(accountID: accountID)
            debugLog("[AuthManager] Signed out account \(accountID). Default account untouched.")
            return
        }
        self.session = nil
        self.team = nil
        if !keepCertificate {
            debugLog("[AuthManager] Clearing signing certificate in cert manager and keychain.")
            CertificateManager.shared.clearActiveCertificate()
            debugLog("[AuthManager] Cleared signing certificate in cert manager and keychain.")

        } else {
            debugLog("[AuthManager] Preserved signing certificate in cert manager and keychain.")
        }
        debugLog("[AuthManager] Clearing account and team info in database.")
        await DatabaseManager.shared.deactivateActiveAccountAndTeam()
        debugLog("[AuthManager] Cleared account and team info in database.")

        debugLog("[AuthManager] Clearing sign-in info from keychain.")
        Keychain.shared.clearSignInInfo(keepAnisetteData: keepAnisetteData)
        debugLog("[AuthManager] Cleared sign-in info from keychain.")

        if !keepAnisetteHeaders {
            debugLog("[AuthManager] Resetting Anisette header customizations to defaults.")
            AnisetteConfigManager.shared.resetToDefaults()
        }

        if !keepSideSignHeaders {
            debugLog("[AuthManager] Resetting SideSign header customizations to defaults.")
            SideSignConfigManager.shared.resetToDefaults()
        }

        AnisetteDataManager.shared.clearCache()
    }
    
    @discardableResult
    public func getAuthenticatedSession(accountID: String? = nil) async throws -> ALTAppleAPISession {
        // NVD 1.2 build 1: phien dang nhap theo tung tai khoan. Khong
        // tham so = tai khoan mac dinh (doc slot global, hanh vi cu).
        // Co accountID = doc slot rieng `account.<id>.*`; khoa gop
        // (coalescer) cung tach theo tai khoan de 2 tai khoan khong gop
        // chung mot lan lay phien.
        // NVD 1.2 build 6: token sap het han thi tu gia han im lang
        // (refreshAuthenticatedSession) thay vi tra phien het han.
        if let accountID {
            return try await TaskChainCoalescer.shared.coalesce(key: "apple_auth_session.\(accountID)") {
                let session = try await self.buildSessionFromKeychain(accountID: accountID)
                if let exp = self.tokenExpirationDate(forAccountID: accountID),
                   Date().addingTimeInterval(180) >= exp,
                   self.canSilentlyRefresh(forAccountID: accountID),
                   let refreshed = try? await self.refreshAuthenticatedSession(failedAuthToken: nil, accountID: accountID)
                {
                    return refreshed
                }
                return session
            }
        }
        return try await TaskChainCoalescer.shared.coalesce(key: "apple_auth_session") {
            let session = try await self.buildSessionFromKeychain()
            if let exp = self.xcodeTokenExpirationDate,
               Date().addingTimeInterval(180) >= exp,
               self.canSilentlyRefresh,
               let refreshed = try? await self.refreshAuthenticatedSession(failedAuthToken: nil)
            {
                return refreshed
            }
            return session
        }
    }

    /// NVD 1.2 build 6 (port lekhanh9 59f880e2): tu gia han phien
    /// het han ma khong hoi lai mat khau/2FA. Tang 1: doi token
    /// com.apple.gs.xcode.auth truc tiep qua idmsToken/petToken +
    /// sessionKey + tokenCookie da luu. Tang 2: dang nhap lai im
    /// lang bang SRP voi mat khau da luu (thiet bi da tin cay).
    /// accountID = nil la tai khoan mac dinh (slot global); co
    /// accountID thi doc/ghi khoang rieng cua tai khoan do.
    @discardableResult
    public func refreshAuthenticatedSession(failedAuthToken: String? = nil, accountID: String? = nil) async throws -> ALTAppleAPISession {
        let coalesceKey = accountID.map { "apple_auth_refresh.\($0)" } ?? "apple_auth_refresh"
        return try await TaskChainCoalescer.shared.coalesce(key: coalesceKey) {
            // If another concurrent request already rotated the stored token, reuse it directly.
            let currentToken: String?
            if let accountID {
                currentToken = Keychain.shared.credentials(forAccount: accountID)?.xcodeToken
            } else {
                currentToken = self.xcodeToken
            }
            if let failedAuthToken,
               let currentToken,
               !currentToken.isEmpty,
               currentToken != failedAuthToken
            {
                debugLog("[AuthManager] Detected freshly rotated xcodeToken; rebuilding session with new token.")
                return try await self.buildSessionFromKeychain(accountID: accountID)
            }

            let anisetteData = try await AnisetteProvider.fetch()
            let xcodeVersion = await AnisetteConfigManager.shared.resolvedXcodeVersion()

            let storedAdsid: String?
            let storedXcodeToken: String?
            let storedIdmsToken: String?
            let storedPetToken: String?
            let storedSessionKey: Data?
            let storedTokenCookie: Data?
            let storedExpiration: Date?
            let storedEmail: String?
            let storedPassword: String?
            if let accountID {
                let creds = Keychain.shared.credentials(forAccount: accountID)
                storedAdsid = creds?.adsid
                storedXcodeToken = creds?.xcodeToken
                storedIdmsToken = creds?.idmsToken
                storedPetToken = creds?.petToken
                storedSessionKey = creds?.sessionKey
                storedTokenCookie = creds?.tokenCookie
                storedExpiration = self.tokenExpirationDate(forAccountID: accountID)
                storedEmail = creds?.email
                storedPassword = creds?.password
            } else {
                storedAdsid = self.adsid
                storedXcodeToken = self.xcodeToken
                storedIdmsToken = self.idmsToken
                storedPetToken = self.petToken
                storedSessionKey = self.sessionKey
                storedTokenCookie = self.tokenCookie
                storedExpiration = self.xcodeTokenExpirationDate
                storedEmail = self.currentAppleID
                storedPassword = self.password
            }

            // Tier 1: Renew com.apple.gs.xcode.auth directly via retained GrandSlam idmsToken/petToken + sk + c.
            if let adsid = storedAdsid,
               let xcodeToken = storedXcodeToken,
               let sk = storedSessionKey,
               let c = storedTokenCookie,
               (storedIdmsToken != nil || storedPetToken != nil)
            {
                let staleSession = ALTAppleAPISession(
                    dsid: adsid,
                    authToken: xcodeToken,
                    anisetteData: anisetteData,
                    xcodeVersion: xcodeVersion,
                    expirationDate: storedExpiration,
                    idmsToken: storedIdmsToken,
                    petToken: storedPetToken,
                    sessionKey: sk,
                    tokenCookie: c
                )
                do {
                    debugLog("[AuthManager] Attempting Tier 1 GrandSlam apptokens refresh (no 2FA)...")
                    let renewed = try await ALTAppleAPI.shared.refreshAuthToken(
                        session: staleSession,
                        anisetteData: anisetteData
                    )
                    if let accountID {
                        self.persistSession(renewed, forAccountID: accountID)
                    } else {
                        self.persistSession(renewed)
                    }
                    debugLog("[AuthManager] Tier 1 apptokens refresh succeeded.")
                    return renewed
                } catch DeveloperPortalError.userCancelled {
                    throw DeveloperPortalError.userCancelled
                } catch {
                    debugLog("[AuthManager] Tier 1 apptokens refresh failed (\(error.localizedDescription)); falling back to Tier 2 silent SRP...")
                }
            }

            // Tier 2: Silent SRP re-authentication with stored credentials on already-trusted device.
            guard let appleID = storedEmail, !appleID.isEmpty,
                  let password = storedPassword, !password.isEmpty else {
                debugLog("[AuthManager] Cannot perform Tier 2 silent re-authentication: missing stored Apple ID credentials.")
                throw OperationError.notAuthenticated
            }

            // NVD 1.2 build 6: KHONG doi GrandSlam User-Agent sang
            // Constants.GrandSlam.userAgent nhu lekhanh9 — giu UA
            // dong bo theo Anisette userAgent nhu SignInOperation
            // (luong dang nhap da kiem chung that 5/12).
            debugLog("[AuthManager] Attempting Tier 2 silent SRP re-authentication...")
            let authSession = try await ALTAppleAPI.shared.authenticate(
                appleID: appleID,
                password: password,
                anisetteData: anisetteData,
                xcodeVersion: xcodeVersion,
                machinePassword: nil,
                accountRepairHandler: DeveloperPortal.defaultAccountRepairHandler,
                verificationHandler: nil,
                anisetteRefresher: { try await AnisetteProvider.fetch() }
            )
            if let accountID {
                self.persistSession(authSession.session, forAccountID: accountID)
            } else {
                self.persistSession(authSession.session)
            }
            debugLog("[AuthManager] Tier 2 silent SRP re-authentication succeeded.")
            return authSession.session
        }
    }

    private func buildSessionFromKeychain(accountID: String? = nil) async throws -> ALTAppleAPISession {
        let adsid: String?
        let xcodeToken: String?
        let expiration: Date?
        let idmsToken: String?
        let petToken: String?
        let sessionKey: Data?
        let tokenCookie: Data?
        if let accountID {
            let credentials = Keychain.shared.credentials(forAccount: accountID)
            adsid = credentials?.adsid
            xcodeToken = credentials?.xcodeToken
            idmsToken = credentials?.idmsToken
            petToken = credentials?.petToken
            sessionKey = credentials?.sessionKey
            tokenCookie = credentials?.tokenCookie
            expiration = self.tokenExpirationDate(forAccountID: accountID)
        } else {
            adsid = self.adsid
            xcodeToken = self.xcodeToken
            idmsToken = self.idmsToken
            petToken = self.petToken
            sessionKey = self.sessionKey
            tokenCookie = self.tokenCookie
            expiration = self.xcodeTokenExpirationDate
        }
        guard let adsid, let xcodeToken else {
            if let accountID {
                debugLog("[AuthManager] No stored tokens found for account \(accountID).")
            } else {
                debugLog("[AuthManager] No stored tokens found.")
            }
            throw OperationError.notAuthenticated
        }
        let anisetteData = try await AnisetteProvider.fetch()   // one time pass
        let xcodeVersion = await AnisetteConfigManager.shared.resolvedXcodeVersion()

        let session = ALTAppleAPISession(
            dsid: adsid,
            authToken: xcodeToken,
            anisetteData: anisetteData,
            xcodeVersion: xcodeVersion,
            expirationDate: expiration,
            idmsToken: idmsToken,
            petToken: petToken,
            sessionKey: sessionKey,
            tokenCookie: tokenCookie
        )
        if let accountID {
            self.accountStateLock.withLock { self.sessionsByAccount[accountID] = session }
        } else {
            self.stateLock.withLock {
                self.session = session
            }
        }
        return session
    }

    public func getAuthenticatedTeam(accountID: String? = nil) async throws -> ALTTeam {
        if let accountID {
            if let team = accountStateLock.withLock({ self.teamsByAccount[accountID] }) {
                return team
            }
            let team = try await self.resolveTeam(forAccountID: accountID)
            accountStateLock.withLock { self.teamsByAccount[accountID] = team }
            return team
        }
        if let team = self.team {
            return team
        }
        
        let team = try await self.resolveActiveTeam()
        self.team = team
        return team
    }

    /// Dat tai khoan nay lam mac dinh trong cache phien: phien + team cua
    /// no tro thanh phien/team global (cac duong cu khong truyen accountID
    /// van chay dung); nil = xoa phien global. Dong bo ca slot global
    /// cua Keychain. AccountManager.setDefaultAccount goi ham nay.
    public func activateDefaultSession(forAccountID accountID: String?) {
        accountStateLock.withLock {
            if let accountID {
                self.team = teamsByAccount[accountID]
                self.session = sessionsByAccount[accountID]
            } else {
                self.team = nil
                self.session = nil
            }
        }
        if let accountID {
            mirrorCredentialsToGlobal(forAccountID: accountID)
        }
    }

    /// Ghi phien + team vua dang nhap xong vao cache cua tai khoan do.
    /// SignInOperation goi sau fetchTeam (luc do moi biet team).
    public func cacheAuthenticatedSession(_ session: ALTAppleAPISession, team: ALTTeam, forAccountID accountID: String) {
        accountStateLock.withLock {
            self.sessionsByAccount[accountID] = session
            self.teamsByAccount[accountID] = team
            self.teamAccountIDs[team.identifier] = accountID
        }
    }

    /// Sao chep thong tin dang nhap cua mot tai khoan sang slot global
    /// (tai khoan mac dinh). Dung khi tai khoan do vua tro thanh mac dinh.
    public func mirrorCredentialsToGlobal(forAccountID accountID: String) {
        guard let credentials = Keychain.shared.credentials(forAccount: accountID) else { return }
        Keychain.shared.appleIDEmailAddress = credentials.email
        Keychain.shared.appleIDPassword = credentials.password
        Keychain.shared.appleIDAdsid = credentials.adsid
        Keychain.shared.appleIDXcodeToken = credentials.xcodeToken
        Keychain.shared.appleIDIdmsToken = credentials.idmsToken
        Keychain.shared.appleIDPetToken = credentials.petToken
        Keychain.shared.appleIDSessionKey = credentials.sessionKey
        Keychain.shared.appleIDTokenCookie = credentials.tokenCookie
        Keychain.shared.appleIDTokenExpirationDate = credentials.tokenExpirationDate
    }

    private func resolveTeam(forAccountID accountID: String) async throws -> ALTTeam {
        try await DatabaseManager.shared.persistentContainer.performBackgroundTask { context in
            let request = Team.fetchRequest() as NSFetchRequest<Team>
            request.predicate = NSPredicate(format: "account.identifier == %@", accountID)
            request.fetchLimit = 2
            let teams = try context.fetch(request)
            guard let dbTeam = teams.first(where: { $0.isActiveTeam }) ?? teams.first else {
                throw OperationError.notAuthenticated
            }
            self.accountStateLock.withLock { self.teamAccountIDs[dbTeam.identifier] = accountID }
            return ALTTeam(identifier: dbTeam.identifier, name: dbTeam.name, type: dbTeam.type)
        }
    }

    private func resolveActiveTeam() async throws -> ALTTeam {
        try await DatabaseManager.shared.persistentContainer.performBackgroundTask { context in
            guard let dbTeam = DatabaseManager.shared.activeTeam(in: context) else {
                throw OperationError.notAuthenticated
            }
            if let accountID = dbTeam.account?.identifier {
                self.accountStateLock.withLock { self.teamAccountIDs[dbTeam.identifier] = accountID }
            }
            return ALTTeam(identifier: dbTeam.identifier, name: dbTeam.name, type: dbTeam.type)
        }
    }
    
    @discardableResult
    func signIn(
        presentingViewController: UIViewController? = nil,
        // NVD 1.2 build 1: tai khoan dich (Account.identifier). Nil =
        // dang nhap tai khoan moi — SignInOperation tu quyet co dat lam
        // mac dinh khong (dua tren tai khoan tra ve cua Apple).
        accountID: String? = nil,
        skipDeviceRegistration: Bool = false,
        skipCertificateProvisioning: Bool = false,
        skipResign: Bool = false,
        skipHowTos: Bool = false
    ) async throws -> SignInResult {
        let dbBackgroundContext = DatabaseManager.shared.persistentContainer.newBackgroundContext()
        let signInFlowHandler = SignInFlowHandler(presentingViewController: presentingViewController)
        let context = StandaloneOperationContext(
            steps: .signIn,
            dbBackgroundContext: dbBackgroundContext
        )
        context.accountID = accountID
        
        let signInOperation = try SignInOperation(
            context: context,
            signInHandler: signInFlowHandler,
            anisetteServerHandler: signInFlowHandler,
            skipDeviceRegistration: skipDeviceRegistration,
            skipCertificateProvisioning: skipCertificateProvisioning,
            skipResign: skipResign,
            skipHowTos: skipHowTos
        )
        let result = try await signInOperation.execute()
        if result.isDefaultAccount {
            self.team = result.team
            self.session = result.session
        }
        return result
    }
    
    
    // Developer Portal Operations
    public func signIn(appleID: String, 
                       password: String, 
                       anisetteData: ALTAnisetteData, 
                       xcodeVersion: String, 
                       machinePassword: String? = nil,
                       accountRepairHandler: DeveloperPortal.AccountRepairHandler = DeveloperPortal.defaultAccountRepairHandler,
                       verificationHandler: DeveloperPortal.VerificationHandler?) async throws -> (ALTAccount, ALTAppleAPISession) 
    {
        return try await self.portalProxy.signIn(
            appleID: appleID, 
            password: password, 
            anisetteData: anisetteData, 
            xcodeVersion: xcodeVersion, 
            machinePassword: machinePassword,
            accountRepairHandler: accountRepairHandler, 
            verificationHandler: verificationHandler
        )
    }
}

fileprivate extension DatabaseManager {
    //TODO: this is not clean, but for now this should be fine, ie we should later make this proper async instead of blocking
    func deactivateActiveAccountAndTeam() async {
        guard self.isStarted else {
            debugLog("[AuthManager] DatabaseManager is not started. Skipping CoreData active account/team deactivation.")
            return
        }
        let bgContext = self.persistentContainer.newBackgroundContext()
        await bgContext.perform {
            if let account = self.activeAccount(in: bgContext) {
                account.isActiveAccount = false
            }
            if let team = self.activeTeam(in: bgContext) {
                team.isActiveTeam = false
            }
            do {
                try bgContext.save()
            } catch {
                debugLog("[AuthManager] Failed to save CoreData context when deactivating active account and team: \(error)")
            }
        }
        
        await self.viewContext.perform {
            self.viewContext.processPendingChanges()
            self.viewContext.refreshAllObjects()
        }
    }

    // NVD 1.2 build 1: huy kich hoat mot tai khoan cu the (va cac team
    // cua no), khong cham tai khoan mac dinh.
    func deactivateAccountAndTeam(accountID: String) async {
        guard self.isStarted else {
            debugLog("[AuthManager] DatabaseManager is not started. Skipping CoreData account deactivation for \(accountID).")
            return
        }
        let bgContext = self.persistentContainer.newBackgroundContext()
        await bgContext.perform {
            let request = Account.fetchRequest() as NSFetchRequest<Account>
            request.predicate = NSPredicate(format: "%K == %@", #keyPath(Account.identifier), accountID)
            if let account = try? bgContext.fetch(request).first {
                account.isActiveAccount = false
            }
            let teamRequest = Team.fetchRequest() as NSFetchRequest<Team>
            teamRequest.predicate = NSPredicate(format: "account.identifier == %@", accountID)
            if let teams = try? bgContext.fetch(teamRequest) {
                for team in teams {
                    team.isActiveTeam = false
                }
            }
            do {
                try bgContext.save()
            } catch {
                debugLog("[AuthManager] Failed to save CoreData context when deactivating account \(accountID): \(error)")
            }
        }

        await self.viewContext.perform {
            self.viewContext.processPendingChanges()
            self.viewContext.refreshAllObjects()
        }
    }
}
