//
//  AppManager.swift
//  AltStore
//
//  Created by Riley Testut on 5/29/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

import Foundation
import CoreData
@preconcurrency import UIKit
import SideSign
import UserNotifications
import MobileCoreServices
import Intents
import Combine
import UniformTypeIdentifiers

extension AppManager
{
    static let enableJITResultNotificationID = "nvdsideload-enable-jit"
}

final class AppManager: ObservableObject, @unchecked Sendable
{
    static let shared = AppManager()

    lazy var pipelineRunner: PipelineRunner = {
        PipelineRunner(
            progress: self, 
            context: self, 
            logger: self, 
            defaultEntitlements: OperationEntitlements.defaultAdditionalEntitlements
        )
    }()

    @Published private var installationProgress = [String: Progress]()
    @Published private var refreshProgress = [String: Progress]()
    private var cancellables: Set<AnyCancellable> = []
    
    private let progressLock = NSLock()
    
    // NVD 1.2 build 28: thoi diem bat dau moi progress — khi phim tat gia
    // han chay luc app o nen, pipeline co the bi suspend giua chung va de
    // lai progress "mo coi" trong bo nho: app mo len thay o het han song
    // mai, giu de mo menu va "Gia han tat ca" deu bi chan (phai tat han
    // app). Entry qua cu (> staleProgressInterval) bi coi la chet va xoa.
    private var progressStartedAt = [String: Date]()
    private var activePipelines = 0
    func pipelineDidStart() { self.progressLock.withLock { self.activePipelines += 1 } }
    func pipelineDidEnd() { self.progressLock.withLock { self.activePipelines = max(0, self.activePipelines - 1) } }
    static let staleProgressInterval: TimeInterval = 300
    static let didClearStaleProgressNotification = Notification.Name("NVDDidClearStaleProgress")
    
