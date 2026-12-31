//
//  TabBarController.swift
//  AltStore
//
//  Created by Riley Testut on 9/19/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

//  NVD Sideload 1.0 build 9: chi con 2 tab — App da cai (trang chu,
//  mo app len la thay) + Quan ly (gop ca Cai dat vao: mo qua hang
//  "Tai khoan & Cai dat" trong tab Quan ly, day man SettingsViewController
//  cu len stack cua tab Quan ly — khong viet lai man Cai dat).
//  Tab News / Sources / Trang chu (Browse) da XOA HAN khoi storyboard
//  va khoi repo o 1.2 build 2 (file VC + scene + tab). Ham presentSources
//  (mo Sources dang modal) da xoa, cac toast loi nguon/cap nhat khong
//  con bam mo Sources, deep link nvdsideload://source cung khong con
//  xu ly (URLHandler tra ve false).
//  - Duong cai IPA qua share sheet / nut them app KHONG doi: deep link
//    importApp van duoc MyAppsViewController xu ly (importApp(_:)).
//  - Tab Quan ly la SwiftUI ManagementView trong UINavigationController,
//    chi noi cong tac vao co che san co (useLocalVPN,
//    CellularRefreshManager).

@preconcurrency import UIKit
import SwiftUI
import LiveContainerSwiftUI

extension Notification.Name
{
    /// NVD Sideload 1.0 build 9: tab Quan ly yeu cau mo man Cai dat
    /// (day SettingsViewController len stack cua tab Quan ly).
    static let nvdManageShowSettings = Notification.Name("NVDManageShowSettings")

    /// NVD Sideload build 35: deep link container (livecontainer://...)
    /// yeu cau mo tab Container va chuyen URL vao LiveContainer.
    static let nvdContainerDeepLink = Notification.Name("NVDContainerDeepLink")
}

extension TabBarController
{
    // Thu tu tab chot 21:11 30/12/2026 (build 48): Ung dung,
    // Container, Ky .p12, Tai IPA, Quan ly.
    private enum Tab: Int, CaseIterable
    {
        case myApps
        case container
        case sign
        case download
        case manage
    }
}

final class TabBarController: UITabBarController
{
    private var initialSegue: (identifier: String, sender: Any?)?
    
    private var _viewDidAppear = false
    
