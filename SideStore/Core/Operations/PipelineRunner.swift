//
//  PipelineRunner.swift
//  AltStore
//
//  Created by Magesh K on 8/3/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

@preconcurrency import UIKit
import CoreData
import SideSign


protocol PipelineProgress: Sendable{
    func progress(for operation: AppOperation) -> Progress?
    func set(_ progress: Progress?, for operation: AppOperation)
}
protocol PipelineExecutionContext: AnyObject, Sendable {
    var isActivelyManagingAnyApp: Bool { get }
}
protocol PipelineErrorLogger: AnyObject, Sendable {
    func log(_ error: Error, operation: LoggedError.Operation, app: AppProtocol)
    func getMappedError(for operation: AppOperation, error: Error) -> Error
}


// Pipeline based App Operations
final class PipelineRunner: Sendable
{
    let progress: PipelineProgress
    let context: PipelineExecutionContext
    let logger: PipelineErrorLogger
    let defaultEntitlements: [ALTEntitlement: any Sendable]
    
    init(progress: PipelineProgress,
         context: PipelineExecutionContext,
         logger: PipelineErrorLogger,
         defaultEntitlements: [ALTEntitlement: any Sendable] = [:])
    {
        self.progress = progress
        self.context = context
        self.logger = logger
        self.defaultEntitlements = defaultEntitlements
    }
    
    @discardableResult
    func performSingleOperation(_ operation: AppOperation,
                                handler: PipelineExecutionHandler,
                                dbContext: NSManagedObjectContext,
                                preTask: (@Sendable () async -> Void)? = nil,
                                completionHandler: @escaping (Result<InstalledApp, Error>) -> Void) -> RefreshGroup
    {
        let group = RefreshGroup(dbContext: dbContext)
        group.completionHandler = { (results) in
            do
            {
                guard let result = results.values.first else {
                    throw group.error ?? OperationError.unknownResult
                }
                let installedApp = try result.get()
                completionHandler(.success(installedApp))
            }
            catch
            {
                completionHandler(.failure(error))
            }
        }
        debugLog("[AppManager] performSingleOperation started for: \(operation.bundleIdentifier)")
        group.activeTask = Task.detached {
            // NVD Sideload 1.0 build 11: cho tac vu chuan bi (vd bat VPN
            // cho lan cai) xong truoc khi chay pipeline — truoc day
            // pipeline chay dua voi tunnel chua len nen chet o buoc gui/
            // cai truoc khi kip ky xong, roi tat VPN, bam lai thi bat len.
            if let preTask {
                await preTask()
            }
            do {
                debugLog("[AppManager] performSingleOperation executing task for: \(operation.bundleIdentifier)")
                try await self.perform([operation], handler: handler, group: group)
            } catch {
                if Task.isCancelled || error is CancellationError {
                    debugLog("[AppManager] performSingleOperation task CANCELLED for: \(operation.bundleIdentifier)")
                    completionHandler(.failure(OperationError.cancelled))
                    return
                }
                debugLog("[AppManager] performSingleOperation task failed for: \(operation.bundleIdentifier) with error: \(error)")
                completionHandler(.failure(error))
            }
        }
        
        return group
    }
    
    func performVoidOperation(_ operation: AppOperation,
                              handler: PipelineExecutionHandler,
                              dbContext: NSManagedObjectContext,
                              completionHandler: @escaping (Result<Void, Error>) -> Void)
    {
        self.performSingleOperation(operation, handler: handler, dbContext: dbContext) { (result) in
            switch result {
            case .success:
                completionHandler(.success(()))
            case .failure(let error):
                completionHandler(.failure(error))
            }
        }
    }
    