    private init() {
        /// Every time refreshProgress is changed, update all InstalledApps in memory
        /// so that app.isRefreshing == refreshProgress.keys.contains(app.bundleID)
        ///
        self.$refreshProgress
            .receive(on: RunLoop.main)
            .map(\.keys)
            .flatMap { (bundleIDs) in
                DatabaseManager.shared.viewContext.registeredObjects.publisher
                    .compactMap { $0 as? InstalledApp }
                    .map { ($0, bundleIDs.contains($0.bundleIdentifier)) }
            }
            .sink { (installedApp, isRefreshing) in
                if installedApp.isRefreshing != isRefreshing {
                    installedApp.isRefreshing = isRefreshing
                }
            }
            .store(in: &self.cancellables)
        
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            AppManager.shared.clearStaleProgress()
        }
    }
    
    /// NVD 1.2 build 28: xoa progress mo coi (xem progressStartedAt).
    func clearStaleProgress()
    {
        let removed: Bool = self.progressLock.withLock {
            let now = Date()
            // Khong con pipeline nao chay -> moi progress con lai deu mo coi.
            let stale: [String] = self.activePipelines == 0
                ? Array(Set(self.refreshProgress.keys).union(self.installationProgress.keys))
                : self.progressStartedAt.filter { now.timeIntervalSince($0.value) > AppManager.staleProgressInterval }.map(\.key)
            guard !stale.isEmpty else { return false }
            for bundleID in stale
            {
                self.progressStartedAt[bundleID] = nil
                self.refreshProgress[bundleID] = nil
                self.installationProgress[bundleID] = nil
            }
            debugLog("[AppManager] clearStaleProgress: removed \(stale)")
            return true
        }
        if removed
        {
            NotificationCenter.default.post(name: AppManager.didClearStaleProgressNotification, object: nil)
        }
    }

    func reconcileInstalledApps() async {
        guard !self.isActivelyManagingAnyApp else {
            debugLog("[AppManager] Skipping reconcileInstalledApps: operations in progress")
            return
        }

        let dbBackgroundContext = DatabaseManager.shared.persistentContainer.newBackgroundContext()

        do {
            let (activeBundleIDs, activeSignatures, altStoreApp) = try await dbBackgroundContext.perform {
                let installedApps = InstalledApp.all(in: dbBackgroundContext)
                var altStore: InstalledApp?

                #if !targetEnvironment(simulator)
                let legacyApps = Set(UserDefaults.standard.legacySideloadedApps ?? [])

                for app in installedApps {
                    if app.bundleIdentifier == StoreApp.altstoreAppID {
                        altStore = app
                        continue
                    }

                    guard app.isActive, !self.isActivelyManagingApp(withBundleID: app.bundleIdentifier) else { continue }

                    let isDeclared = UTType(app.installedAppUTI)?.isDeclared ?? false
                    guard !isDeclared, !legacyApps.contains(app.bundleIdentifier) else { continue }

                    CacheResignedMetadataOperation.clearCustomizations(for: app)
                    dbBackgroundContext.delete(app)
                    if var patched = UserDefaults.standard.patchedApps {
                        patched.removeAll { $0 == app.bundleIdentifier }
                        UserDefaults.standard.patchedApps = patched
                    }
                }

                if dbBackgroundContext.hasChanges {
                    try dbBackgroundContext.save()
                }
                #else
                altStore = installedApps.first { $0.bundleIdentifier == StoreApp.altstoreAppID }
                #endif

                let active = installedApps.filter { !$0.isDeleted }
                let ids = Set(active.map(\.resignedBundleIdentifier))
                let sigs = Set(active.compactMap(\.appBundleFingerprint))

                return (ids, sigs, altStore)
            }

            CacheAppOperation.pruneUnusedCaches(activeSignatures: activeSignatures, activeBundleIDs: activeBundleIDs) { [weak self] in
                self?.isActivelyManagingApp(withBundleID: $0) ?? false
            }
        } catch {
            debugLog("[AppManager] Error reconciling installed apps: \(error)")
        }
    }

    


    func appsToDeactivate(for installedApp: InstalledApp) -> [InstalledApp]? {
        guard !UserDefaults.standard.isAppLimitDisabled,
              let activeAppsLimit = UserDefaults.standard.activeAppsLimit
        else { return nil }

        let activeApps = InstalledApp.fetchActiveApps(in: DatabaseManager.shared.viewContext)
            .filter { $0.resignedBundleIdentifier != installedApp.resignedBundleIdentifier }
            .filter { ($0.team?.type ?? .unknown) == .free }
            .sorted { ($0.name, $0.refreshedDate) < ($1.name, $1.refreshedDate) }

        let activeAppsCount = activeApps.map(\.requiredActiveSlots).reduce(0, +)
        let availableActiveApps = max(activeAppsLimit - activeAppsCount, 0)

        guard installedApp.requiredActiveSlots > availableActiveApps else { return nil }
        return activeApps.filter { $0.bundleIdentifier != StoreApp.altstoreAppID }
    }
    
    func clearAppCache(completion: @escaping (Result<Void, Error>) -> Void)
    {
        Task.detached {
            do {
                let dbBackgroundContext = DatabaseManager.shared.persistentContainer.newBackgroundContext()
                let context = StandaloneOperationContext(steps: .clearAppCache, dbBackgroundContext: dbBackgroundContext)
                try await ClearAppCacheOperation(context: context).execute()
                completion(.success(()))
            } catch {
                completion(.failure(error))
            }
        }
    }

    func syncAppIDs(completionHandler: @escaping (Result<Void, Error>) -> Void)
    {
        guard AuthManager.shared.isAuthenticated else {
            debugLog("[AppManager] syncAppIDs: User is unauthenticated. Skipping syncAppIDs.")
            completionHandler(.failure(OperationError.notAuthenticated))
            return
        }
        
        Task.detached(priority: .utility) {
            do {
                let managedObjectContext = self.getValidDbContext()
                let context = StandaloneOperationContext(steps: .syncAppIDs, dbBackgroundContext: managedObjectContext)
                try await AuthManager.shared.getAuthenticatedSession()
                
                let syncAppIDsOperation = try SyncAppIDsOperation(context: context)
                try await syncAppIDsOperation.execute()
                completionHandler(.success(()))
            } catch {
                completionHandler(.failure(error))
            }
        }
    }

    @discardableResult
    func install(_ target: InstallTarget,
                 presentingViewController: UIViewController? = nil,
                 dbBackgroundContext: NSManagedObjectContext? = nil,
                 context: StandaloneOperationContext? = nil,
                 completionHandler: @escaping (Result<InstalledApp, Error>) -> Void) -> RefreshGroup
    {
        debugLog("[AppManager] install() called for target: \(target)")
        let pipelineHandler = self.makePipelineHandler(presentingViewController: presentingViewController)
        let dbContext = self.getValidDbContext(dbBackgroundContext ?? context?.dbBackgroundContext)

        // NVD Sideload 1.0 §3.4 (đường B): tự bật tunnel trước khi cài
        // rồi tắt sau khi cài xong — giống cửa sổ VPN của gia hạn.
        // begin không bao giờ ném lỗi nên cài đặt chạy y như cũ khi
        // không bật được VPN.
        // NVD Sideload 1.0 build 11: pipeline CHO vpnTask xong moi chay
        // (preTask) — truoc day pipeline chay dua voi tunnel chua len
        // nen chet o buoc gui/cai truoc khi kip ky xong (ky Apple ID
        // chay o fetchProvisioningProfiles + resignApp, TRUOC sendApp /
        // installApp theo thu tu pipeline), roi tat VPN, bam lai thi
        // bat len — cu bat tat lien tuc. Cho tunnel san sang roi moi
        // chay pipeline thi ky → gui → cai chay lien mach trong 1 lan
        // bam; neu tunnel khong len thi bao loi ket noi ro rang thay
        // vi loi cai chung chung.
        let vpnTask = Task { await RefreshVPNController.shared.beginVPNForInstall() }

        let app = self.resolveApp(for: target)
        return self.pipelineRunner.performSingleOperation(
            .install(app),
            handler: pipelineHandler,
            dbContext: dbContext,
            preTask: { _ = await vpnTask.value },
            completionHandler: { result in
                Task {
                    if await vpnTask.value {
                        await RefreshVPNController.shared.endVPNForInstall()
                    }
                }
                if case .success(let installedApp) = result,
                   UserDefaults.standard.isAutoLaunchAppAfterInstallEnabled,
                   installedApp.bundleIdentifier != StoreApp.altstoreAppID {
                    Task { @MainActor in
                        UIApplication.shared.open(installedApp.openAppURL)
                    }
                }
                completionHandler(result)
            }
        )
    }

    private func resolveApp(for target: InstallTarget) -> AppProtocol {
        switch target {
        case .app(let app):
            return app
        case .url(let url):
            if url.isFileURL,
               let packageType = PackageType(url: url),
               let (bundleID, appName) = try? Self.readAppMetadata(from: url, packageType: packageType) {
                return AnyApp(name: appName, bundleIdentifier: bundleID, url: url, storeApp: nil)
            }
            let name = url.deletingPathExtension().lastPathComponent
            return AnyApp(name: name, bundleIdentifier: name, url: url, storeApp: nil)
        }
    }

    private static func readAppMetadata(from url: URL, packageType: PackageType) throws -> (bundleIdentifier: String, name: String) {
        switch packageType {
        case .ipa:
            let reader = try Archive.Reader.open(at: url)
            try reader.goToFirstFile()
            var plistData: Data?
            repeat {
                let filename = try reader.currentFilename()
                let components = filename.components(separatedBy: "/")
                if components.count == 3 && components[0] == "Payload" && components[1].hasSuffix(".app") && components[2] == "Info.plist" {
                    plistData = try reader.readCurrentFile()
                    break
                }
            } while reader.goToNextFile()

            guard let data = plistData else {
                throw OperationError.invalidApp(reason: "Archive missing valid Payload/*.app/Info.plist")
            }
            let parser = try InfoPlistParser(data: data)
            guard let bundleIdentifier = parser.bundleIdentifier, !bundleIdentifier.isEmpty else {
                throw OperationError.invalidApp(reason: "Archive missing valid bundle identifier in Info.plist")
            }
            let appName = parser.displayName ?? parser.bundleName ?? url.deletingPathExtension().lastPathComponent
            return (bundleIdentifier, appName)

        case .app:
            let parser = try InfoPlistParser(bundleURL: url)
            guard let bundleIdentifier = parser.bundleIdentifier, !bundleIdentifier.isEmpty else {
                throw OperationError.invalidApp(reason: "Invalid Info.plist in app directory")
            }
            let appName = parser.displayName ?? parser.bundleName ?? url.lastPathComponent
            return (bundleIdentifier, appName)
        }
    }
    
    @discardableResult
    func update(_ installedApp: InstalledApp,
                to version: AppVersion? = nil,
                presentingViewController: UIViewController?,
                completionHandler: @escaping (Result<InstalledApp, Error>) -> Void) -> Progress
    {
        debugLog("[AppManager] update() called for app: \(installedApp.bundleIdentifier)")
        guard let appVersion = version ?? installedApp.storeApp?.latestSupportedVersion else {
            completionHandler(.failure(OperationError.missingUpdate(appName: installedApp.name)))
            return Progress.discreteProgress(totalUnitCount: 1)
        }
        guard appVersion as AnyObject !== installedApp else {
            completionHandler(.failure(OperationError.invalidParameters("Make sure we never accidentally 'update' to already installed app.")))
            return Progress.discreteProgress(totalUnitCount: 1)
        }
        let pipelineHandler = self.makePipelineHandler(presentingViewController: presentingViewController)
        let dbContext = self.getValidDbContext()
        let group = self.pipelineRunner.performSingleOperation(
            .update(appVersion, customBundleIdentifier: installedApp.customBundleIdentifier), 
            handler: pipelineHandler, 
            dbContext: dbContext, 
            completionHandler: completionHandler
        )
        return group.progress
    }
    
    @discardableResult
    func refresh(_ installedApps: [InstalledApp],
                 presentingViewController: UIViewController?,
                 dbContext: NSManagedObjectContext? = nil,
                 group: RefreshGroup? = nil,
                 // NVD 1.2 build 11: mac dinh tuan tu cho moi duong (ca nut
                 // "Gia han tat ca" trong app) — nhom song song tranh nhau
                 // 1 tunnel + 1 Anisette va NVD Sideload khong duoc xep cuoi.
                 sequentialGroups: Bool = true) -> RefreshGroup
    {
        debugLog("[AppManager] refresh() called for apps: \(installedApps.map { $0.bundleIdentifier })")
        let pipelineHandler = self.makePipelineHandler(presentingViewController: presentingViewController)
        
        let actualGroup: RefreshGroup
        if let group = group {
            actualGroup = group
        } else {
            let context = self.getValidDbContext(dbContext)
            actualGroup = RefreshGroup(dbContext: context)
        }
        
        actualGroup.activeTask = Task.detached {
            do {
                // NVD 1.2 build 1: neu bat "chi bat VPN khi gia han" thi bat
                // LocalDevVPN truoc khi gia han roi tat ngay sau do. Cac
                // truong hop khong ap dung (nen/EMProxy/remote/VPN da bat)
                // chay y nhu cu — xem RefreshVPNController.
                try await RefreshVPNController.shared.withVPNIfNeeded {
                    // NVD 1.2 build 1 (multi-account): chia app theo tai
                    // khoan da ky (resolvedSigningAccountID) roi gia han
                    // tung nhom doc lap — mot tai khoan loi (het phien,
                    // bi thu hoi cert, vuot gioi han 3 app) chi anh huong
                    // app cua chinh no. Mot nhom thi chay duong cu.
                    let partitions = Dictionary(grouping: installedApps, by: { $0.resolvedSigningAccountID ?? "" })
                    if partitions.count <= 1 {
                        actualGroup.accountID = installedApps.first?.resolvedSigningAccountID
                        try await self.pipelineRunner.perform(installedApps.map { .refresh($0) }, handler: pipelineHandler, group: actualGroup)
                    } else if sequentialGroups {
                        // NVD 1.2 build 9 (huong B — khop SideStore goc):
                        // duong nen/intent chay tuan tu 1 nhom — cac nhom
                        // song song tranh nhau 1 tunnel + 1 Anisette tren
                        // may, dot het ngan sach 27 giay cua intent.
                        // Nhom chua NVD Sideload chay cuoi cung (giong
                        // fetchAppsForRefreshingAll xep NVD cuoi), de app
                        // khac xong truoc khi tu cai lai chinh no.
                        // (Khoi tao child group lap lai nhanh song song
                        // co chu dich — giu nhanh trong-app khong doi.)
                        actualGroup.progress.totalUnitCount = Int64(installedApps.count * 100)
                        actualGroup.isCellularRefreshGroup = installedApps.count >= 2 && CellularRefreshManager.shared.isCellularMode
                        let orderedPartitions = partitions.sorted { lhs, rhs in
                            let lhsHasSelf = lhs.value.contains { $0.bundleIdentifier == StoreApp.altstoreAppID }
                            let rhsHasSelf = rhs.value.contains { $0.bundleIdentifier == StoreApp.altstoreAppID }
                            return rhsHasSelf && !lhsHasSelf
                        }
                        for (accountID, apps) in orderedPartitions {
                            let child = RefreshGroup(dbContext: actualGroup.dbContext)
                            child.accountID = accountID.isEmpty ? nil : accountID
                            child.isCellularRefreshGroup = actualGroup.isCellularRefreshGroup
                            child.beginInstallationHandler = actualGroup.beginInstallationHandler
                            actualGroup.progress.addChild(child.progress, withPendingUnitCount: Int64(apps.count * 100))
                            child.completionHandler = { results in
                                for (bundleID, result) in results {
                                    actualGroup.set(result, forAppWithBundleIdentifier: bundleID)
                                }
                            }
                            do {
                                try await self.pipelineRunner.perform(apps.map { .refresh($0) }, handler: pipelineHandler, group: child)
                            } catch {
                                // perform() da ghi loi tung app vao
                                // child.results (qua defer); gop ve nhom
                                // cha, khong nem ra ngoai de nhom khac
                                // van chay tiep.
                                for (bundleID, result) in child.results {
                                    actualGroup.set(result, forAppWithBundleIdentifier: bundleID)
                                }
                            }
                        }
                        // Co nhom loi thi ghi loi dau tien vao nhom cha
                        // (ket qua tung app da gop day du o tren).
                        if let firstFailure = actualGroup.results.values.compactMap({ result -> Error? in
                            if case .failure(let error) = result { return error }
                            return nil
                        }).first {
                            actualGroup.error = firstFailure
                        }
                        await MainActor.run { actualGroup.completionHandler?(actualGroup.results) }
                    } else {
                        actualGroup.progress.totalUnitCount = Int64(installedApps.count * 100)
                        actualGroup.isCellularRefreshGroup = installedApps.count >= 2 && CellularRefreshManager.shared.isCellularMode
                        try await withThrowingTaskGroup(of: Void.self) { taskGroup in
                            for (accountID, apps) in partitions {
                                taskGroup.addTask {
                                    // Moi nhom con co SharedPipelineContext
                                    // rieng (RefreshGroup moi) — cache
                                    // appIDs/appGroups + batch profile theo
                                    // nhom; dbContext dung chung voi nhom cha.
                                    let child = RefreshGroup(dbContext: actualGroup.dbContext)
                                    child.accountID = accountID.isEmpty ? nil : accountID
                                    child.isCellularRefreshGroup = actualGroup.isCellularRefreshGroup
                                    child.beginInstallationHandler = actualGroup.beginInstallationHandler
                                    actualGroup.progress.addChild(child.progress, withPendingUnitCount: Int64(apps.count * 100))
                                    child.completionHandler = { results in
                                        for (bundleID, result) in results {
                                            actualGroup.set(result, forAppWithBundleIdentifier: bundleID)
                                        }
                                    }
                                    do {
                                        try await self.pipelineRunner.perform(apps.map { .refresh($0) }, handler: pipelineHandler, group: child)
                                    } catch {
                                        // perform() da ghi loi tung app vao
                                        // child.results (qua defer); gop
                                        // ve nhom cha, khong nem ra ngoai
                                        // de nhom khac van chay tiep.
                                        for (bundleID, result) in child.results {
                                            actualGroup.set(result, forAppWithBundleIdentifier: bundleID)
                                        }
                                    }
                                }
                            }
                            while let _ = try await taskGroup.next() {}
                        }
                        // Co nhom loi thi ghi loi dau tien vao nhom cha
                        // (ket qua tung app da gop day du o tren).
                        if let firstFailure = actualGroup.results.values.compactMap({ result -> Error? in
                            if case .failure(let error) = result { return error }
                            return nil
                        }).first {
                            actualGroup.error = firstFailure
                        }
                        await MainActor.run { actualGroup.completionHandler?(actualGroup.results) }
                    }
                }
            } catch {
                actualGroup.error = error
                let results = Dictionary(uniqueKeysWithValues: installedApps.map { ($0.bundleIdentifier, Result<InstalledApp, Error>.failure(error)) })
                actualGroup.completionHandler?(results)
            }
        }
        
        return actualGroup
    }
    
    func activate(_ installedApp: InstalledApp, presentingViewController: UIViewController?, completionHandler: @escaping (Result<InstalledApp, Error>) -> Void)
    {
        debugLog("[AppManager] activate() called for app: \(installedApp.bundleIdentifier)")
        let pipelineHandler = self.makePipelineHandler(presentingViewController: presentingViewController)
        let dbContext = self.getValidDbContext()
        self.pipelineRunner.performSingleOperation(.activate(installedApp), handler: pipelineHandler, dbContext: dbContext, completionHandler: completionHandler)
    }
    
    func deactivate(_ installedApp: InstalledApp, presentingViewController: UIViewController?, completionHandler: @escaping (Result<InstalledApp, Error>) -> Void)
    {
        debugLog("[AppManager] deactivate() called for app: \(installedApp.bundleIdentifier)")
        let pipelineHandler = self.makePipelineHandler(presentingViewController: presentingViewController)
        let dbContext = self.getValidDbContext()
        self.pipelineRunner.performSingleOperation(.deactivate(installedApp), handler: pipelineHandler, dbContext: dbContext, completionHandler: completionHandler)
    }
    
    func deleteApp(_ installedApp: InstalledApp, presentingViewController: UIViewController?, completionHandler: @escaping (Result<InstalledApp, Error>) -> Void)
    {
        debugLog("[AppManager] deleteApp() called for app: \(installedApp.bundleIdentifier)")
        let pipelineHandler = self.makePipelineHandler(presentingViewController: presentingViewController)
        let dbContext = self.getValidDbContext()
        self.pipelineRunner.performSingleOperation(.deleteApp(installedApp), handler: pipelineHandler, dbContext: dbContext, completionHandler: completionHandler)
    }
    
    @discardableResult
    func reinstall(_ installedApp: InstalledApp,
                  presentingViewController: UIViewController?,
                  completionHandler: @escaping (Result<InstalledApp, Error>) -> Void) -> RefreshGroup
    {
        debugLog("[AppManager] reinstall() called for app: \(installedApp.bundleIdentifier)")
        let pipelineHandler = self.makePipelineHandler(presentingViewController: presentingViewController)
        let dbContext = self.getValidDbContext()
        return self.pipelineRunner.performSingleOperation(.reinstall(installedApp), handler: pipelineHandler, dbContext: dbContext, completionHandler: completionHandler)
    }
    
    @discardableResult
    func resign(_ installedApp: InstalledApp,
                alternateIconMode: AlternateIconMode = .preserve,
                presentingViewController: UIViewController?,
                completionHandler: @escaping (Result<InstalledApp, Error>) -> Void) -> RefreshGroup
    {
        debugLog("[AppManager] resign() called for app: \(installedApp.bundleIdentifier)")
        let pipelineHandler = self.makePipelineHandler(presentingViewController: presentingViewController)
        let dbContext = self.getValidDbContext()
        return self.pipelineRunner.performSingleOperation(.resign(installedApp, alternateIconMode: alternateIconMode), handler: pipelineHandler, dbContext: dbContext, completionHandler: completionHandler)
    }
    
    func backup(_ installedApp: InstalledApp, presentingViewController: UIViewController?, completionHandler: @escaping (Result<InstalledApp, Error>) -> Void)
    {
        debugLog("[AppManager] backup() called for app: \(installedApp.bundleIdentifier)")
        let pipelineHandler = self.makePipelineHandler(presentingViewController: presentingViewController)
        let dbContext = self.getValidDbContext()
        self.pipelineRunner.performSingleOperation(.backup(installedApp), handler: pipelineHandler, dbContext: dbContext, completionHandler: completionHandler)
    }
    
    func restore(_ installedApp: InstalledApp, presentingViewController: UIViewController?, completionHandler: @escaping (Result<InstalledApp, Error>) -> Void)
    {
        debugLog("[AppManager] restore() called for app: \(installedApp.bundleIdentifier)")
        let pipelineHandler = self.makePipelineHandler(presentingViewController: presentingViewController)
        let dbContext = self.getValidDbContext()
        self.pipelineRunner.performSingleOperation(.restore(installedApp), handler: pipelineHandler, dbContext: dbContext, completionHandler: completionHandler)
    }
    
    func removeApp(_ installedApp: InstalledApp, presentingViewController: UIViewController? = nil, completionHandler: @escaping (Result<Void, Error>) -> Void)
    {
        debugLog("[AppManager] removeApp() called for app: \(installedApp.bundleIdentifier)")
        let pipelineHandler = self.makePipelineHandler(presentingViewController: presentingViewController)
        let dbContext = self.getValidDbContext()
        self.pipelineRunner.performVoidOperation(.removeApp(installedApp), handler: pipelineHandler, dbContext: dbContext, completionHandler: completionHandler)
    }
    
    func removeDeactivatedApp(_ installedApp: InstalledApp, completionHandler: @escaping (Result<Void, Error>) -> Void)
    {
        self.removeApp(installedApp, completionHandler: completionHandler)
    }
    
    func enableJIT(for installedApp: InstalledApp, completionHandler: @escaping (Result<Void, Error>) -> Void)
    {
        Task.detached {
            debugLog("[AppManager] enableJIT() called for app: \(installedApp.bundleIdentifier)")
            let dbBackgroundContext = DatabaseManager.shared.persistentContainer.newBackgroundContext()
            let context = StandaloneOperationContext(steps: .enableJIT, dbBackgroundContext: dbBackgroundContext)
            do {
                let enableJITOperation = try EnableJITOperation(installedApp: installedApp, context: context)
                do {
                    _ = try await enableJITOperation.execute()
                    completionHandler(.success(()))
                } catch {
                    var appName: String = ""
                    installedApp.managedObjectContext?.performAndWait {
                        appName = installedApp.name
                    }
                    if appName.isEmpty { appName = installedApp.name }
                    let localizedTitle = String(format: NSLocalizedString("Failed to Enable JIT for %@", comment: ""), appName)
                    let mappedError = (error as NSError).withLocalizedTitle(localizedTitle)
                    self.log(error, operation: .enableJIT, app: installedApp)
                    completionHandler(.failure(mappedError))
                }
            } catch {
                completionHandler(.failure(error))
            }
        }
    }

    @discardableResult
    func backgroundRefresh(_ installedApps: [InstalledApp],
                           presentsNotifications: Bool = false,
                           completionHandler: @escaping (Result<[String: Result<InstalledApp, Error>], Error>) -> Void) throws -> BackgroundRefreshAppsOperation
    {
        let dbBackgroundContext = DatabaseManager.shared.persistentContainer.newBackgroundContext()
        let context = StandaloneOperationContext(steps: .backgroundRefreshApps, dbBackgroundContext: dbBackgroundContext)
        let backgroundRefreshAppsOperation = try BackgroundRefreshAppsOperation(installedApps: installedApps, context: context)
        Task.detached {
            do {
                backgroundRefreshAppsOperation.presentsFinishedNotification = presentsNotifications
                
                let result = try await backgroundRefreshAppsOperation.execute()
                completionHandler(.success(result))
            } catch {
                completionHandler(.failure(error))
            }
        }
        return backgroundRefreshAppsOperation
    }
}