    required init?(coder aDecoder: NSCoder)
    {
        super.init(coder: aDecoder)
        
        NotificationCenter.default.addObserver(self, selector: #selector(TabBarController.importApp(_:)), name: AppDelegate.importAppDeepLinkNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(TabBarController.openErrorLog(_:)), name: ToastView.openErrorLogNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(TabBarController.showSettings(_:)), name: .nvdManageShowSettings, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(TabBarController.openContainerDeepLink(_:)), name: .nvdContainerDeepLink, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(TabBarController.openGopTab(_:)), name: .nvdGopSelectTab, object: nil)
    }
    
    override func viewDidLoad() 
    {
        super.viewDidLoad()
        debugLog("[TabBarController] viewDidLoad()")
        
        // NVD Sideload 1.2 build 2: storyboard chi con 2 tab (My Apps,
        // Settings — tab News / Sources / Browse da xoa han khoi
        // storyboard). Chi giu lai My Apps; tab Quan ly la SwiftUI
        // ManagementView boc trong UINavigationController de day duoc
        // man Cai dat cu len cung stack.
        guard let allViewControllers = self.viewControllers, allViewControllers.count == 2,
              let myAppsNavigationController = allViewControllers[0] as? UINavigationController
        else {
            debugLog("[TabBarController] Unexpected storyboard tabs, keeping as-is")
            return
        }
        
        let manageViewController = UIHostingController(rootView: ManagementView())
        let manageNavigationController = UINavigationController(rootViewController: manageViewController)
        manageNavigationController.tabBarItem = UITabBarItem(
            title: NSLocalizedString("Manage", comment: ""),
            image: UIImage(systemName: "slider.horizontal.3"),
            tag: Tab.manage.rawValue
        )
        
        myAppsNavigationController.tabBarItem.title = NSLocalizedString("My Apps", comment: "")

        // NVD Sideload build 35: tab Container (LiveContainer) them cuoi,
        // khong doi index cua hai tab cu. Dong bo chung chi JITLess truoc
        // khi tab hien de app khach ky duoc ngay.
        Self.syncContainerCertificate()
        let containerViewController = UIHostingController(rootView: LCContainerRootView())
        containerViewController.view.tintColor = UIColor(red: 0.25, green: 0.85, blue: 0.45, alpha: 1)
        containerViewController.tabBarItem = UITabBarItem(
            title: "Container",
            image: UIImage(systemName: "shippingbox.fill"),
            tag: Tab.container.rawValue
        )

        // Build 48: tab Ky .p12 + Tai IPA cay tu NVDAppleIDDownload.
        let signViewController = UIHostingController(rootView: NVDSignTabRootView())
        signViewController.tabBarItem = UITabBarItem(
            title: "Ký .p12",
            image: UIImage(systemName: "signature"),
            tag: Tab.sign.rawValue
        )

        let downloadViewController = UIHostingController(rootView: NVDDownloadTabRootView())
        downloadViewController.tabBarItem = UITabBarItem(
            title: "Tải IPA",
            image: UIImage(systemName: "arrow.down.circle"),
            tag: Tab.download.rawValue
        )

        // NVD Sideload 1.0 build 9: tab "Ung dung cua toi" lam trang chu.
        // Thu tu build 48: Ung dung, Container, Ky .p12, Tai IPA, Quan ly.
        self.viewControllers = [myAppsNavigationController, containerViewController, signViewController, downloadViewController, manageNavigationController]
        self.selectedIndex = Tab.myApps.rawValue

        // Deep link container den luc app chua dung xong tab (mo nguoi).
        if let pending = UserDefaults.standard.string(forKey: "NVDContainerPendingDeepLink"),
           let url = URL(string: pending)
        {
            UserDefaults.standard.removeObject(forKey: "NVDContainerPendingDeepLink")
            DispatchQueue.main.async { [weak self] in
                self?.openContainerDeepLink(Notification(name: .nvdContainerDeepLink, object: url))
            }
        }
    }
    
    /// Dong bo chung chi ky hien co sang App Group cho LiveContainer
    /// dung che do JITLess (keys LCCertificateData/LCCertificatePassword).
    /// Khong ghi log gia tri chung chi/mat khau.
    static func syncContainerCertificate()
    {
        _ = try? CertificateManager.shared.loadActiveCertificate()
        guard let active = CertificateManager.shared.activeCertificate else { return }
        guard let suite = UserDefaults(suiteName: Bundle.main.altstoreAppGroup ?? "group.com.NVD.sideload") else { return }
        suite.set(active.p12Data, forKey: "LCCertificateData")
        suite.set(active.password ?? "", forKey: "LCCertificatePassword")
        suite.set(Date(), forKey: "LCCertificateUpdateDate")
        UserDefaults.standard.set(active.password ?? "", forKey: "LCCertificatePassword")
        debugLog("[TabBarController] Da dong bo chung chi JITLess cho Container")
    }

    override func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem)
    {
        if item.tag == Tab.container.rawValue
        {
            Self.syncContainerCertificate()
        }
    }

