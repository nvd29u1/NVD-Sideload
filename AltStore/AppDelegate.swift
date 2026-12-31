//
//  AppDelegate.swift
//  AltStore
//
//  Created by Riley Testut on 5/9/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

@preconcurrency import UIKit
import UserNotifications
import BackgroundTasks
import AVFoundation
import Intents
import SideSign
import CoreData
import Nuke

extension AppDelegate
{
    nonisolated static let importAppDeepLinkNotification = Notification.Name(Bundle.Info.appbundleIdentifier + ".ImportAppDeepLinkNotification")
    
    nonisolated static let appBackupDidFinish = Notification.Name(Bundle.Info.appbundleIdentifier + ".AppBackupDidFinish")
    
    nonisolated static let importAppDeepLinkURLKey = "fileURL"
    nonisolated static let appBackupResultKey = "result"
    
    static func dumpSideBackupLogsIfNeeded() async {
        await Task.detached {
            for appGroup in Bundle.main.appGroups {
                guard let containerURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else { continue }
                let logFileURL = containerURL.appendingPathComponent("Logs", isDirectory: true).appendingPathComponent("SideBackup.log")
                debugLog("[AppDelegate] Checking for SideBackup log in group '\(appGroup)' at: \(logFileURL.path)")
                if FileManager.default.fileExists(atPath: logFileURL.path) {
                    debugLog("[AppDelegate] Found SideBackup log file in group '\(appGroup)'.")
                    do {
                        let logContents = try String(contentsOf: logFileURL, encoding: .utf8)
                        if logContents.isEmpty {
                            debugLog("[AppDelegate] SideBackup log file in group '\(appGroup)' is empty.")
                        } else {
                            debugLog("""
                            [SideBackup Logs (\(appGroup))]
                            
                            \(logContents.trimmingCharacters(in: .whitespacesAndNewlines))
                            
                            [SideBackup Logs End]
                            """)
                        }
                        try FileManager.default.removeItem(at: logFileURL)
                    } catch {
                        debugLog("[AppDelegate] Failed to read or delete SideBackup log file in group '\(appGroup)': \(error)")
                    }
                }
            }

        }.value
    }
}

// NVD Sideload build 35: bo @UIApplicationMain, diem vao o AltStore/main.m
// (kiem tra app khach LiveContainer truoc khi mo giao dien NVD).
final class AppDelegate: UIResponder, UIApplicationDelegate {

    var window: UIWindow?
    
    #if !os(tvOS)
    private let intentHandler = IntentHandler()
    private let viewAppIntentHandler = ViewAppIntentHandler()
    #endif
    
    public let consoleLog = ConsoleLog()