enum PackageType: String, CaseIterable, Sendable {
    case ipa
    case app

    init?(url: URL) {
        self.init(rawValue: url.pathExtension.lowercased())
    }
}

extension AppManager {
    enum InstallTarget: @unchecked Sendable, CustomStringConvertible {
        case url(URL)
        case app(AppProtocol)

        var description: String {
            switch self {
            case .url(let url): return "url(\(url.lastPathComponent))"
            case .app(let app): return "app(\(app.bundleIdentifier))"
            }
        }
    }
}
typealias InstallTarget = AppManager.InstallTarget

// MARK: - PipelineRunner Protocol Conformances
extension AppManager: PipelineProgress, PipelineExecutionContext, PipelineErrorLogger {
    
    private func makePipelineHandler(presentingViewController: UIViewController?) -> PipelineExecutionHandler {
        return PipelineHandler(
            isResignActive: presentingViewController is ResignAltStoreViewController,
            presenterProvider: { [weak presentingViewController] in
                presentingViewController?.presentedViewController ?? presentingViewController
            }
        )
    }

    private func getValidDbContext(_ context: NSManagedObjectContext? = nil) -> NSManagedObjectContext {
        context ?? DatabaseManager.shared.persistentContainer.newBackgroundContext()
    }


    

    func installationProgress(for app: AppProtocol) -> Progress?
    {
        return self.progressLock.withLock {
            self.installationProgress[app.bundleIdentifier]
        }
    }
    
