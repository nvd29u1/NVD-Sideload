//
//  LCContainerRootView.swift
//  LiveContainerSwiftUI
//
//  NVD Sideload build 35: diem vao cong khai cho tab Container cua NVD.
//  Quet app khach (logic goc o LiveContainerSwiftUIApp.init) roi hien
//  LCAppListView voi SharedModel/DataManager dung chung.
//

import SwiftUI

enum LCAppScanner {
    private static var didScan = false

    static func scanIfNeeded() {
        guard !didScan else { return }
        didScan = true

        // Cac buoc khoi tao goc o LCAppDelegate (khong chay trong NVD vi
        // delegate chinh la cua NVD).
        UserDefaults.standard.removeObject(forKey: "LCNeedToAcquireJIT")
        NotificationCenter.default.addObserver(
            forName: UIApplication.willTerminateNotification,
            object: nil, queue: .main
        ) { _ in
            if DataManager.shared.model.isJITModalOpen
                && !UserDefaults.standard.bool(forKey: "LCKeepSelectedWhenQuit") {
                UserDefaults.standard.removeObject(forKey: "selected")
                UserDefaults.standard.removeObject(forKey: "selectedContainer")
            }
        }
        if let lastIOSBuildVersion = LCUtils.appGroupUserDefault.string(forKey: "LCLastIOSBuildVersion"),
           let currentVersion = UIDevice.current.buildVersion,
           lastIOSBuildVersion == currentVersion {
        } else {
            LCUtils.appGroupUserDefault.removeObject(forKey: "symbolOffsetCache")
            LCUtils.appGroupUserDefault.setValue(UIDevice.current.buildVersion, forKey: "LCLastIOSBuildVersion")
        }

        let fm = FileManager()
        var tempAppDataFolderNames: [String] = []
        var tempTweakFolderNames: [String] = []
        var tempApps: [LCAppModel] = []
        var tempArm32EmuApps: [LCAppModel] = []
        var tempHiddenApps: [LCAppModel] = []
        var tempURLSchemes: Set<String>? = DataManager.shared.model.multiLCStatus != 2 ? Set() : nil

        do {
            try fm.createDirectory(at: LCPath.bundlePath, withIntermediateDirectories: true)
            let appDirs = try fm.contentsOfDirectory(atPath: LCPath.bundlePath.path)
            for appDir in appDirs {
                if !appDir.hasSuffix(".app") { continue }
                let newApp = LCAppInfo(bundlePath: "\(LCPath.bundlePath.path)/\(appDir)")!
                newApp.relativeBundlePath = appDir
                newApp.isShared = false
                let model = LCAppModel(appInfo: newApp)
                if newApp.isHidden {
                    tempHiddenApps.append(model)
                } else {
                    tempApps.append(model)
                    tempURLSchemes?.formUnion(newApp.urlSchemes() as! [String])
                }
                if newApp.is32bitEmulator {
                    tempArm32EmuApps.append(model)
                }
            }
            if LCPath.lcGroupDocPath != LCPath.docPath {
                try fm.createDirectory(at: LCPath.lcGroupBundlePath, withIntermediateDirectories: true)
                let appDirsShared = try fm.contentsOfDirectory(atPath: LCPath.lcGroupBundlePath.path)
                for appDir in appDirsShared {
                    if !appDir.hasSuffix(".app") { continue }
                    let newApp = LCAppInfo(bundlePath: "\(LCPath.lcGroupBundlePath.path)/\(appDir)")!
                    newApp.relativeBundlePath = appDir
                    newApp.isShared = true
                    let model = LCAppModel(appInfo: newApp)
                    if newApp.isHidden {
                        tempHiddenApps.append(model)
                    } else {
                        tempApps.append(model)
                        tempURLSchemes?.formUnion(newApp.urlSchemes() as! [String])
                    }
                    if newApp.is32bitEmulator {
                        tempArm32EmuApps.append(model)
                    }
                }
            }
            try fm.createDirectory(at: LCPath.dataPath, withIntermediateDirectories: true)
            let dataDirs = try fm.contentsOfDirectory(atPath: LCPath.dataPath.path)
            for dataDir in dataDirs {
                let dataDirUrl = LCPath.dataPath.appendingPathComponent(dataDir)
                if !dataDirUrl.hasDirectoryPath { continue }
                tempAppDataFolderNames.append(dataDir)
            }
            try fm.createDirectory(at: LCPath.tweakPath, withIntermediateDirectories: true)
            let tweakDirs = try fm.contentsOfDirectory(atPath: LCPath.tweakPath.path)
            for tweakDir in tweakDirs {
                let tweakDirUrl = LCPath.tweakPath.appendingPathComponent(tweakDir)
                if !tweakDirUrl.hasDirectoryPath { continue }
                let folderName = tweakDir.hasSuffix(".disabled") ? String(tweakDir.dropLast(".disabled".count)) : tweakDir
                tempTweakFolderNames.append(folderName)
            }
        } catch {
            NSLog("[LC] error:\(error)")
        }

        DataManager.shared.model.apps = tempApps
        DataManager.shared.model.arm32EmuApps = tempArm32EmuApps
        DataManager.shared.model.hiddenApps = tempHiddenApps
        DataManager.shared.model.appDataFolderNames = tempAppDataFolderNames
        DataManager.shared.model.tweakFolderNames = tempTweakFolderNames
        if let tempURLSchemes {
            UserDefaults.lcShared().set(Array(tempURLSchemes), forKey: "LCGuestURLSchemes")
        }
    }
}

/// Man hinh tab Container cua NVD Sideload: danh sach app khach,
/// kem nut cai dat LiveContainer (chung chi JITLess, du lieu...).
public struct LCContainerRootView: View {
    @StateObject private var downloadHelper = DownloadHelper()

    public init() {
        LCAppScanner.scanIfNeeded()
    }

    public var body: some View {
        LCAppListView()
            .environmentObject(DataManager.shared.model)
            .environmentObject(LCAppSortManager.shared)
            .environmentObject(downloadHelper)
            .downloadAlert(helper: downloadHelper)
    }

    /// Nhan deep link container (livecontainer://... hoac nvdsideload://livecontainer-launch...)
    /// tu SceneDelegate cua NVD, chuyen vao SharedModel de LCAppListView xu ly.
    public static func handleDeepLink(_ url: URL) {
        LCAppScanner.scanIfNeeded()
        DataManager.shared.model.selectedTab = .apps
        DataManager.shared.model.deepLink = url
    }
}