    // Holds an imported .ipa URL when the app isn't active yet (cold launch),
    // so the import notification can be posted once the app becomes active.
    private var pendingImportIPAURL: URL?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool
    {
        // navigation bar buttons spacing is too much (so hack it to use minimal spacing)
        // this is swift-5 specific behavior and might change
        // https://stackoverflow.com/a/64988363/11971304
        //
        // Warning: this affects all screens through out the app, and basically overrides storyboard
        let stackViewAppearance = UIStackView.appearance(whenContainedInInstancesOf: [UINavigationBar.self])
        stackViewAppearance.spacing = -8        // adjust as needed
        
        let dateFormatter = DateFormatter()
        dateFormatter.dateStyle = .medium
        dateFormatter.timeStyle = .medium
        let dateString = dateFormatter.string(from: Date())
        let versionString = Bundle.Info.activeBundleVersion

        func centerInBanner(_ text: String, width: Int = 49) -> String {
            let padding = max(0, width - text.count)
            let left = String(repeating: " ", count: padding / 2)
            let right = String(repeating: " ", count: padding - left.count)
            return "|\(left)\(text)\(right)|"
        }

        // register console logging and start capturing
        let suffixFormat: SuffixFormat = UserDefaults.standard.isRotateLogsOnStartupEnabled ? .timestamp : .none
        consoleLog.updateConfiguration(baseName: "console", suffixFormat: suffixFormat, policy: .subsequent)
        consoleLog.startCapturing()

        // register crash handler
        setupCrashHandler()
        
        UNUserNotificationCenter.current().delegate = self
        
        debugLog("===================================================")
        debugLog("|               App is Starting up                |")
        debugLog("===================================================")
        debugLog("| Console Logger started capturing output streams |")
        debugLog("===================================================")
        debugLog(centerInBanner(versionString))
        debugLog("===================================================")
        debugLog(centerInBanner(dateString))
        debugLog("===================================================")
        debugLog("\n")

        
        #if DEBUG
        UserDefaults.enableGlobalLogging()
//        UserDefaults.dumpAllSettingsOnBoot()
        #endif
        
        // Register default settings before doing anything else.
        UserDefaults.registerDefaults()
        // NVD 1.2 build 22: khong bat keepalive khi mo app — keepalive
        // chi bat trong luc dang gia han/cai (PipelineRunner).
        syncMinimuxerBackendFromUserDefaults()

        NVDLogging.setLogging(UserDefaults.standard.isNVDVerboseLoggingEnabled)
        AltSign.setLogging(UserDefaults.standard.isAltSignVerboseLoggingEnabled)
        minimuxerSetLogging(UserDefaults.standard.isMinimuxerVerboseLoggingEnabled)
        SideSignConfigManager.shared.applyConfigToDeveloperPortal()

        // Override point for customization after application launch.
//        UserDefaults.standard.setValue(true, forKey: "com.apple.CoreData.MigrationDebug")
//        UserDefaults.standard.setValue(true, forKey: "com.apple.CoreData.SQLDebug")
        

        // Trigger daily boot sync for Anisette servers if needed
        if !UserDefaults.standard.useOnDeviceAnisette{
            Task.detached {
                await AnisetteServersManager.shared.performDailySyncIfNeeded()
            }
        }

        // Recreate Database if requested
        // NOTE: Userdefaults are local to the app sandbox and are not shared
        if UserDefaults.standard.recreateDatabaseOnNextStart{
            // reset the state
            UserDefaults.standard.recreateDatabaseOnNextStart = false
            
            // re-create database
            DatabaseManager.recreateDatabase()
        }
        
        
        Task.detached {
            debugLog("[AppDelegate] Boot sequence starting...")
            await AppBootManager.shared.performBootSequence()
            debugLog("[AppDelegate] Boot sequence completed.")
        }
        
        
        let isFirstLaunch = (UserDefaults.standard.firstLaunch == nil)
        if isFirstLaunch
        {
            UserDefaults.standard.firstLaunch = Date()
        }
        
        Task.detached(priority: .userInitiated) {
            do
            {
                await MaintenanceManager.shared.performDatabaseMigrationIfNeeded()
                
                debugLog("Starting DatabaseManager...")
                try await DatabaseManager.shared.start()
                debugLog("Started DatabaseManager.")
                
                debugLog("Reconciling any staged drafts started...")
                await Self.reconcileSelfReinstallationIfNeeded()
                debugLog("Reconcile any staged drafts completed.")

                // NVD 1.2 build 1: migration da tai khoan (idempotent):
                // dua thong tin dang nhap cu ve slot rieng + dien
                // signingAccountID cho app cu. Chay sau khi DB mo xong,
                // truoc khi dang xuat lan dau (tren may moi khong co
                // tai khoan nao nen migration la no-op).
                AccountManager.shared.performStartupMigrations()

                await WidgetDataManager.publishCurrentInstalledAppsIfNeeded(in: DatabaseManager.shared.viewContext)
                
                if isFirstLaunch
                {
                    await AuthManager.shared.signOut()
                }

                // Perform one-time maintenance tasks after database is started
                await MaintenanceManager.shared.performMaintenanceIfNeeded()
            }
            catch
            {
                debugLog("Failed to start DatabaseManager. Error: \(error)")
            }
        }
        
        self.setTintColor()
        self.prepareImageCache()

        SecureValueTransformer.register()        
        
        #if DEBUG && targetEnvironment(simulator)
        UserDefaults.standard.isDebugModeEnabled = true
        #endif
        
        self.prepareForBackgroundFetch()

        // Build 48: khoi tao phan cay Ky .p12 + Tai IPA (logging,
        // Digger, may cai OTA, theo doi luot tai nen).
        NVDGopBootstrap.start()

        return true
    }
    
    func applicationDidEnterBackground(_ application: UIApplication)
    {
        // NVD 1.2 build 24: vao nen bat keepalive 3 phut roi tu tat
        // (giu phien dang nhap/2FA khi sang app khac lay ma).
        BackgroundServiceManager.beginBackgroundGraceKeepalive()
        // Make sure to update SceneDelegate.sceneDidEnterBackground() as well.
        guard let oneMonthAgo = Calendar.current.date(byAdding: .month, value: -1, to: Date()) else { return }
        
        let midnightOneMonthAgo = Calendar.current.startOfDay(for: oneMonthAgo)
        Task.detached(priority: .background) {
            do
            {
                try await DatabaseManager.shared.purgeLoggedErrors(before: midnightOneMonthAgo)
            }
            catch
            {
                debugLog("[NVDSideload] Failed to purge logged errors before \(midnightOneMonthAgo). \(error)")
            }
        }
             
    }