    func refreshProgress(for app: AppProtocol) -> Progress?
    {
        // NVD 1.2 build 28: doc bundleID ngoai lock (tranh khoa cheo).
        let bundleID = app.bundleIdentifier
        return self.progressLock.withLock {
            if let startedAt = self.progressStartedAt[bundleID], Date().timeIntervalSince(startedAt) > AppManager.staleProgressInterval {
                self.progressStartedAt[bundleID] = nil
                self.refreshProgress[bundleID] = nil
                self.installationProgress[bundleID] = nil
                return nil
            }
            
            guard let progress = self.refreshProgress[bundleID] ?? self.installationProgress[bundleID] else {
                return nil
            }
            
            guard !progress.isCancelled else {
                self.refreshProgress[bundleID] = nil
                self.installationProgress[bundleID] = nil
                return nil
            }
            
            return progress
        }
    }
    
    func isActivelyManagingApp(withBundleID bundleID: String) -> Bool
    {
        let isActivelyManaging = self.installationProgress.keys.contains(bundleID) || self.refreshProgress.keys.contains(bundleID)
        return isActivelyManaging
    }
    
    var isActivelyManagingAnyApp: Bool
    {
        return self.progressLock.withLock {
            !self.installationProgress.isEmpty || !self.refreshProgress.isEmpty
        }
    }
    
