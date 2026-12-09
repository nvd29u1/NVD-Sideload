//
//  RefreshAllAppsIntent.swift
//  AltStore
//
//  Created by Riley Testut on 8/18/23.
//  Copyright © 2023 Riley Testut. All rights reserved.
//

import AppIntents

// Shouldn't conform types we don't own to protocols we don't own, so make custom
// NSError subclass that conforms to CustomLocalizedStringResourceConvertible instead.
//
// Would prefer to just conform ALTLocalizedError to CustomLocalizedStringResourceConvertible,
// but that can't be done without raising minimum version for ALTLocalizedError to iOS 16 :/
@available(iOS 16, tvOS 16, *)
class IntentError: NSError, CustomLocalizedStringResourceConvertible, @unchecked Sendable
{
    var localizedStringResource: LocalizedStringResource {
        return "\(self.localizedDescription)"
    }
    
    init(_ error: some Error)
    {
        let serializedError = (error as NSError).sanitizedForSerialization()
        super.init(domain: serializedError.domain, code: serializedError.code, userInfo: serializedError.userInfo)
    }
    
    required init?(coder: NSCoder)
    {
        super.init(coder: coder)
    }
}

@available(iOS 17.0, tvOS 17.0, *)
struct InstallIPAIntent: AppIntent, ProgressReportingIntent
{
    static var title: LocalizedStringResource = "Install IPA"
    static var description = IntentDescription("Installs an IPA file with NVD Sideload.")
    static var openAppWhenRun = false

    @Parameter(title: "IPA File")
    var ipaFile: IntentFile

    static var parameterSummary: some ParameterSummary {
        Summary("Install \(\.$ipaFile)")
    }

    init()
    {
        self.progress.completedUnitCount = 0
        self.progress.totalUnitCount = 1
    }

    func perform() async throws -> some IntentResult
    {
        do
        {
            try await DatabaseManager.shared.start()

            let temporaryDirectory = FileManager.default.uniqueTemporaryURL()
            defer { try? FileManager.default.removeItem(at: temporaryDirectory) }

            try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)

            let ipaURL = temporaryDirectory.appendingPathComponent("App.ipa")
            try self.ipaFile.data.write(to: ipaURL)

            let intentProgress = self.progress
            _ = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<InstalledApp, Error>) in
                let group = AppManager.shared.install(.url(ipaURL)) { result in
                    continuation.resume(with: result)
                }
                intentProgress.addChild(group.progress, withPendingUnitCount: 1)
            }

            return .result()
        }
        catch
        {
            let intentError = IntentError(error)
            throw intentError
        }
    }
}


@available(iOS 17.0, tvOS 17.0, *)
extension RefreshAllAppsIntent
{
    private actor OperationActor
    {
        private(set) var operation: BackgroundRefreshAppsOperation?
        
        func set(_ operation: BackgroundRefreshAppsOperation?)
        {
            self.operation = operation
        }
    }
}

@available(iOS 17.0, tvOS 17.0, *)
struct RefreshAllAppsIntent: AppIntent, CustomIntentMigratedAppIntent, PredictableIntent, ProgressReportingIntent, ForegroundContinuableIntent
{
    static let intentClassName = "RefreshAllIntent"
    
    // NVD Sideload 1.0 build 5: ten + mo ta tieng Viet (app tieng Viet toan bo).
    static var title: LocalizedStringResource = "Gia hạn ngay"
    static var description = IntentDescription("Gia hạn các app đã sideload để không hết hạn.")
    
    static var parameterSummary: some ParameterSummary {
        Summary("Gia hạn ngay")
    }
    
    static var predictionConfiguration: some IntentPredictionConfiguration {
        IntentPrediction {
            DisplayRepresentation(
                title: "Gia hạn ngay",
                subtitle: ""
            )
        }
    }
    
    let presentsNotifications: Bool
    
    private let operationActor = OperationActor()
    
    init(presentsNotifications: Bool)
    {
        self.presentsNotifications = presentsNotifications
        
        self.progress.completedUnitCount = 0
        self.progress.totalUnitCount = 1
    }
    
    init()
    {
        self.init(presentsNotifications: false)
    }
    