    func applicationWillResignActive(_ application: UIApplication)
    {
        NVDGopBootstrap.applicationWillResignActive()
    }

    func applicationWillEnterForeground(_ application: UIApplication)
    {
        NVDGopBootstrap.applicationWillEnterForeground()
        // NVD 1.2 build 24: ve foreground thi tha cua so keepalive nen.
        BackgroundServiceManager.endBackgroundGraceKeepalive()
        Task.detached {
            await AppManager.shared.reconcileInstalledApps()
        }
    }

    func applicationDidBecomeActive(_ application: UIApplication)
    {
        // NVD fix: bo tu kiem tra han khi mo app (NVDExpiryCheck) —
        // khong con tu ky lai im lang theo nguong ngay nua.

        // Flush any .ipa import that arrived before the app was active (cold launch).
        guard let url = self.pendingImportIPAURL else { return }
        self.pendingImportIPAURL = nil
        NotificationCenter.default.post(name: AppDelegate.importAppDeepLinkNotification, object: nil, userInfo: [AppDelegate.importAppDeepLinkURLKey: url])
    }

    func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey : Any]) -> Bool
    {
        return self.open(url)
    }

    // Build 48: he thong danh thuc app khi task tai nen cua tab
    // Tai IPA xong.
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void)
    {
        NVDGopBootstrap.handleEventsForBackgroundURLSession(identifier: identifier, completionHandler: completionHandler)
    }
    
    #if !os(tvOS)
    func application(_ application: UIApplication, handlerFor intent: INIntent) -> Any?
    {
        switch intent
        {
        case is RefreshAllIntent: return self.intentHandler
        case is ViewAppIntent: return self.viewAppIntentHandler
        default: return nil
        }
    }
    #endif
    
    func applicationWillTerminate(_ application: UIApplication) {
        // Stop console logging and clean up resources
        debugLog("\n ")
        debugLog("===================================================")
        debugLog("| Console Logger stopped capturing output streams |")
        debugLog("===================================================")
        debugLog("|           App is being terminated               |")
        debugLog("===================================================")
        consoleLog.stopCapturing()
    }
}

extension AppDelegate
{
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration
    {
        // Called when a new scene session is being created.
        // Use this method to select a configuration to create the new scene with.
        return UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
    }
    
    func application(_ application: UIApplication, didDiscardSceneSessions sceneSessions: Set<UISceneSession>)
    {
        // Called when the user discards a scene session.
        // If any sessions were discarded while the application was not running, this will be called shortly after application:didFinishLaunchingWithOptions.
        // Use this method to release any resources that were specific to the discarded scenes, as they will not return.
    }
}

private extension AppDelegate
{
    func setTintColor()
    {
        self.window?.tintColor = .altPrimary
    }
    
    func prepareImageCache()
    {
        // Avoid caching responses twice.
        DataLoader.sharedUrlCache.diskCapacity = 0
        
        let pipeline = ImagePipeline { configuration in
            do
            {
                let dataCache = try DataCache(name: "io.nvdsideload.Nuke")
                dataCache.sizeLimit = 512 * 1024 * 1024 // 512MB
                
                configuration.dataCache = dataCache
            }
            catch
            {
                debugLog("[AppDelegate] Failed to create image disk cache. Falling back to URL cache. \(error.localizedDescription)")
            }
        }
        
        ImagePipeline.shared = pipeline
        
        if let dataCache = ImagePipeline.shared.configuration.dataCache as? DataCache
        {
            debugLog("[AppDelegate] Current image cache size: \(dataCache.totalSize.formatted(.byteCount(style: .file)))")
        }
    }
    
