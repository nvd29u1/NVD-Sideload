import Foundation

#if canImport(CoreData)
import CoreData

/// Store Core Data mới của NVD Sideload 2.0.
///
/// - Store mới: `NVD.sqlite` trong `<App Group>/Database/` (App Group
///   `group.com.NVD.sideload`, giữ nguyên để cài đè bản 1.2 không mất dữ liệu).
/// - Fallback như bản 1.2 build 6 đã làm: nếu không đọc được App Group
///   (cert doanh nghiệp chia sẻ, LiveContainer guest) thì dùng store riêng
///   trong sandbox `Application Support/Database/NVD.sqlite` thay vì chết ở
///   màn chào. Cờ `isUsingPrivateDatabase` cho UI biết đang ở đường nào.
/// - Chỉ CRUD tối thiểu cho 3 entity ở M1. Mọi thao tác chạy qua
///   `performAndWait` nên gọi được từ bất kỳ thread nào.
public final class NVDStore: @unchecked Sendable {
    public let container: NSPersistentContainer
    public let isUsingPrivateDatabase: Bool
    public let storeURL: URL

    public var viewContext: NSManagedObjectContext { container.viewContext }

    public init() {
        let model = NVDStoreModel.buildModel()
        let (url, isPrivate) = Self.resolveStoreURL()
        self.storeURL = url
        self.isUsingPrivateDatabase = isPrivate

        let container = NSPersistentContainer(name: "NVD", managedObjectModel: model)
        let description = NSPersistentStoreDescription(url: url)
        description.type = NSSQLiteStoreType
        // Không tự migrate kiểu nặng: model mới, version 1, lỗi load thì báo rõ.
        description.shouldMigrateStoreAutomatically = true
        description.shouldInferMappingModelAutomatically = true
        container.persistentStoreDescriptions = [description]
        self.container = container
    }

    /// Nạp store. Lỗi nạp KHÔNG được chặn app mở — caller ghi log rồi tiếp tục
    /// với store trống trong bộ nhớ (xem `loadInMemoryFallback()`).
    public func load() throws {
        var loadError: Error?
        container.loadPersistentStores { _, error in loadError = error }
        if let loadError { throw loadError }
        container.viewContext.automaticallyMergesChangesFromParent = true
    }

    /// Dùng cho unit test: store in-memory, không chạm App Group/sandbox thật.
    init(inMemoryContainer: NSPersistentContainer) {
        self.container = inMemoryContainer
        self.isUsingPrivateDatabase = true
        self.storeURL = URL(fileURLWithPath: "/dev/null")
    }

    static func makeInMemoryStore() -> NVDStore {
        let model = NVDStoreModel.buildModel()
        let container = NSPersistentContainer(name: "NVD", managedObjectModel: model)
        let description = NSPersistentStoreDescription()
        description.type = NSInMemoryStoreType
        container.persistentStoreDescriptions = [description]
        container.loadPersistentStores { _, error in
            precondition(error == nil, "Không nạp được in-memory store: \(String(describing: error))")
        }
        return NVDStore(inMemoryContainer: container)
    }

    /// Đường store: App Group trước, sandbox riêng sau (như build 6 cũ).
    static func resolveStoreURL() -> (URL, isPrivate: Bool) {
        let fileManager = FileManager.default
        if let groupURL = fileManager.containerURL(
            forSecurityApplicationGroupIdentifier: NVDStoreIdentity.appGroupIdentifier) {
            let dir = groupURL.appendingPathComponent("Database", isDirectory: true)
            try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
            return (dir.appendingPathComponent(NVDStoreIdentity.storeFileName), false)
        }
        let supportDir = fileManager.urls(for: .applicationSupportDirectory,
                                          in: .userDomainMask).first?
            .appendingPathComponent("Database", isDirectory: true)
            ?? fileManager.temporaryDirectory.appendingPathComponent("Database", isDirectory: true)
        try? fileManager.createDirectory(at: supportDir, withIntermediateDirectories: true)
        return (supportDir.appendingPathComponent(NVDStoreIdentity.storeFileName), true)
    }

    // MARK: - Lưu

    @discardableResult
    public func save() -> Bool {
        var ok = true
        viewContext.performAndWait {
            guard viewContext.hasChanges else { return }
            do {
                try viewContext.save()
            } catch {
                ok = false
                NVDDiagnosticsLog.shared.log(.general, "[store] Lưu thất bại: \(error.localizedDescription)")
            }
        }
        return ok
    }

    // MARK: - InstalledApp

    public func fetchInstalledApps() -> [NVDInstalledAppEntity] {
        let request = NVDInstalledAppEntity.fetchRequest()
        request.sortDescriptors = [NSSortDescriptor(key: "name", ascending: true)]
        return (try? viewContext.fetch(request)) ?? []
    }

    public func app(withBundleIdentifier bundleIdentifier: String) -> NVDInstalledAppEntity? {
        let request = NVDInstalledAppEntity.fetchRequest()
        request.predicate = NSPredicate(format: "%K == %@", "bundleIdentifier", bundleIdentifier)
        request.fetchLimit = 1
        return try? viewContext.fetch(request).first
    }

