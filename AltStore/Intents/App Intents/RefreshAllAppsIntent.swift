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

// NVD 1.2 build 24: AudioPlaybackIntent cho phep bat keepalive (audio
// im lang) ngay ca khi Phim tat chay luc app dang o nen/chua mo — build
// 22/23 khong bat duoc nen bi suspend giua luc cai (IXErrorDomain Code=2).
struct RefreshAllAppsIntent: AppIntent, CustomIntentMigratedAppIntent, PredictableIntent, ProgressReportingIntent, ForegroundContinuableIntent, AudioPlaybackIntent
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
        do
        {
            // Request foreground execution at ~27 seconds to gracefully handle timeout.
            let deadline: ContinuousClock.Instant = .now + .seconds(27)
            var timedOut = false
            
            try await withThrowingTaskGroup(of: Void.self) { taskGroup in
                taskGroup.addTask {
                    try await self.refreshAllApps()
                }
                
                taskGroup.addTask {
                    try await Task.sleep(until: deadline)
                    throw OperationError.timedOut
                }
                
                do
                {
                    for try await _ in taskGroup.prefix(1)
                    {
                        // We only care about the first child task to complete.
                        taskGroup.cancelAll()
                        break
                    }
                }
                catch OperationError.timedOut
                {
                    // We took too long to finish and return the final result,
                    // so we'll now present a normal notification when finished.
                    let operation = await self.operationActor.operation
                    operation?.presentsFinishedNotification = true
                    
                    // NVD 1.2 build 9 (huong B — khop SideStore goc): xin
                    // tiep tuc o foreground la nhanh fallback khi timeout;
                    // neu no nem CancellationError (vd app dang giua chung
                    // tu cai lai chinh no) thi dung nem tiep ra Shortcuts
                    // — tra dialog bao gia han dang tiep tuc, thong bao
                    // se hien ket qua that.
                    do {
                        try await self.requestToContinueInForeground()
                    } catch {
                        debugLog("[RefreshAllAppsIntent] Could not continue in foreground: \(error)")
                    }
                    timedOut = true
                }
            }
            
            if timedOut {
                return .result(dialog: "Gia hạn đang tiếp tục ở nền. Mở NVD Sideload để xem kết quả.")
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

private extension RefreshAllAppsIntent
{
    func refreshAllApps() async throws
    {
        try await DatabaseManager.shared.start()
        
        // NVD Sideload 1.2 build 9 (huong B — khop SideStore goc): neu
        // tu dong hoa vua bat VPN (co <5 phut), cho tunnel len toi da
        // 5 giay truoc khi gia han — intent chi co 27 giay, vong cho
        // 15 giay cu dot het ngan sach (moi luot isMinimuxerReady()
        // con tu do peer Wi-Fi). Tunnel thuong len trong 1-3 giay.
        // NVD 1.2 build 11: cung cho khi phim tat tu bat LocalDevVPN
        // bang hanh dong "Dat VPN" (khong qua NVD nen khong co dau thoi
        // gian) — chi can thay utun 10.7.x dang bat.
        let vpnEnabledByShortcut = Date().timeIntervalSince1970 - UserDefaults.standard.nvdVPNEnabledByShortcutAt < 300
        if vpnEnabledByShortcut || isLocalDevVPNTunnelUp() {
            await waitForMinimuxerTunnelReady(attempts: 5)
        }
        
        // NVD Sideload 1.2 build 9 (huong B): kiem tra readiness 1 lan
        // truoc khi vao pipeline — neu khong co tunnel ma cung khong
        // toi duoc may qua Wi-Fi thi bao noVPN ngay, dung de pipeline
        // do peer Wi-Fi nhieu vong roi het 27 giay. Loi khac (thiet bi
        // khong toi duoc) de pipeline xu ly fallback nhu cu.
        if case .failure(let readyError) = await isMinimuxerReady(),
           case .noVPN(_) = readyError {
            throw readyError.asOperationError
        }
        
        let context = DatabaseManager.shared.persistentContainer.newBackgroundContext()
        let installedApps = await context.perform { InstalledApp.fetchAppsForRefreshingAll(in: context) }
        
        try await withCheckedThrowingContinuation { continuation in
            // NVD 1.2 build 9 (huong B): backgroundRefresh() chi nem khi
            // khoi tao operation that bai — luc do khong co completion
            // nao chay, nen resume continuation voi loi that ngay tai
            // day. Truoc day dung try? + guard return tro lam ro
            // continuation, treo den het 27 giay roi moi bao loi.
            let operation: BackgroundRefreshAppsOperation
            do {
                operation = try AppManager.shared.backgroundRefresh(installedApps, presentsNotifications: self.presentsNotifications) { (result) in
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
            } catch {
                continuation.resume(throwing: error)
                return
            }
            
            operation.ignoresServerNotFoundError = false
            
            self.progress.addChild(operation.progress, withPendingUnitCount: 1)
            
            Task {
                await self.operationActor.set(operation)
            }
        }
    }
}
