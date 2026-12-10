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

extension Notification.Name
{
    /// NVD Sideload 1.0 build 9: tab Quan ly yeu cau mo man Cai dat
    /// (day SettingsViewController len stack cua tab Quan ly).
    static let nvdManageShowSettings = Notification.Name("NVDManageShowSettings")
}

extension TabBarController
{
    private enum Tab: Int, CaseIterable
    {
        case myApps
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
        
        // NVD Sideload 1.0 build 9: tab "Ung dung cua toi" lam trang chu.
        self.viewControllers = [myAppsNavigationController, manageNavigationController]
        self.selectedIndex = Tab.myApps.rawValue
    }
    
    override func viewDidAppear(_ animated: Bool)
    {
        super.viewDidAppear(animated)
        debugLog("[TabBarController] viewDidAppear() — TabBarController is now visible")
        
        _viewDidAppear = true
        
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
}
