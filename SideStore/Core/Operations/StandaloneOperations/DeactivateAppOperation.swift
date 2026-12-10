//
//  DeactivateAppOperation.swift
//  AltStore
//
//  Created by Riley Testut on 3/4/20.
//  Copyright © 2020 Riley Testut. All rights reserved.
//

import Foundation
import SideSign
import CoreData

final class DeactivateAppOperation: BasePipelineOperation<PipelineOperationContext, InstalledApp>, @unchecked Sendable
{
    let app: InstalledApp?
    
    init(app: InstalledApp?, context: PipelineOperationContext) throws {
        self.app = app
        try super.init(context: context)
    }
    
    override func execute(parentProgress: Progress?) async throws -> InstalledApp {
        let startTime = CFAbsoluteTimeGetCurrent()
        debugLog("[DeactivateAppOperation] execute() started")
        defer {
            let elapsed = CFAbsoluteTimeGetCurrent() - startTime
            debugLog("[DeactivateAppOperation] execute() took: \(String(format: "%.3fs", elapsed))")
        }
        try await super.executePreconditionCheck(parentProgress: parentProgress)
        self.setProgress(10)
        
        let backgroundContext = self.context.dbBackgroundContext
        
        guard let app = self.app else {
            throw OperationError.invalidParameters("DeactivateAppOperation: target app is nil")
        }
        
        let appObjectID = app.objectID
        let installedApp = await backgroundContext.perform {
            backgroundContext.object(with: appObjectID) as! InstalledApp
        }

        try await self.performDeactivate(for: installedApp)
        
        let result = await backgroundContext.perform {
            backgroundContext.object(with:appObjectID) as! InstalledApp
        }
        self.setProgress(100)
        return result
    }
    
    @discardableResult
    private func performDeactivate(for installedApp: InstalledApp) async throws -> InstalledApp {
        // NVD 1.2 build 17: khong bao gio vo hieu hoa chinh app dang chay —
        // vo hieu hoa NVD Sideload thi app chet ngay, khong mo lai duoc de
        // kich hoat lai.
        guard installedApp.bundleIdentifier != StoreApp.altstoreAppID else {
            throw OperationError.invalidParameters("DeactivateAppOperation: cannot deactivate the running app")
        }

        let appExIdentifiers = installedApp.appExtensions.map { $0.resignedBundleIdentifier }
        let allIdentifiers = [installedApp.resignedBundleIdentifier] + appExIdentifiers

        // NVD 1.2 build 17: kiem tra tunnel san sang TRUOC khi xoa profile.
        // Truoc day loi duong truyen (tunnel chet) va loi profile (da go
        // roi) deu nem chung mot loi o profile dau tien, lam vo hieu hoa
        // that bai ma khong giai phong duoc slot.
        if case .failure(let error) = await isMinimuxerReady() {
            throw error.asOperationError
        }

        var failedIdentifiers: [String] = []
        let count = allIdentifiers.count
        let startProgress = self.progress.completedUnitCount
        let endProgress: Int64 = 90
        let range = endProgress - startProgress

        await CellularRefreshManager.shared.turnOffDataIfNeeded()
        for (index, identifier) in allIdentifiers.enumerated() {
            do {
                try await removeProvisioningProfile(identifier)
            } catch {
                // Profile da go khoi may tu truoc thi day chinh la trang
                // thai muon co — ghi log roi lam tiep chu khong dung ca
                // tac vu chi vi mot profile.
                debugLog("[DeactivateAppOperation] removeProvisioningProfile failed for \(identifier) (treating as already removed): \(error)")
                failedIdentifiers.append(identifier)
            }
            if range > 0 {
                let percent = startProgress + Int64(Double(index + 1) / Double(count) * Double(range))
                self.setProgress(percent)
            }
        }
        await CellularRefreshManager.shared.turnOnDataIfNeeded()

        if !failedIdentifiers.isEmpty {
            // Co profile xoa loi: neu tunnel van song thi loi la theo tung
            // profile (da go roi) — an toan de danh dau khong hoat dong.
            // Neu tunnel chet giua chung thi dung lai, khong danh dau sai.
            if case .failure(let error) = await isMinimuxerReady() {
                throw error.asOperationError
            }
            debugLog("[DeactivateAppOperation] \(failedIdentifiers.count)/\(count) profiles could not be removed (already gone): \(failedIdentifiers)")
        }
        installedApp.isActive = false
        return installedApp
    }
}