    override func viewDidAppear(_ animated: Bool)
    {
        super.viewDidAppear(animated)
        debugLog("[TabBarController] viewDidAppear() — TabBarController is now visible")
        
        _viewDidAppear = true
        
        // NVD: LiveContainerMain ghi loi mo app khach vao khoa "error" roi thoat.
        // LCTabView (noi hien loi cua LiveContainer) khong duoc dung o day nen phai tu hien.
        // Chi hien khi khong co segue/man hinh nao dang cho trinh bay, tranh xung dot;
        // neu dang ban thi giu khoa lai, lan viewDidAppear sau se hien.
        if self.initialSegue == nil, self.presentedViewController == nil,
           let error = UserDefaults.standard.string(forKey: "error")
        {
            UserDefaults.standard.removeObject(forKey: "error")
            let alert = UIAlertController(title: "Không mở được app trong Container", message: error, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Sao chép", style: .default) { _ in UIPasteboard.general.string = error })
            alert.addAction(UIAlertAction(title: "Đóng", style: .cancel))
            self.present(alert, animated: true)
        }
        
        if let (identifier, sender) = self.initialSegue
        {
            self.initialSegue = nil
            self.performSegue(withIdentifier: identifier, sender: sender)
        }
    }
    
    override func performSegue(withIdentifier identifier: String, sender: Any?)
    {
        guard _viewDidAppear else {
            self.initialSegue = (identifier, sender)
            return
        }
        
        super.performSegue(withIdentifier: identifier, sender: sender)
    }
    
    /// Day man Cai dat (SettingsViewController cu trong Settings.storyboard)
    /// len stack cua tab Quan ly. Tra ve instance vua day (hoac instance
    /// dang hien neu da day roi) de goi tiep. Moi lan day la instance moi
    /// — man Cai dat tu lam moi trang thai o viewWillAppear (update()).
    @discardableResult
    private func pushSettingsViewController() -> SettingsViewController?
    {
        guard let manageNavigationController = self.viewControllers?[Tab.manage.rawValue] as? UINavigationController else { return nil }
        if let existing = manageNavigationController.topViewController as? SettingsViewController { return existing }
        
        let storyboard = UIStoryboard(name: "Settings", bundle: nil)
        guard let settingsNavigationController = storyboard.instantiateInitialViewController() as? UINavigationController,
              let settingsViewController = settingsNavigationController.viewControllers.first as? SettingsViewController else {
            debugLog("[TabBarController] Could not instantiate SettingsViewController from Settings.storyboard")
            return nil
        }
        manageNavigationController.pushViewController(settingsViewController, animated: true)
        return settingsViewController
    }
}

private extension TabBarController
{
    @objc func importApp(_ notification: Notification)
    {
        self.selectedIndex = Tab.myApps.rawValue
    }

    @objc func openErrorLog(_ notification: Notification)
    {
        self.selectedIndex = Tab.manage.rawValue
        
        let wasAlreadyShowing = (self.viewControllers?[Tab.manage.rawValue] as? UINavigationController)?.topViewController is SettingsViewController
        guard let settingsViewController = self.pushSettingsViewController() else { return }
        
        // Neu man Cai dat vua moi day len, observer cua no chua kip nhan
        // thong bao vua roi (no dang ky observer o init, sau khi thong
        // bao da dang) — goi thang ham mo nhat ky sau khi day xong.
        // Neu no da hien san, observer cua chinh no xu ly, khong goi them.
        if !wasAlreadyShowing
        {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak settingsViewController] in
                settingsViewController?.openErrorLog(notification)
            }
        }
    }
    
    @objc func showSettings(_ notification: Notification)
    {
        self.selectedIndex = Tab.manage.rawValue
        _ = self.pushSettingsViewController()
    }

    /// Ma cay yeu cau chuyen tab (vd nut "Mo tab Ky IPA" trong
    /// PackageView cua tab Tai IPA).
    @objc func openGopTab(_ notification: Notification)
    {
        guard let tab = notification.object as? MainTab else { return }
        switch tab
        {
        case .sign:
            self.selectedIndex = Tab.sign.rawValue
        case .search, .downloads, .accounts, .purchased, .watchlist, .settings:
            self.selectedIndex = Tab.download.rawValue
        }
    }

    @objc func openContainerDeepLink(_ notification: Notification)
    {
        UserDefaults.standard.removeObject(forKey: "NVDContainerPendingDeepLink")
        Self.syncContainerCertificate()
        self.selectedIndex = Tab.container.rawValue
        if let url = notification.object as? URL
        {
            LCContainerRootView.handleDeepLink(url)
        }
    }
}