    func open(_ url: URL) -> Bool
    {
        if url.isFileURL
        {
            // Build 48: file cua tab Ky .p12 (.p12/.mobileprovision/
            // .deb/.dylib/.tipa) vao thang thu vien ky + chuyen tab.
            // .ipa giu nguyen duong nhap app cua Sideload nhu cu.
            let ext = url.pathExtension.lowercased()
            if ["p12", "pfx", "mobileprovision", "deb", "dylib", "tipa"].contains(ext)
            {
                Task { @MainActor in
                    SignAppState.shared.handleOpen(url)
                    MainTabSelection.shared.tab = .sign
                }
                return true
            }
            guard ext == "ipa" else { return false }

            // Copy the shared .ipa out of its security-scoped location into a
            // temporary directory we own, so it stays readable while signing.
            let didStartAccessing = url.startAccessingSecurityScopedResource()
            defer {
                if didStartAccessing { url.stopAccessingSecurityScopedResource() }
            }

            let temporaryDirectory = FileManager.default.uniqueTemporaryURL()
            do {
                try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true, attributes: nil)
            } catch {
                debugLog("[AppDelegate] Failed to create temp directory for imported IPA: \(error)")
                return false
            }

            let ipaURL = temporaryDirectory.appendingPathComponent(url.lastPathComponent)

            do {
                try FileManager.default.copyItem(at: url, to: ipaURL)
            } catch {
                debugLog("[AppDelegate] Failed to copy imported IPA: \(error)")
                return false
            }

            if UIApplication.shared.applicationState == .active {
                NotificationCenter.default.post(name: AppDelegate.importAppDeepLinkNotification, object: nil, userInfo: [AppDelegate.importAppDeepLinkURLKey: ipaURL])
            } else {
                // Defer until the app is active (cold launch) — see applicationDidBecomeActive.
                self.pendingImportIPAURL = ipaURL
            }

            return true
        }
        else
        {
            return URLHandler.shared.handle(url)
        }
    }
}

extension AppDelegate
{
    private func prepareForBackgroundFetch()
    {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { (success, error) in
            // no-op
        }
        
        #if DEBUG && targetEnvironment(simulator)
        UIApplication.shared.registerForRemoteNotifications()
        #endif
    }
    
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data)
    {
        let tokenParts = deviceToken.map { data -> String in
            return String(format: "%02.2hhx", data)
        }
        
        let token = tokenParts.joined()
        #if DEBUG
        debugLog("[AppDelegate] Apple Push Notification(APN) Token: \(token)")
        #endif
    }
    
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable : Any], fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void)
    {
        self.application(application, performFetchWithCompletionHandler: completionHandler)
    }
    
    func application(_ application: UIApplication, performFetchWithCompletionHandler backgroundFetchCompletionHandler: @escaping (UIBackgroundFetchResult) -> Void)
    {
        // NVD 1.2 build 22: background fetch chi cap nhat badge, khong
        // gia han app nen khong can keepalive.
        BackgroundTaskManager.shared.performExtendedBackgroundTask { (taskResult, taskCompletionHandler) in
            if let error = taskResult.error
            {
                debugLog("Error starting extended background task. Aborting. \(error)")
                backgroundFetchCompletionHandler(.failed)
                taskCompletionHandler()
                return
            }
            
            Task.detached(priority: .userInitiated) {
                do
                {
                    try await DatabaseManager.shared.start()
                    self.performBackgroundFetch { (backgroundFetchResult) in
                        backgroundFetchCompletionHandler(backgroundFetchResult)
                    } refreshAppsCompletionHandler: { (refreshAppsResult) in
                        taskCompletionHandler()
                    }
                }
                catch
                {
                    backgroundFetchCompletionHandler(.failed)
                    taskCompletionHandler()
                }
            }
        }
    }
    
    func performBackgroundFetch(backgroundFetchCompletionHandler: @escaping (UIBackgroundFetchResult) -> Void,
                                refreshAppsCompletionHandler: @escaping (Result<[String: Result<InstalledApp, Error>], Error>) -> Void)
    {
        // NVD Sideload 1.2 build 1: khong con nguon — chi tinh badge
        // tu app da cai (local: so app co hasUpdate), khong goi mang.
        // Khong co nguon thi khong bao gio co ban cap nhat tu catalog.
        let badgeContext = DatabaseManager.shared.persistentContainer.newBackgroundContext()
        let updatesCount = (try? badgeContext.fetch(InstalledApp.supportedUpdatesFetchRequest()))?.count ?? 0
        DispatchQueue.main.async {
            UIApplication.shared.applicationIconBadgeNumber = updatesCount
        }
        backgroundFetchCompletionHandler(updatesCount > 0 ? .newData : .noData)
        
        // NVD fix: bo gia han nen — background fetch chi cap nhat badge
        // o tren, khong gia han app nua (gia han tay + Phim tat giu nguyen).
        refreshAppsCompletionHandler(.success([:]))
    }
}


