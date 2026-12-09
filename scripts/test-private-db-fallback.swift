// test-private-db-fallback.swift — NVD Sideload 1.0 build 6 (TEMP, xoa sau khi test xong).
//
// Kiem chung nhanh fallback database rieng bang swiftc tren macOS, BIEN DICH FILE THAT:
//   PersistentContainer.swift + FileManager+SharedDirectories.swift
//   + Bundle+AltStore.swift + FileManager+URLs.swift
//   + RelationshipPreservingMergePolicy.swift + SideStoreLogging.swift
//
// Binary test khong co entitlement App Group -> containerURL(forSecurityApplicationGroupIdentifier:)
// tra nil, DUNG NHU app bi ky bang cert doanh nghiep chia se hoac chay trong LiveContainer
// tren iOS. Test assert ca tien dieu kien nay (neu khong nil thi test FAIL to —
// nghia la harness khong tai hien duoc dieu kien loi).
//
// Chay: HOME=<thu muc tam> /tmp/test-fallback-new   (HOME tam de khong ban Application Support that)
import Foundation
import CoreData

func makeModel() -> NSManagedObjectModel {
    let model = NSManagedObjectModel()
    let entity = NSEntityDescription()
    entity.name = "TestEntity"
    entity.managedObjectClassName = "NSManagedObject"
    let attr = NSAttributeDescription()
    attr.name = "name"
    attr.attributeType = .stringAttributeType
    attr.isOptional = true
    entity.properties = [attr]
    model.entities = [entity]
    return model
}

var failures = 0
func check(_ label: String, _ cond: Bool) {
    print((cond ? "PASS" : "FAIL") + " — " + label)
    if !cond { failures += 1 }
}

// 1. Tien dieu kien: khong co App Group (nhu cert doanh nghiep / LiveContainer).
check("altstoreAppGroup == nil (binary khong co entitlement)", Bundle.main.altstoreAppGroup == nil)
check("altstoreSharedDirectory == nil", FileManager.default.altstoreSharedDirectory == nil)

// 2. Thu muc database fallback la Application Support/Database, KHONG phai tmp.
let dir = PersistentContainer.defaultDirectoryURL()
let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
check("defaultDirectoryURL == Application Support/Database",
      dir == appSupport.appendingPathComponent("Database"))
check("defaultDirectoryURL KHONG nam duoi tmp",
      !dir.path.hasPrefix(FileManager.default.temporaryDirectory.path))

// 3. loadPersistentStores() THAT khong throw, tao duoc store o thu muc rieng.
let container = PersistentContainer(name: "TestFallbackDB", managedObjectModel: makeModel())
check("isUsingPrivateDatabase == true", container.isUsingPrivateDatabase)
let sema = DispatchSemaphore(value: 0)
var loadError: Error?
Task {
    do { try await container.loadPersistentStores() } catch { loadError = error }
    sema.signal()
}
sema.wait()
check("loadPersistentStores() khong throw", loadError == nil)
if let loadError { print("  load error: \(loadError)") }
let storeURL = container.persistentStoreCoordinator.persistentStores.first?.url
check("store file ton tai duoi Application Support/Database",
      storeURL != nil && FileManager.default.fileExists(atPath: storeURL!.path)
      && storeURL!.path.hasPrefix(appSupport.path))
if let storeURL { print("  store: \(storeURL.path)") }

// 4. Ghi + doc lai: du lieu that su luu duoc trong database rieng.
var roundTripOK = false
if loadError == nil {
    let ctx = container.viewContext
    let obj = NSEntityDescription.insertNewObject(forEntityName: "TestEntity", into: ctx)
    obj.setValue("fallback-works", forKey: "name")
    do {
        try ctx.save()
        let container2 = PersistentContainer(name: "TestFallbackDB", managedObjectModel: makeModel())
        var loadError2: Error?
        let sema2 = DispatchSemaphore(value: 0)
        Task {
            do { try await container2.loadPersistentStores() } catch { loadError2 = error }
            sema2.signal()
        }
        sema2.wait()
        if loadError2 == nil {
            let req = NSFetchRequest<NSManagedObject>(entityName: "TestEntity")
            req.predicate = NSPredicate(format: "name == %@", "fallback-works")
            let rows = try container2.viewContext.fetch(req)
            roundTripOK = rows.count == 1
        } else {
            print("  reload error: \(loadError2!)")
        }
    } catch {
        print("  save error: \(error)")
    }
}
check("ghi 1 dong roi mo lai van doc duoc (database rieng that su luu duoc)", roundTripOK)

print(failures == 0 ? "ALL PASS" : "\(failures) FAILURES")
exit(failures == 0 ? 0 : 1)