    @discardableResult
    func perform(_ operations: [AppOperation],
                 handler: PipelineExecutionHandler,
                 group: RefreshGroup) async throws -> RefreshGroup
    {
        let operations = operations.filter { progress.progress(for: $0) == nil || progress.progress(for: $0)?.isCancelled == true }
        guard !operations.isEmpty else { throw OperationError.cancelled }
        AppManager.shared.pipelineDidStart()   // NVD 1.2 build 28

        // NVD 1.2 build 22: keepalive CHI bat trong luc pipeline gia han/
        // cai dang chay (de app khong bi suspend giua chung khi anh chuyen
        // sang app khac), tu tat trong defer ben duoi — ke ca loi/huy.
        BackgroundServiceManager.beginTemporaryKeepalive()
        
        let backgroundTaskID = await MainActor.run {
            var taskID = UIBackgroundTaskIdentifier.invalid
            taskID = UIApplication.shared.beginBackgroundTask(withName: "com.altstore.AppManager.perform") {
                UIApplication.shared.endBackgroundTask(taskID)
            }
            return taskID
        }
        
        // Disable the idleTimeout
        await MainActor.run {
            if !UIApplication.shared.isIdleTimerDisabled {
                UIApplication.shared.isIdleTimerDisabled = UserDefaults.standard.isIdleTimeoutDisableEnabled
            }
        }
        
        defer {
            AppManager.shared.pipelineDidEnd()   // NVD 1.2 build 28
            // NVD 1.2 build 22: pipeline xong (ke ca loi/huy) thi tat
            // keepalive tam thoi ngay — app duoc suspend binh thuong.
            BackgroundServiceManager.endTemporaryKeepalive()
            for operation in operations {                   // Clean up progress for all operations
                progress.set(nil, for: operation)
            }
            if let error = group.error {            // Mark error as-is
                for operation in operations {
                    group.set(.failure(error), forAppWithBundleIdentifier: operation.bundleIdentifier)
                }
            }
            
            
            // Re-enable idleTimeout if no more actions are running and end background task
            Task { @MainActor in
                if UIApplication.shared.isIdleTimerDisabled && !context.isActivelyManagingAnyApp {
                    UIApplication.shared.isIdleTimerDisabled = false
                }
                if backgroundTaskID != .invalid {
                    UIApplication.shared.endBackgroundTask(backgroundTaskID)
                }
            }
        }
        
        /* Minimuxer Readiness Check */
        do {
            try await ensureMinimuxerReady()
        } catch let opError as OperationError {
            group.error = opError
            for operation in operations {
                let elapsed = CFAbsoluteTimeGetCurrent() - group.operationStartTime
                operation.logSummary(status: "FAILED", elapsed: elapsed, error: opError)
            }
            throw opError
        }
        
        group.progress.totalUnitCount = Int64(operations.count * 100)
        group.progress.completedUnitCount = 1
        
        for operation in operations
        {
            let progress = Progress.discreteProgress(totalUnitCount: 100)
            self.progress.set(progress, for: operation)
            group.progress.addChild(progress, withPendingUnitCount: 100)
        }
        
        
        /* Preflight NVD Sideload specific validations */
        let unhandledOperations = operations.filter { operation in
            let isNVDSideload = (operation.app as? ALTApplication)?.isAltStoreApp == true ||
                               operation.bundleIdentifier.isAltStoreAppID
            
            if isNVDSideload {
                return handler.preflightChecksHandler.isResignActive == true
            }
            return true
        }
        
        do {
            let preflightContext = StandaloneOperationContext(steps: .preflightChecks, dbBackgroundContext: group.dbContext)
            let validateOp = try PreflightChecksOperation(
                operations: unhandledOperations,
                handler: handler.preflightChecksHandler,
                context: preflightContext
            )
            try await validateOp.execute()
        } catch {
            group.error = error
            for operation in operations {
                let elapsed = CFAbsoluteTimeGetCurrent() - group.operationStartTime
                operation.logSummary(status: "FAILED", elapsed: elapsed, error: error)
            }
            throw error
        }
        
        
        let operationsCount = operations.count
        let isCellularRefreshGroup = (operationsCount >= 2 && CellularRefreshManager.shared.isCellularMode)
        group.isCellularRefreshGroup = isCellularRefreshGroup
        debugLog("[PipelineRunner] Configured pipeline for \(operationsCount) operation(s): isCellularRefreshGroup = \(isCellularRefreshGroup) (isCellularMode = \(CellularRefreshManager.shared.isCellularMode))")

        // NVD 1.2 build 23 (sua loi gia han 23:55 ngay 10/12): operation
        // tu cai lai NVD chay SAU CUNG, tuan tu, doi moi app khac xong
        // het moi toi luot no. Truoc day moi operation chay SONG SONG
        // qua withThrowingTaskGroup nen NVD duoc gan cuoi danh sach o
        // fetchAppsForRefreshingAll cung khong co nghia la chay sau
        // cung — no co the toi luot tu cai lai giua chung khi app khac
        // (vd LiveContainer, co app extension, cai lau nhat) van dang
        // cai do, roi stop() trong handleSelfReinstallation giet
        // keepalive giua chung.
        let isSelfOperation: (AppOperation) -> Bool = { operation in
            (operation.app as? ALTApplication)?.isAltStoreApp == true ||
            operation.bundleIdentifier.isAltStoreAppID
        }
        let selfOperations = operations.filter(isSelfOperation)
        let otherOperations = operations.filter { !isSelfOperation($0) }

        // run the operation pipeline
        try await withThrowingTaskGroup(of: Void.self) { taskGroup in
            for operation in otherOperations {
                taskGroup.addTask {
                    try await self.performOperation(for: operation, handler: handler, group: group, operationsCount: operationsCount)
                }
            }
            while let _ = try await taskGroup.next() {}
        }

        // Tu cai lai NVD sau cung, tuan tu (truoc buoc inject profile
        // hang loat — thu tu inject giu nguyen nhu truoc: sau moi lan cai).
        for operation in selfOperations {
            try await self.performOperation(for: operation, handler: handler, group: group, operationsCount: operationsCount)
        }

        // Run standalone batch profile injection if cellular refresh group with at least 2 operations
        if isCellularRefreshGroup && operationsCount >= 2 && !group.sharedContext.pendingProfiles.isEmpty {
            debugLog("[PipelineRunner] Starting batch profile injection for \(group.sharedContext.pendingProfiles.count) app(s)...")
            let injectContext = StandaloneOperationContext(steps: .injectBatchProfiles, dbBackgroundContext: group.dbContext)
            let injectOp = try InjectBatchProfilesOperation(
                batches: Array(group.sharedContext.pendingProfiles.values),
                context: injectContext,
                onAppCompleted: { [weak self] bundleID in
                    if let op = operations.first(where: { $0.bundleIdentifier == bundleID }) {
                        self?.progress.progress(for: op)?.completedUnitCount = 100
                    }
                }
            )
            try await injectOp.execute()
        }

        await MainActor.run {
            group.completionHandler?(group.results)
        }
        
        return group
    }
    