    func progress(for operation: AppOperation) -> Progress?
    {
        // Access outside critical section to avoid deadlock due to `bundleIdentifier` potentially calling performAndWait() on main thread.
        let bundleID = operation.bundleIdentifier
        
        return self.progressLock.withLock {
            switch operation
            {
            case .install, .update, .reinstall: 
                return self.installationProgress[bundleID]
            case .refresh, .activate, .deactivate, .deleteApp, .backup, .restore, .resign, .removeApp, .removeDeactivatedApp: 
                return self.refreshProgress[bundleID]
            }
        }
    }
    
    func set(_ progress: Progress?, for operation: AppOperation)
    {
        // Access outside critical section to avoid deadlock due to `bundleIdentifier` potentially calling performAndWait() on main thread.
        let bundleID = operation.bundleIdentifier
        let operationName = String(describing: operation.loggedErrorOperation)

        self.progressLock.withLock {
            if progress == nil { self.progressStartedAt[bundleID] = nil }
            else if self.progressStartedAt[bundleID] == nil { self.progressStartedAt[bundleID] = Date() }
            switch operation
            {
            case .install, .update, .reinstall: 
                self.installationProgress[bundleID] = progress
            case .refresh, .activate, .deactivate, .deleteApp, .backup, .restore, .resign, .removeApp, .removeDeactivatedApp: 
                self.refreshProgress[bundleID] = progress
            }
            debugLog("[AppManager] setProgress: \(progress.map { "\($0)" } ?? "nil") for operation: .\(operationName), totalUnitCount: \(progress?.totalUnitCount ?? 0)")
        }
    }
    