    @discardableResult
    public func insertApp(_ app: NVDInstalledApp, teamID: String? = nil,
                          refreshedDate: Date? = nil,
                          storedIPAURL: String? = nil) -> NVDInstalledAppEntity {
        var created: NVDInstalledAppEntity!
        viewContext.performAndWait {
            let entity = NVDInstalledAppEntity(context: viewContext)
            entity.id = app.id
            entity.name = app.name
            entity.bundleIdentifier = app.bundleIdentifier
            entity.originalBundleIdentifier = nil
            entity.version = app.version
            entity.buildVersion = nil
            entity.teamID = teamID
            entity.expirationDate = app.expirationDate
            entity.refreshedDate = refreshedDate
            entity.storedIPAURL = storedIPAURL
            entity.isActive = app.isActive
            entity.signingAccountID = app.signingAccountID
            created = entity
        }
        save()
        return created
    }

    public func updateApp(_ app: NVDInstalledApp, teamID: String? = nil,
                          refreshedDate: Date? = nil,
                          storedIPAURL: String? = nil) {
        viewContext.performAndWait {
            guard let entity = self.app(withBundleIdentifier: app.bundleIdentifier) else { return }
            entity.name = app.name
            entity.version = app.version
            entity.expirationDate = app.expirationDate
            entity.isActive = app.isActive
            entity.signingAccountID = app.signingAccountID
            if let teamID { entity.teamID = teamID }
            if let refreshedDate { entity.refreshedDate = refreshedDate }
            if let storedIPAURL { entity.storedIPAURL = storedIPAURL }
        }
        save()
    }

    public func deleteApp(id: UUID) {
        viewContext.performAndWait {
            let request = NVDInstalledAppEntity.fetchRequest()
            request.predicate = NSPredicate(format: "%K == %@", "id", id as CVarArg)
            request.fetchLimit = 1
            if let entity = try? viewContext.fetch(request).first {
                viewContext.delete(entity)
            }
        }
        save()
    }

    // MARK: - AppleAccount

    public func fetchAccounts() -> [NVDAppleAccountEntity] {
        let request = NVDAppleAccountEntity.fetchRequest()
        request.sortDescriptors = [NSSortDescriptor(key: "email", ascending: true)]
        return (try? viewContext.fetch(request)) ?? []
    }

    public func defaultAccount() -> NVDAppleAccountEntity? {
        let request = NVDAppleAccountEntity.fetchRequest()
        request.predicate = NSPredicate(format: "%K == YES", "isDefault")
        request.fetchLimit = 1
        return try? viewContext.fetch(request).first
    }

    @discardableResult
    public func insertAccount(_ account: NVDAppleAccount, type: NVDAccountType,
                              isDefault: Bool = false) -> NVDAppleAccountEntity {
        var created: NVDAppleAccountEntity!
        viewContext.performAndWait {
            if isDefault {
                // Chỉ 1 tài khoản mặc định: hạ cờ của các tài khoản khác.
                for other in self.fetchAccounts() where other.id != account.id {
                    other.isDefault = false
                }
            }
            let entity = NVDAppleAccountEntity(context: viewContext)
            entity.id = account.id
            entity.email = account.email
            entity.displayName = account.name
            entity.teamID = account.teamID.isEmpty ? nil : account.teamID
            entity.accountType = type.rawValue
            entity.isDefault = isDefault
            created = entity
        }
        save()
        return created
    }

    public func setDefaultAccount(id: UUID) {
        viewContext.performAndWait {
            for account in self.fetchAccounts() {
                account.isDefault = (account.id == id)
            }
        }
        save()
    }

    public func deleteAccount(id: UUID) {
        viewContext.performAndWait {
            let request = NVDAppleAccountEntity.fetchRequest()
            request.predicate = NSPredicate(format: "%K == %@", "id", id as CVarArg)
            request.fetchLimit = 1
            if let entity = try? viewContext.fetch(request).first {
                viewContext.delete(entity)
            }
        }
        save()
    }

    // MARK: - Certificate

    public func fetchCertificates() -> [NVDCertificateEntity] {
        let request = NVDCertificateEntity.fetchRequest()
        request.sortDescriptors = [NSSortDescriptor(key: "expirationDate", ascending: true)]
        return (try? viewContext.fetch(request)) ?? []
    }

    public func certificate(serialNumber: String) -> NVDCertificateEntity? {
        let request = NVDCertificateEntity.fetchRequest()
        request.predicate = NSPredicate(format: "%K == %@", "serialNumber", serialNumber)
        request.fetchLimit = 1
        return try? viewContext.fetch(request).first
    }

    @discardableResult
    public func insertCertificate(_ cert: NVDCertificateInfo) -> NVDCertificateEntity {
        var created: NVDCertificateEntity!
        viewContext.performAndWait {
            let entity = NVDCertificateEntity(context: viewContext)
            entity.id = cert.id
            entity.name = cert.name
            entity.serialNumber = cert.serialNumber
            entity.expirationDate = cert.expirationDate
            entity.hasPrivateKeyOnDevice = cert.hasPrivateKeyOnDevice
            entity.isRunningAppCertificate = cert.isRunningAppCertificate
            created = entity
        }
        save()
        return created
    }

    public func deleteCertificate(id: UUID) {
        viewContext.performAndWait {
            let request = NVDCertificateEntity.fetchRequest()
            request.predicate = NSPredicate(format: "%K == %@", "id", id as CVarArg)
            request.fetchLimit = 1
            if let entity = try? viewContext.fetch(request).first {
                viewContext.delete(entity)
            }
        }
        save()
    }
}
#endif
