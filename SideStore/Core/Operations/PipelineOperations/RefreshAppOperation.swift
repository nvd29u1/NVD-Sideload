//
//  RefreshAppOperation.swift
//  AltStore
//
//  Created by Riley Testut on 2/27/20.
//  Copyright © 2020 Riley Testut. All rights reserved.
//

import Foundation
import CoreData
import SideSign

// Hoc BariStore: gia han chi thay profile moi (khong ky/gui lai
// IPA — pipeline refresh da dung vay), cai xong thi don profile
// cu cung App ID de may khong dong profile het han. Nho UUID
// profile da cai lan truoc theo bundle ID; don la viec phu,
// loi don khong lam hong gia han.
enum NVDProfileTidy {
    private static let lastInstalledKey = "nvdLastInstalledProfileUUID"

    static func installAndTidy(_ profiles: [ALTProvisioningProfile]) async throws {
        for profile in profiles {
            try await installProvisioningProfiles(profile.data)
        }
        await tidy(profiles)
    }

    static func installDataAndTidy(_ profileDatas: [Data]) async throws {
        for data in profileDatas {
            try await installProvisioningProfiles(data)
        }
        await tidy(profileDatas.compactMap { try? ALTProvisioningProfile(data: $0) })
    }

    private static func tidy(_ profiles: [ALTProvisioningProfile]) async {
        var lastInstalled = UserDefaults.standard.dictionary(forKey: lastInstalledKey) as? [String: String] ?? [:]
        for profile in profiles {
            let key = profile.bundleIdentifier
            let newUUID = profile.uuid.uuidString
            if let oldUUID = lastInstalled[key], oldUUID != newUUID {
                do {
                    try await removeProvisioningProfile(oldUUID)
                    debugLog("[NVDProfileTidy] Removed superseded profile \(oldUUID) for \(key)")
                } catch {
                    debugLog("[NVDProfileTidy] Could not remove old profile \(oldUUID) for \(key): \(error.localizedDescription)")
                }
            }
            lastInstalled[key] = newUUID
        }
        UserDefaults.standard.set(lastInstalled, forKey: lastInstalledKey)
    }
}

final class RefreshAppOperation: BasePipelineOperation<InstallAppOperationContext, InstalledApp>, @unchecked Sendable {
    
    override func execute(parentProgress: Progress?) async throws -> InstalledApp {
        let startTime = CFAbsoluteTimeGetCurrent()
        debugLog("[RefreshAppOperation] execute() started")
        defer {
            let elapsed = CFAbsoluteTimeGetCurrent() - startTime
            debugLog("[RefreshAppOperation] execute() took: \(String(format: "%.3fs", elapsed))")
        }
        try await super.executePreconditionCheck(parentProgress: parentProgress)
        
        guard let profiles = self.context.provisioningProfiles else {
            throw OperationError.invalidParameters("RefreshAppOperation.execute: self.context.provisioningProfiles is nil")
        }
        
        guard let appBundle = self.context.targetAppBundle else {
            throw OperationError.invalidParameters("RefreshAppOperation: context.targetAppBundle is nil")
        }
        self.setProgress(10)
        
        if self.context.isCellularRefreshGroup {
            debugLog("[RefreshAppOperation] Queueing \(self.context.bundleIdentifier) into batch profile injection (isCellularRefreshGroup = true)")
            self.context.sharedContext.addPendingProfileBatch(PendingProfileBatch(
                bundleID: self.context.bundleIdentifier,
                profiles: profiles.values.map { $0.data },
                app: self.context.installedApp,
                certStatus: self.context.targetCertStatus
            ))
            self.setProgress(85)
            guard let app = self.context.installedApp else {
                throw OperationError.invalidParameters("RefreshAppOperation: context.installedApp is nil")
            }
            return app
        }
        
        do {
            await CellularRefreshManager.shared.turnOffDataIfNeeded()
            try await NVDProfileTidy.installAndTidy(Array(profiles.values))
            await CellularRefreshManager.shared.turnOnDataIfNeeded()
        } catch {
            await CellularRefreshManager.shared.turnOnDataIfNeeded()
            throw error
        }
        
        self.setProgress(80)
        let dbContext = self.context.dbBackgroundContext
        
        let installedApp = try await dbContext.perform {
            try self.updateInstalledApp(for: appBundle, profiles: profiles, in: dbContext)
        }
        
        self.setProgress(100)
        return installedApp
    }
    
    private func updateInstalledApp(for appBundle: ALTApplication, profiles: [String: ALTProvisioningProfile], in dbContext: NSManagedObjectContext) throws -> InstalledApp {
        self.setProgress(self.progress.completedUnitCount + 1)
        
        guard let mainApp = self.context.installedApp,
              let installedApp = dbContext.object(with: mainApp.objectID) as? InstalledApp else {
            throw OperationError.invalidParameters("Could not find installed database record for '\(appBundle.name)'")
        }
        installedApp.update(provisioningProfile: profiles.values.first!)
        
        if let certStatus = self.context.targetCertStatus {
            installedApp.certificateStatus = certStatus
        }

        for installedExtension in installedApp.appExtensions {
            guard let provisioningProfile = profiles[installedExtension.bundleIdentifier] else { continue }
            installedExtension.update(provisioningProfile: provisioningProfile)
        }
        return installedApp
    }
}