    func getMappedError(for operation: AppOperation, error: Error) -> Error {
        var appName: String!
        if let app = operation.app as? (NSManagedObject & AppProtocol) {
            if let context = app.managedObjectContext {
                context.performAndWait {
                    appName = app.name
                }
            } else {
                appName = NSLocalizedString("Unknown App", comment: "")
            }
        } else {
            appName = operation.app.name
        }

        let localizedTitle: String
        switch operation
        {
            case .install:    localizedTitle = String(format: NSLocalizedString("Failed to Install %@",        comment: ""), appName)
            case .reinstall:  localizedTitle = String(format: NSLocalizedString("Failed to Reinstall %@",      comment: ""), appName)
            case .refresh:    localizedTitle = String(format: NSLocalizedString("Failed to Refresh %@",        comment: ""), appName)
            case .update:     localizedTitle = String(format: NSLocalizedString("Failed to Update %@",         comment: ""), appName)
            case .activate:   localizedTitle = String(format: NSLocalizedString("Failed to Activate %@",       comment: ""), appName)
            case .deactivate: localizedTitle = String(format: NSLocalizedString("Failed to Deactivate %@",     comment: ""), appName)
            case .deleteApp:  localizedTitle = String(format: NSLocalizedString("Failed to Deactivate %@",     comment: ""), appName)
            case .backup:     localizedTitle = String(format: NSLocalizedString("Failed to Backup %@",         comment: ""), appName)
            case .restore:    localizedTitle = String(format: NSLocalizedString("Failed to Restore %@ Backup", comment: ""), appName)
            case .resign:     localizedTitle = String(format: NSLocalizedString("Failed to Resign %@",         comment: ""), appName)
            case .removeApp, .removeDeactivatedApp: localizedTitle = String(format: NSLocalizedString("Failed to Remove %@", comment: ""), appName)
        }
        
        let nsError = error as NSError
        let mappedError = nsError.withLocalizedTitle(localizedTitle)
        return mappedError
    }
    
    func log(_ error: Error, operation: LoggedError.Operation, app: AppProtocol)
    {
        switch error
        {
            case is CancellationError: return // Don't log CancellationErrors
            case let nsError as NSError where nsError.domain == CancellationError()._domain: return
            default: break
        }

        // Sanitize NSError on same thread before performing background task.
        let sanitizedError = (error as NSError).sanitizedForSerialization()

        DatabaseManager.shared.persistentContainer.performBackgroundTask { context in
            var app = app
            if let managedApp = app as? NSManagedObject, let tempApp = context.object(with: managedApp.objectID) as? AppProtocol
            {
                app = tempApp
            }

            do
            {
                let loggedError = LoggedError(error: sanitizedError, app: app, operation: operation, context: context)
                debugLog("""
                [AppManager] log() error: \(sanitizedError)
                  • app            : \(app.bundleIdentifier)
                  • operation      : \(operation)
                  • loggedErrorID  : \(loggedError.objectID)
                """)
                if context.hasChanges {
                    try context.save()
                }
            }
            catch let saveError
            {
                debugLog("[NVDSideload] Failed to log error \(sanitizedError.domain) code \(sanitizedError.code) for \(app.bundleIdentifier): \(saveError)")
            }
        }
    }

}