private extension AppDelegate {
    func setupCrashHandler() {
        NSSetUncaughtExceptionHandler { exception in
            // Clear handler immediately so execution can never recurse under any circumstance
            NSSetUncaughtExceptionHandler(nil)
            
            let stackTrace = exception.callStackSymbols.joined(separator: "\n")
            let message = """
            \n===================================================
            |           UNCAUGHT NSEXCEPTION CRASH            |
            ===================================================
              • Name: \(exception.name.rawValue)
              • Reason: \(exception.reason ?? "Unknown")
            
            Call Stack:
            \(stackTrace)
            ===================================================\n
            """
            
            debugLog(message)
            
            // NVD: luu ly do vang vao Documents de lay bang ung dung Tep (file .ips khong co ly do).
            if let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
                try? message.write(to: docs.appendingPathComponent("last-exception.txt"), atomically: true, encoding: .utf8)
            }
            
            // Write directly to stderr to bypass Swift formatting/logger abstractions
            fputs(message, stderr)
            fflush(stderr)
            
            // Also write to NSLog (Apple System Log)
            NSLog("%@", message)
        }
        
        let fatalSignals = [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGTRAP]
        for sig in fatalSignals {
            signal(sig) { signalNumber in
                signal(signalNumber, SIG_DFL)
                
                let signalName: String
                switch signalNumber {
                case SIGABRT: signalName = "SIGABRT (Abort/Assertion Failure)"
                case SIGSEGV: signalName = "SIGSEGV (Segmentation Fault)"
                case SIGBUS: signalName = "SIGBUS (Bus Error)"
                case SIGILL: signalName = "SIGILL (Illegal Instruction)"
                case SIGFPE: signalName = "SIGFPE (Floating Point Exception)"
                case SIGTRAP: signalName = "SIGTRAP (Trace Trap)"
                default: signalName = "Signal \(signalNumber)"
                }
                
                let stackTrace = Thread.callStackSymbols.joined(separator: "\n")
                let message = """
                \n===================================================
                |             UNCAUGHT FATAL SIGNAL               |
                ===================================================
                  • Signal: \(signalName)
                
                Call Stack:
                \(stackTrace)
                ===================================================\n
                """
                
                debugLog(message)
                fputs(message, stderr)
                fflush(stderr)
                NSLog("%@", message)
                
                raise(signalNumber)
            }
        }
    }
    
    static func reconcileSelfReinstallationIfNeeded() {
        guard let appGroup = Bundle.main.altstoreAppGroup,
              let containerURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else {
            debugLog("[AppDelegate] reconcileSelfReinstallation: Failed to get App Group container.")
            return
        }
        
        let jsonURL = containerURL.appendingPathComponent("StagedSelfReinstall.json")
        guard FileManager.default.fileExists(atPath: jsonURL.path) else {
            debugLog("[AppDelegate] reconcileSelfReinstallation: No staged self-reinstall metadata file found at \(jsonURL.path).")
            return
        }
        
        defer {
            try? FileManager.default.removeItem(at: jsonURL)
        }
        
        guard let jsonData = try? Data(contentsOf: jsonURL),
              let stagedData = (try? JSONSerialization.jsonObject(with: jsonData, options: [])) as? [String: Any] else {
            debugLog("[AppDelegate] reconcileSelfReinstallation: Failed to read StagedSelfReinstall.json.")
            return
        }
        
        let lastBundlePath = stagedData["lastBundlePath"] as? String
        let currBundlePath = Bundle.main.bundlePath
        debugLog("[AppDelegate] reconcileSelfReinstallation: Current BundlePath: '\(currBundlePath)', Last BundlePath: '\(lastBundlePath ?? "nil")'")
        
        if let lastBundlePath, currBundlePath != lastBundlePath {
            debugLog("[AppDelegate] reconcileSelfReinstallation: App reinstallation confirmed (BundlePath changed)! Applying staged updates to NVD Sideload app in database.")
            let context = DatabaseManager.shared.persistentContainer.newBackgroundContext()
            context.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
            
            var didSave = false
            context.performAndWait {
                do {
                    if let _ = InstalledApp.deserialize(from: jsonData, format: .json, context: context) {
                        if context.hasChanges {
                            try context.save()
                            didSave = true
                            debugLog("[AppDelegate] reconcileSelfReinstallation: Database successfully updated and saved.")
                        }
                    } else {
                        debugLog("[AppDelegate] reconcileSelfReinstallation: Failed to restore InstalledApp from staged JSON data.")
                    }
                } catch {
                    debugLog("[AppDelegate] reconcileSelfReinstallation: CoreData error during save: \(error)")
                }
            }
            
            if didSave {
                Task {
                    await WidgetDataManager.publishCurrentInstalledApps(in: context)
                }
            }
        } else {
            debugLog("[AppDelegate] reconcileSelfReinstallation: BundlePath matched pre-installation path. Reinstallation was not completed or failed.")
        }
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