    func performOperation(for operation: AppOperation, handler: PipelineExecutionHandler, group: RefreshGroup, operationsCount: Int = 1) async throws {
        debugLog("[AppManager] performOperation: Starting execution for app: \(operation.bundleIdentifier)")
        // NVD 1.2 build 23: moi operation giu rieng 1 luot keepalive
        // tam thoi (long vao luot cua perform()). Neu co duong nao tat
        // keepalive giua refresh, operation tiep theo bat lai ngay o
        // day; dem tham chieu can bang nen defer cuoi perform() van
        // tat sach khi xong.
        BackgroundServiceManager.beginTemporaryKeepalive()
        defer {
            BackgroundServiceManager.endTemporaryKeepalive()
            // request update view context's in-mem coredata caches (coz we worked so far on bg context)
            Task { @MainActor in
                DatabaseManager.shared.viewContext.processPendingChanges()
            }
        }
        do {
            var usedResignFallback = false
            let result: InstalledApp
            do {
                result = try await self.performPipeline(for: operation, handler: handler, group: group, operationsCount: operationsCount)
            } catch {
                let isCertRevokedOrExpired: Bool
                if case OperationError.certificateRevoked = error {
                    isCertRevokedOrExpired = true
                } else if case OperationError.certificateExpired = error {
                    isCertRevokedOrExpired = true
                } else {
                    isCertRevokedOrExpired = false
                }
                guard isCertRevokedOrExpired,
                      case .refresh(let installedApp) = operation,
                      CertificateManager.shared.activeCertificate != nil,
                      (FileManager.default.fileExists(atPath: installedApp.fileURL.path) || installedApp.bundleIdentifier.isAltStoreAppID) else {
                    throw error
                }
                debugLog("[AppManager] performOperation: Refresh failed (\(error.localizedDescription)); falling back to .resign for '\(installedApp.bundleIdentifier)'.")
                usedResignFallback = true
                result = try await self.performPipeline(for: .resign(installedApp), handler: handler, group: group, operationsCount: operationsCount)
            }
            if operationsCount <= 1 {
                progress.set(nil, for: operation)
                debugLog("[AppManager] performOperation: completed successfully. progress was reset for installedApp: \(result.bundleIdentifier)")
            } else if usedResignFallback {
                progress.progress(for: operation)?.completedUnitCount = 100
            }
            
            // persist the result
            let bundleID = result.bundleIdentifier
            let dbContext = group.dbContext
            do {
                try await dbContext.perform {
                    let hasChanges = dbContext.hasChanges
                    if hasChanges {
                        try dbContext.save()
                    }
                    debugLog("[AppManager] performOperation: Context changes were saved for installedApp: \(bundleID)")
                }
            } catch {
                debugLog("[AppManager] perform(): Failed to save InstalledApp to database. \(error.localizedDescription)")
            }
            
            group.set(.success(result), forAppWithBundleIdentifier: bundleID)
            debugLog("[AppManager] performOperation: Execution SUCCESS for app: \(operation.bundleIdentifier)")
            
            let elapsed = CFAbsoluteTimeGetCurrent() - group.operationStartTime
            operation.logSummary(status: "SUCCESS", elapsed: elapsed)
            
            debugLog("[AppManager] performOperation: Reloading widget timelines...")
            await WidgetDataManager.publishCurrentInstalledApps(in: dbContext)
            debugLog("[AppManager] performOperation: Reloading COMPLETE for widget timelines.")
            
            // NVD fix: bo len lich canh bao het han (ScheduleExpiration-
            // WarningNotificationOperation) — bo he thong canh bao nay.
            await CellularRefreshManager.shared.turnOnDataIfNeeded()
        } catch {
            await CellularRefreshManager.shared.turnOnDataIfNeeded()
            progress.set(nil, for: operation)
            
            let elapsed = CFAbsoluteTimeGetCurrent() - group.operationStartTime
            let isCancelled = Task.isCancelled || error is CancellationError
            let status = isCancelled ? "CANCELLED" : "FAILED"
            if isCancelled {
                debugLog("[AppManager] performOperation: Execution CANCELLED for app: \(operation.bundleIdentifier)")
            } else {
                debugLog("[AppManager] performOperation: Execution FAILED for app: \(operation.bundleIdentifier) with error: \(error.localizedDescription)")
            }
            operation.logSummary(status: status, elapsed: elapsed, error: error)
            
            if isCancelled {
                // Cancellation error is logged and ignored
                group.set(.failure(OperationError.cancelled), forAppWithBundleIdentifier: operation.bundleIdentifier)
                return
            }
            
            let mappedError = logger.getMappedError(for: operation, error: error)
            
            logger.log(error, operation: operation.loggedErrorOperation, app: operation.app)
            
            group.set(.failure(mappedError), forAppWithBundleIdentifier: operation.bundleIdentifier)
        }
    }
    
