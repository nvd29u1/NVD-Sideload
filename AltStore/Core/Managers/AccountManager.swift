//
//  AccountManager.swift
//  AltStore
//
//  NVD 1.2 build 1: quan ly nhieu tai khoan Apple.
//  Y tuong tu MultiStore (lungustefan/MultiStore) nhung viet lai cho
//  kien truc 0.7.0-alpha (Swift Concurrency, AuthManager, Keychain slot
//  `account.<id>.*`). Khong giu trang thai "tai khoan hien tai" rieng —
//  moi truy van doc tu Core Data / Keychain.
//
//  Cac tai khoan cung ton tai, khong co nut "chuyen tai khoan": app nao
//  nho tai khoan nao ky no (signingAccountID); tai khoan mac dinh chi
//  dung cho app cai moi + cac duong cu khong truyen accountID.
//

import Foundation
import CoreData

public final class AccountManager {
    public static let shared = AccountManager()

    private init() {}
}

// MARK: - Truy van

public extension AccountManager {
    /// Tat ca tai khoan Apple da biet, sap theo Apple ID.
    func listAccounts(in context: NSManagedObjectContext = DatabaseManager.shared.viewContext) -> [Account] {
        let request = Account.fetchRequest() as NSFetchRequest<Account>
        request.sortDescriptors = [NSSortDescriptor(keyPath: \Account.appleID, ascending: true)]
        return (try? context.fetch(request)) ?? []
    }

    /// Tai khoan theo Account.identifier (dsid), neu co.
    func account(_ identifier: String, in context: NSManagedObjectContext = DatabaseManager.shared.viewContext) -> Account? {
        let predicate = NSPredicate(format: "%K == %@", #keyPath(Account.identifier), identifier)
        return Account.first(satisfying: predicate, in: context)
    }

    /// Tai khoan mac dinh dung khi cai app moi (tai khoan "active" cu).
    func defaultAccount(in context: NSManagedObjectContext = DatabaseManager.shared.viewContext) -> Account? {
        DatabaseManager.shared.activeAccount(in: context)
    }

    /// Tai khoan dang co thong tin dang nhap luu san (ky/gia han duoc
    /// ma khong can hoi lai mat khau).
    func activeAccounts(in context: NSManagedObjectContext = DatabaseManager.shared.viewContext) -> [Account] {
        listAccounts(in: context).filter { hasValidCredentials(for: $0) }
    }

    /// Tai khoan co du thong tin de tu xac thuc khong.
    func hasValidCredentials(for account: Account) -> Bool {
        Keychain.shared.hasCredentials(forAccount: account.identifier)
    }
}

// MARK: - App <-> tai khoan

public extension AccountManager {
    /// Tai khoan chiu trach nhiem ky `app` (qua signingAccountID, roi
    /// ve team neu app cai tu truoc khi co da tai khoan).
    /// Goi tren queue cua context chua `app`.
    func accountForApp(_ app: InstalledApp) -> Account? {
        guard let context = app.managedObjectContext else { return nil }
        guard let accountID = app.resolvedSigningAccountID else { return nil }
        return account(accountID, in: context)
    }

