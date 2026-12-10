// test-private-db-fallback-old.swift — NVD Sideload 1.0 build 6 (TEMP, xoa sau khi test xong).
//
// Cung harness nhu test-private-db-fallback.swift nhung bien dich voi
// PersistentContainer.swift CU (HEAD~1, truoc build 6). Ky vong: loadPersistentStores()
// THROW DatabaseError.missingAppGroup, va defaultDirectoryURL() tro ve thu muc tam
// (dead-end cu). Neu code cu KHONG throw thi harness khong tai hien duoc loi da bao
// — test moi mat y nghia, phai FAIL to.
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

check("altstoreAppGroup == nil (binary khong co entitlement)", Bundle.main.altstoreAppGroup == nil)
check("altstoreSharedDirectory == nil", FileManager.default.altstoreSharedDirectory == nil)

// Code cu: thu muc mac dinh la tmp/MissingAppGroupContainer.
let dir = PersistentContainer.defaultDirectoryURL()
check("defaultDirectoryURL (cu) == tmp/MissingAppGroupContainer",
      dir == FileManager.default.temporaryDirectory.appendingPathComponent("MissingAppGroupContainer"))

// Code cu: loadPersistentStores() PHAI throw missingAppGroup.
let container = PersistentContainer(name: "TestFallbackDB", managedObjectModel: makeModel())
let sema = DispatchSemaphore(value: 0)
var thrownError: Error?
Task {
    do { try await container.loadPersistentStores() } catch { thrownError = error }
    sema.signal()
}
sema.wait()
var threwMissingAppGroup = false
if let dbError = thrownError as? DatabaseError, case .missingAppGroup = dbError {
    threwMissingAppGroup = true
} else if let thrownError {
    print("  throw sai loai: \(thrownError)")
} else {
    print("  khong throw gi ca")
}
check("loadPersistentStores() (cu) throw DatabaseError.missingAppGroup", threwMissingAppGroup)

print(failures == 0 ? "ALL PASS (code cu dung la loi nhu anh bao)" : "\(failures) FAILURES")
exit(failures == 0 ? 0 : 1)