    private func performPipeline(for operation: AppOperation, handler: PipelineExecutionHandler, group: RefreshGroup, operationsCount: Int = 1) async throws -> InstalledApp
    {
        let pipelineSteps = PipelineStepDefinition.steps(for: operation)
        // NVD 1.2 build 1 (multi-account): tai khoan ky thao tac nay —
        // app nho trong resolvedSigningAccountID, neu khong co thi lay
        // accountID cua nhom (gia han da chia nhom). Cert uu tien slot
        // rieng cua tai khoan do, roi ve cert global neu chua co.
        let operationAccountID = (operation.app as? InstalledApp)?.resolvedSigningAccountID ?? group.accountID
        let activeSigningCert: ALTCertificate?
        if let operationAccountID, let perAccountCert = CertificateManager.shared.certificate(forAccountID: operationAccountID) {
            activeSigningCert = perAccountCert
        } else {
            activeSigningCert = CertificateManager.shared.activeCertificate?.certificate
        }
        let context = InstallAppOperationContext(
            pipelineSteps: pipelineSteps,
            bundleIdentifier: operation.bundleIdentifier,
            dbBackgroundContext: group.dbContext,
            sharedContext: group.sharedContext,
            handler: handler,
            additionalEntitlements: defaultEntitlements,
            activeSigningCertificate: activeSigningCert
        )
        context.accountID = operationAccountID
        context.isCellularRefreshGroup = group.isCellularRefreshGroup
        context.groupOperationsCount = operationsCount
        
        switch operation {
            case .install(_, let customID), .reinstall(_, let customID):
                context.customBundleIdentifier = customID
            case .update(_, let customID):
                context.customBundleIdentifier = customID
                context.isStoreUpdate = true
            case .resign(_, let mode):
                context.alternateIconMode = mode
            default:
                break
        }
        
        if let app = operation.app as? InstalledApp {
            context.installedApp = app
            context.appBundleFingerprint = app.appBundleFingerprint
            context.useMainProfile = app.useMainProfile
            context.customBundleIdentifier = app.customBundleIdentifier
            context.targetAppBundle = ALTApplication(fileURL: app.fileURL)
        }
        
        context.beginInstallationHandler = { (installedApp) in
            group.beginInstallationHandler?(installedApp)
        }
        
        var downloadingApp = operation.app
        if let installedApp = operation.app as? InstalledApp {
            if case .resign = operation { downloadingApp = installedApp }
            else if let storeApp = installedApp.storeApp, !FileManager.default.fileExists(atPath: installedApp.fileURL.path) {
                downloadingApp = storeApp
            }
        }
        
        let permissionReviewMode: PermissionReviewMode
        switch operation {
            case .install, .reinstall: permissionReviewMode = .all
            case .update: permissionReviewMode = .added
            default: permissionReviewMode = .none
        }
        
        let permissionsMode = UserDefaults.standard.permissionCheckingDisabled ? .none : permissionReviewMode
        let operationProgress = progress.progress(for: operation)
        return try await PipelineExecutor.shared.executePipeline(
            steps: pipelineSteps,
            context: context,
            operation: operation,
            group: group,
            downloadingApp: downloadingApp,
            permissionsMode: permissionsMode,
            operationProgress: operationProgress
        )
    }
}

extension RefreshGroup {
    var context: StandaloneOperationContext {
        let ctx = StandaloneOperationContext(steps: [], dbBackgroundContext: dbContext)
        ctx.error = self.error
        return ctx
    }
}