    /// Tat ca app da cai duoc gan cho tai khoan nay.
    /// Khop ca signingAccountID lan duong team.account cu (de app van
    /// nhom dung ca truoc va sau khi chay migration backfill).
    func appsForAccount(_ accountID: String, in context: NSManagedObjectContext = DatabaseManager.shared.viewContext) -> [InstalledApp] {
        let predicate = NSPredicate(format: "%K == %@ OR (%K == nil AND %K == %@)",
                                    #keyPath(InstalledApp.signingAccountID), accountID,
                                    #keyPath(InstalledApp.signingAccountID),
                                    #keyPath(InstalledApp.team.account.identifier), accountID)
        return InstalledApp.all(satisfying: predicate, in: context)
    }

    /// Ghi vinh vien tai khoan ky mot app, giu team nhat quan.
    /// Chi cap nhat mapping; ben goi phai kich gia han/ky lai sau de app
    /// that su doi nguoi ky. Goi tren queue cua `context`; khong save.
    @discardableResult
    func assignAccount(_ accountID: String, toAppWithBundleIdentifier bundleIdentifier: String, in context: NSManagedObjectContext) -> Bool {
        let appPredicate = NSPredicate(format: "%K == %@", #keyPath(InstalledApp.bundleIdentifier), bundleIdentifier)
        guard let installedApp = InstalledApp.first(satisfying: appPredicate, in: context) else { return false }
        guard let account = account(accountID, in: context) else { return false }

        installedApp.signingAccountID = accountID

        // Gan app vao mot team cua tai khoan do de gioi han mien phi /
        // tra cuu profile van chay qua team nhu cu. Uu tien team active.
        let team = account.teams.first(where: { $0.isActiveTeam }) ?? account.teams.first
        if let team {
            installedApp.team = team
        }

        // Ky lai do ben goi thuc hien (vd AccountAppsViewController goi
        // AppManager.resign ngay sau assignAccount); o day chi doi mapping,
        // khong danh dau gi them — InstalledApp khong co co needsResign.
        return true
    }

    /// Dat `accountID` lam mac dinh cho app cai moi: dung mot team cua
    /// tai khoan do active, dong bo thong tin dang nhap + phien + cert
    /// cua no sang slot global de cac duong cu van chay. Truyen nil de
    /// xoa mac dinh (vd sau khi xoa tai khoan cuoi cung).
    /// Goi tren queue cua `context`; khong save.
    func setDefaultAccount(_ accountID: String?, in context: NSManagedObjectContext) {
        for account in listAccounts(in: context) {
            let isDefault = (account.identifier == accountID)
            account.isActiveAccount = isDefault

            if isDefault {
                let preferredTeam = account.teams.first(where: { $0.isActiveTeam }) ?? account.teams.first
                for team in account.teams { team.isActiveTeam = (team === preferredTeam) }
            } else {
                for team in account.teams { team.isActiveTeam = false }
            }
        }

        // Dong bo slot global (thong tin dang nhap, phien, cert) theo
        // tai khoan mac dinh moi; nil thi xoa sach.
        if let accountID {
            AuthManager.shared.activateDefaultSession(forAccountID: accountID)
            let credentials = Keychain.shared.credentials(forAccount: accountID)
            Keychain.shared.signingCertificate = credentials?.signingCertificate
            Keychain.shared.signingCertificatePassword = credentials?.signingCertificatePassword
            try? CertificateManager.shared.loadActiveCertificate()
        } else {
            AuthManager.shared.activateDefaultSession(forAccountID: nil)
            Keychain.shared.clearSignInInfo()
            Keychain.shared.clearCertificates()
            try? CertificateManager.shared.loadActiveCertificate()
        }
    }

    /// Xoa mot tai khoan: xoa thong tin dang nhap rieng, xoa Account
    /// (cascade sang team cua no); neu la mac dinh thi de cu tai khoan
    /// khac lam mac dinh. App da cai giu signingAccountID nen them lai
    /// cung Apple ID se tu noi lai; truoc do app cua tai khoan nay gia
    /// han loi rieng, khong anh huong tai khoan khac.
    /// Goi tren queue cua `context`; save context.
    func deleteAccount(_ accountID: String, in context: NSManagedObjectContext) throws {
        Keychain.shared.removeCredentials(forAccount: accountID)

        guard let account = account(accountID, in: context) else { return }
        let wasDefault = account.isActiveAccount

        context.delete(account)
        try context.save()

        if wasDefault {
            let replacement = activeAccounts(in: context).first ?? listAccounts(in: context).first
            setDefaultAccount(replacement?.identifier, in: context)
            try context.save()
        }
    }
}

// MARK: - Migration khoi dong

public extension AccountManager {
    /// Chay mot lan (idempotent) tren background context: dua thong tin
    /// dang nhap global cu ve slot rieng cua tai khoan mac dinh va dien
    /// signingAccountID cho app cu. An toan khi goi moi lan mo app.
    func performStartupMigrations() {
        let context = DatabaseManager.shared.persistentContainer.newBackgroundContext()
        context.performAndWait {
            self.migrateLegacyCredentialsIfNeeded(in: context)
            let updated = self.backfillSigningAccountIDs(in: context)

            if updated > 0 || context.hasChanges {
                do { try context.save() }
                catch { debugLog("[AccountManager] Khong luu duoc migration khoi dong: \(error)") }
            }
        }
    }

    /// Dua tai khoan don cu thanh tai khoan da co slot rieng: copy
    /// thong tin dang nhap global sang slot `account.<id>.*` cua tai
    /// khoan mac dinh. Idempotent.
    func migrateLegacyCredentialsIfNeeded(in context: NSManagedObjectContext = DatabaseManager.shared.viewContext) {
        guard let account = defaultAccount(in: context) else { return }

        // Da migrate roi — khong lam gi.
        guard !Keychain.shared.hasCredentials(forAccount: account.identifier) else { return }

        let keychain = Keychain.shared
        var legacy = Keychain.AccountCredentials()
        legacy.email = keychain.appleIDEmailAddress ?? account.appleID
        legacy.password = keychain.appleIDPassword
        legacy.adsid = keychain.appleIDAdsid
        legacy.xcodeToken = keychain.appleIDXcodeToken
        legacy.idmsToken = keychain.appleIDIdmsToken
        legacy.petToken = keychain.appleIDPetToken
        legacy.sessionKey = keychain.appleIDSessionKey
        legacy.tokenCookie = keychain.appleIDTokenCookie
        legacy.tokenExpirationDate = keychain.appleIDTokenExpirationDate
        legacy.signingCertificate = keychain.signingCertificate
        legacy.signingCertificatePassword = keychain.signingCertificatePassword

        guard legacy.canAuthenticate || legacy.signingCertificate != nil else { return }

        keychain.setCredentials(legacy, forAccount: account.identifier)
        debugLog("[AccountManager] Da chuyen thong tin dang nhap cu sang slot rieng cho \(account.appleID).")
    }

    /// Dien signingAccountID cho app cai truoc khi co da tai khoan, lay
    /// tu account cua team (roi ve tai khoan mac dinh). Idempotent,
    /// khong save; tra ve so app da cap nhat.
    @discardableResult
    func backfillSigningAccountIDs(in context: NSManagedObjectContext) -> Int {
        let predicate = NSPredicate(format: "%K == nil", #keyPath(InstalledApp.signingAccountID))
        let apps = InstalledApp.all(satisfying: predicate, in: context)
        guard !apps.isEmpty else { return 0 }

        let fallbackAccountID = defaultAccount(in: context)?.identifier

        var updated = 0
        for app in apps {
            guard let accountID = app.team?.account?.identifier ?? fallbackAccountID else { continue }
            app.signingAccountID = accountID
            updated += 1
        }

        if updated > 0 {
            debugLog("[AccountManager] Da dien signingAccountID cho \(updated) app.")
        }

        return updated
    }
}
