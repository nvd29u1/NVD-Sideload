//
//  NVDGopBootstrap.swift
//  NVD Sideload build 48: khoi tao phan ma cay tu NVDAppleIDDownload
//  (tab Ky .p12 + Tai IPA). Thay vai tro main.swift cua app goc:
//  global logger/version/documentsDirectory... ma ma cay dung, cong
//  buoc khoi dong mot lan (logging, Digger, may cai OTA, theo doi
//  luot tai nen). Khong dung chung phien dang nhap voi Sideload:
//  tai khoan store luu Keychain rieng (service com.NVD.appleiddownload.*)
//  de tranh da phien kieu -29004; chi dung chung thong tin tai khoan
//  (dien san email/mat khau tu Keychain Sideload o man them tai khoan).
//

#if os(iOS)
    import ApplePackage
    import Combine
    import Digger
    import Foundation
    import Logging
    import UIKit

    let logger = {
        var logger = Logger(label: "com.NVD.sideload.gop")
        logger.logLevel = .debug
        return logger
    }()

    let version = [
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String,
    ]
    .compactMap { $0 ?? "?" }
    .joined(separator: " ")

    /// Dau tren khoang iOS ho tro hien thi o muc Gioi thieu (Cai dat
    /// cua tab Tai IPA), giu nguyen moc cua NVDAppleIDDownload.
    let maxSupportedIOSVersion = "27.2"
    let testedIOSVersion = "27.0"
    let minSupportedIOSVersion =
        Bundle.main.infoDictionary?["MinimumOSVersion"] as? String ?? "18.0"

    let isCurrentIOSSupported: Bool = {
        func majorMinor(_ s: String) -> (Int, Int) {
            let parts = s.split(separator: ".").compactMap { Int($0) }
            return (parts.first ?? 0, parts.dropFirst().first ?? 0)
        }
        func atLeast(_ a: (Int, Int), _ b: (Int, Int)) -> Bool {
            a.0 > b.0 || (a.0 == b.0 && a.1 >= b.1)
        }
        func atMost(_ a: (Int, Int), _ b: (Int, Int)) -> Bool {
            a.0 < b.0 || (a.0 == b.0 && a.1 <= b.1)
        }
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let current = (v.majorVersion, v.minorVersion)
        return atLeast(current, majorMinor(minSupportedIOSVersion))
            && atMost(current, majorMinor(maxSupportedIOSVersion))
    }()

    let bundleIdentifier = Bundle.main.bundleIdentifier ?? "com.NVD.sideload"

    let documentsDirectory = FileManager.default
        .urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("NVDAppleIDDownload")
    let temporaryDirectory = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent(bundleIdentifier)

    enum NVDGopBootstrap {
        private static var started = false
        private static var downloadCountCancellable: AnyCancellable?
        private static var backgroundTaskIdentifier: UIBackgroundTaskIdentifier = .invalid

        /// Goi mot lan tu AppDelegate luc mo app. LoggingSystem.bootstrap
        /// chi duoc goi mot lan trong tien trinh.
        @MainActor
        static func start() {
            guard !started else { return }
            started = true

            LoggingSystem.bootstrap { label in
                LogManagerHandler(label: label)
            }
            // Log request/response cua ApplePackage (chi URL + ten header,
            // khong gia tri header/mat khau/token) nhu app goc.
            APLogger.verbose = true
            APLogger.logger = Logger(label: "com.NVD.sideload.gop.applepackage")

            try? FileManager.default.createDirectory(at: documentsDirectory, withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)

            DiggerManager.shared.maxConcurrentTasksCount = 3
            DiggerManager.shared.startDownloadImmediately = true

            Task.detached {
                _ = try await Installer(certificateAtPath: Installer.ca.path)
            }

            applyDownloadCount()
            downloadCountCancellable = Downloads.this.objectWillChange
                .sink { _ in
                    Task { @MainActor in applyDownloadCount() }
                }

            logger.info("NVDGop \(bundleIdentifier) \(version) started")
        }

        @MainActor
        private static func applyDownloadCount() {
            let count = Downloads.this.runningTaskCount
            UIApplication.shared.isIdleTimerDisabled = count > 0
            BackgroundAudioPlayer.shared.setActive(count > 0)
        }

        @MainActor
        static func applicationWillResignActive() {
            guard Downloads.this.runningTaskCount > 0 else { return }
            backgroundTaskIdentifier = UIApplication.shared.beginBackgroundTask(withName: "Downloads") {
                UIApplication.shared.endBackgroundTask(backgroundTaskIdentifier)
                backgroundTaskIdentifier = .invalid
            }
        }

        static func applicationWillEnterForeground() {
            guard backgroundTaskIdentifier != .invalid else { return }
            UIApplication.shared.endBackgroundTask(backgroundTaskIdentifier)
            backgroundTaskIdentifier = .invalid
        }

        static func handleEventsForBackgroundURLSession(
            identifier: String,
            completionHandler: @escaping () -> Void
        ) {
            BackgroundDownloadService.shared.handleEventsForBackgroundURLSession(
                identifier: identifier,
                completionHandler: completionHandler
            )
        }
    }
#endif