    func perform() async throws -> some IntentResult & ProvidesDialog
    {
        // NVD 1.2 build 9: bao "mo app de gia han NVD" khi intent khong
        // tu gia han duoc NVD (xem refreshAllApps) hoac khi khong xin
        // tiep tuc o foreground duoc sau timeout.
        var needsAppOpen = false
        
        do
        {
            // Request foreground execution at ~27 seconds to gracefully handle timeout.
            let deadline: ContinuousClock.Instant = .now + .seconds(27)
            
            let selfOnly = try await withThrowingTaskGroup(of: Bool.self) { taskGroup in
                taskGroup.addTask {
                    try await self.refreshAllApps()
                }
                
                taskGroup.addTask {
                    try await Task.sleep(until: deadline)
                    throw OperationError.timedOut
                }
                
                do
                {
                    for try await refreshedSelfOnly in taskGroup.prefix(1)
                    {
                        // We only care about the first child task to complete.
                        taskGroup.cancelAll()
                        return refreshedSelfOnly
                    }
                }
                catch OperationError.timedOut
                {
                    // We took too long to finish and return the final result,
                    // so we'll now present a normal notification when finished.
                    let operation = await self.operationActor.operation
                    operation?.presentsFinishedNotification = true
                    
                    do
                    {
                        try await self.requestToContinueInForeground()
                    }
                    catch
                    {
                        // NVD 1.2 build 9: xin tiep tuc o foreground cung
                        // bi huy (vd app dang tu cai lai chinh no nen khong
                        // foreground duoc) — dung nem CancellationError ra
                        // Shortcuts nua; bao nguoi dung mo app de hoan tat.
                        needsAppOpen = true
                        debugLog("[RefreshAllAppsIntent] Could not continue in foreground: \(error)")
                    }
                    
                    return false
                }
                
                return false
            }
            
            if selfOnly || needsAppOpen
            {
                return .result(dialog: "Đã gia hạn xong các app khác — mở app để gia hạn NVD Sideload.")
            }
            
            return .result(dialog: "Đã gia hạn xong tất cả app.")
        }
        catch
        {
            let intentError = IntentError(error)
            throw intentError
        }
    }
}

@available(iOS 17.0, tvOS 17.0, *)
private extension RefreshAllAppsIntent
{
    // NVD 1.2 build 9: tra ve true khi danh sach gia han chi con minh
    // NVD Sideload (da loc no ra — xem duoi), de perform() bao nguoi
    // dung mo app gia han NVD thay vi gia han no qua intent.
    func refreshAllApps() async throws -> Bool
    {
        try await DatabaseManager.shared.start()
        
        // NVD Sideload 1.0 build 5: neu tu dong hoa vua bat VPN (co <5 phut),
        // cho tunnel len toi da 15 giay truoc khi gia han — backgroundRefresh
        // chi kiem tra readiness 1 lan, khong cho, nen gia han ngay sau khi
        // bat VPN se bao "khong toi duoc thiet bi".
        if Date().timeIntervalSince1970 - UserDefaults.standard.nvdVPNEnabledByShortcutAt < 300 {
            for _ in 0..<15 {
                if case .success(true) = await isMinimuxerReady() { break }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
        
        let context = DatabaseManager.shared.persistentContainer.newBackgroundContext()
        let installedApps = await context.perform { InstalledApp.fetchAppsForRefreshingAll(in: context) }
        
        // NVD 1.2 build 9: LOC NVD RA KHOI DANH SACH CUA INTENT.
        // fetchAppsForRefreshingAll xep NVD cuoi cung vi gia han no se
        // khien app tu suspend de cai lai chinh no — tien trinh dang chay
        // intent chet giua chung, het deadline 27 giay thi nem
        // CancellationError (loi anh gap 21:50 9/12). Trong app thi
        // refresh() loc CancellationError nen khong hien loi. Intent chi
        // gia han cac app khac; NVD de nguoi dung mo app gia han tay.
        let appsToRefresh = installedApps.filter { $0.bundleIdentifier != StoreApp.altstoreAppID }
        let selfOnly = appsToRefresh.isEmpty && installedApps.contains { $0.bundleIdentifier == StoreApp.altstoreAppID }
        if selfOnly
        {
            return true
        }
        
        try await withCheckedThrowingContinuation { continuation in
            // NVD 1.2 build 9: backgroundRefresh() nem loi (vd khong tao
            // duoc operation) thi phai resume continuation voi loi do —
            // try? + guard return tro nhu truoc lam continuation treo
            // vinh vien, het deadline 27 giay cung ve CancellationError.
            let operation: BackgroundRefreshAppsOperation
            do
            {
                operation = try AppManager.shared.backgroundRefresh(appsToRefresh, presentsNotifications: self.presentsNotifications) { (result) in
                do
                {
                    let results = try result.get()
                    
                    for (_, result) in results
                    {
                        guard case let .failure(error) = result else { continue }
                        throw error
                    }
                    
                    continuation.resume()
                }
                catch OperationError.noInstalledApps
                {
                    continuation.resume()
                }
                catch
                {
                    continuation.resume(throwing: error)
                }

                // NVD Sideload 1.0 build 5: gia han xong — tat VPN neu
                // chinh tu dong hoa 23:00 da bat no (co gang het suc tu
                // background; buoc "Tat VPN" trong tu dong hoa moi la
                // cho tat chac chan). Chay moi duong (thanh cong/that bai).
                Task { await RefreshVPNController.shared.endVPNIfEnabledByShortcut(afterShortcutRefresh: true) }
                }
            }
            catch
            {
                continuation.resume(throwing: error)
                return
            }
            
            operation.ignoresServerNotFoundError = false
            
            self.progress.addChild(operation.progress, withPendingUnitCount: 1)
            
            Task {
                await self.operationActor.set(operation)
            }
        }
        
        return false
    }
}
