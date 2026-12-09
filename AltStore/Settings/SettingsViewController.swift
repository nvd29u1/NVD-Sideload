//
//  SettingsViewController.swift
//  AltStore
//
//  Created by Riley Testut on 8/31/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

@preconcurrency import UIKit
import SwiftUI
#if !os(tvOS)
import MessageUI
#endif

import SemanticVersion
import SideSign
import UniformTypeIdentifiers

extension SettingsViewController
{
    private enum Section: Int, CaseIterable
    {
        case signIn
        case account
        case appRefresh
        case techyThings
        case advancedSettings
        case anisette    // NVD Sideload 1.0 build 4: hang Anisette don gian (Tu dong/Tuy chon)
        case diagnostics    // diagnostics section, will be enabled on release builds only on swipe down with 3 fingers 3 times
        // case macDirtyCow
    }
    
    private enum AppRefreshRow: Int, CaseIterable
    {
        // NVD Sideload 1.0 build 4: bo cong tac Siri gia han + cong tac
        // gioi han app (anh bao khong dung den). Chi con 2 hang that su
        // thuoc luong gia han: Gia han nen + Tat cho het han.
        // Mac dinh khi khong co hang: isAppLimitDisabled = false,
        // intent Siri khong duoc donate nua (xem MyAppsViewController).
        case backgroundRefresh
        case noIdleTimeout

        static var allCases: [AppRefreshRow] {
            [.backgroundRefresh, .noIdleTimeout]
        }
    }
    
    private enum TechyThingsRow: Int, CaseIterable
    {
        case healthCheck
        case errorLog
        case storageExplorer
        case clearCache
    }
    private enum AdvancedSettingsRow: Int, CaseIterable
    {
        case refreshAttempts        // row 0 - View Refresh Attempts
        case refreshSideJITServer   // row 1 - SideJITServer
        case pairingFileManagement  // row 2 - Pairing File Management
        case anisetteServers        // row 3 - Anisette Servers
        case connectionConfig       // row 4 - Connection Configuration
        case networkDiscovery       // row 5 - Network Discovery
        case developerServices      // row 6 - Developer Portal Services
        case profileManagement      // row 7 - Profile Management
        case certificateManagement  // row 8 - Certificate Management
        case backupAndRestore       // row 9 - Backup & Restore
        case userCustomizations     // row 10 - User Customizations

        // NVD Sideload 1.0 build 2: nhom lai theo phong cach Doom —
        // (1) Ket noi + chung chi, (2) Gia han + du lieu, (3) Ky thuat.
        // Thu tu row chi doi hien thi: moi cho resolve qua
        // allCases[indexPath.row] nen khong vo dieu huong.
        static var allCases: [AdvancedSettingsRow] {
            var rows: [AdvancedSettingsRow] = [.connectionConfig, .certificateManagement, .refreshAttempts, .pairingFileManagement, .backupAndRestore]
            if !UserDefaults.standard.useOnDeviceAnisette {
                rows.append(.anisetteServers)
            }
            rows.append(contentsOf: [
                .networkDiscovery,
                .developerServices,
                .profileManagement,
                .refreshSideJITServer,
                .userCustomizations
            ])
            return rows
        }
    }

    private enum DiagnosticsRow: Int, CaseIterable
    {
        case developerOptions            // row 0 - Developer Options
        case experimentalFeatures        // row 1 - Experimental Features
    }
}

final class SettingsViewController: UITableViewController
{
    private var activeTeam: ALTTeam?
    private var accountStatus: AccountVerificationRow.Status = .completed
    private var accountVerificationTask: Task<Void, Never>?
    
    private var prototypeHeaderFooterView: SettingsHeaderFooterView!
    
    // NVD Sideload 1.0 build 3: the ho so/tai khoan len dau tab Cai dat.
    private var profileHeroView: UIView?
    private var profileHeroTitleLabel: UILabel?
    private var profileHeroDetailLabel: UILabel?
    private var profileHeroStatusLabel: UILabel?

    private var debugGestureCounter = 0
    private weak var debugGestureTimer: Timer?
    
    @IBOutlet private var accountNameLabel: UILabel!
    @IBOutlet private var accountEmailLabel: UILabel!
    @IBOutlet private var accountTypeLabel: UILabel!
    
    @IBOutlet private var backgroundRefreshSwitch: UISwitch!
    @IBOutlet private var noIdleTimeoutSwitch: UISwitch!
    @IBOutlet private var disableAppLimitSwitch: UISwitch!
    @IBOutlet private var verboseOperationsLoggingSwitch: UISwitch!
    @IBOutlet private var altSignVerboseLoggingSwitch: UISwitch!
    @IBOutlet private var minimuxerVerboseLoggingSwitch: UISwitch!
    @IBOutlet private var rotateLogsOnStartupSwitch: UISwitch!
    
//    @IBOutlet private var refreshSideJITServer: UILabel!
    @IBOutlet private var disableResponseCachingSwitch: UISwitch!
    
    @IBOutlet private var versionLabel: UILabel!
    
    @IBOutlet private var recreateDatabaseSwitch: UISwitch!
    
    #if !os(tvOS)
    override var preferredStatusBarStyle: UIStatusBarStyle {
        return .lightContent
    }
    #endif
    
    private static var exportDBInProgress = false
    private static var deleteDBInProgress = false
    
    required init?(coder aDecoder: NSCoder)
    {
        super.init(coder: aDecoder)
        
        NotificationCenter.default.addObserver(self, selector: #selector(SettingsViewController.openErrorLog(_:)), name: ToastView.openErrorLogNotification, object: nil)
    }
    
    
    override func viewDidLoad()
    {
        super.viewDidLoad()
        
        #if !os(tvOS)
        // --- iOS 26 fix ---
        if #available(iOS 26.0, *) {
            let appearance = UINavigationBarAppearance()
            // NVD Sideload 1.0 build 5: tieu de nav dung mau adaptive
            // (trang co dinh doc khong duoc o light mode — nen nav mac dinh sang).
            appearance.titleTextAttributes = [.foregroundColor: UIColor.nvdDoomText]
            appearance.largeTitleTextAttributes = [.foregroundColor: UIColor.nvdDoomText]
            navigationController?.navigationBar.standardAppearance = appearance
            navigationController?.navigationBar.scrollEdgeAppearance = appearance       // required for iOS 26, maybe enforce it in storyboard?
        }
        #endif 
        let nib = UINib(nibName: "SettingsHeaderFooterView", bundle: nil)
        self.prototypeHeaderFooterView = nib.instantiate(withOwner: nil, options: nil)[0] as? SettingsHeaderFooterView
        
        self.tableView.register(nib, forHeaderFooterViewReuseIdentifier: "HeaderFooterView")
        
        let debugModeGestureRecognizer = UISwipeGestureRecognizer(target: self, action: #selector(SettingsViewController.handleDebugModeGesture(_:)))
        debugModeGestureRecognizer.delegate = self
        debugModeGestureRecognizer.direction = .up
        #if !os(tvOS)
        debugModeGestureRecognizer.numberOfTouchesRequired = 3
        #endif
        self.tableView.addGestureRecognizer(debugModeGestureRecognizer)
        
        // set the version label to show in settings screen
        self.versionLabel.attributedText = getVersionAttributedString()
        self.versionLabel.isUserInteractionEnabled = true
        self.versionLabel.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(copyVersionLabelTapped)))
        
        self.versionLabel.numberOfLines = 0
        self.versionLabel.lineBreakMode = .byWordWrapping
        self.versionLabel.setNeedsUpdateConstraints()
        
        // NVD Sideload 1.0 build 2: nen Doom cho ca bang Cai dat
        // (SettingsBackground colorset gio la #EAF3EC / #0B1E13).
        self.tableView.backgroundColor = .settingsBackground
        // NVD Sideload 1.0 build 5: duong ke phan cach dung mau adaptive
        // (trang 0.25 co dinh trong storyboard gan nhu tang hinh o light mode).
        self.tableView.separatorColor = .nvdDoomSeparator

        // NVD Sideload 1.0 build 3: the ho so len dau tab — the Doom co Beam,
        // logo lon xanh + ten/Apple ID/team/trang thai chung chi.
        let profileHeroView = self.makeProfileHeroView()
        profileHeroView.frame = CGRect(x: 0, y: 0, width: self.tableView.bounds.width, height: 128)
        self.profileHeroView = profileHeroView
        self.tableView.tableHeaderView = profileHeroView
        self.updateProfileHero()

        self.tableView.contentInset.bottom = 40
        
        // NVD 1.2 build 1 (multi-account): mo danh sach tai khoan.
        self.navigationItem.rightBarButtonItem = UIBarButtonItem(
            image: UIImage(systemName: "person.2.circle"),
            style: .plain,
            target: self,
            action: #selector(SettingsViewController.showAccounts)
        )
        
        self.update()
        
        #if !os(tvOS)
        if let appearance = self.tabBarController?.tabBar.standardAppearance
        {
            appearance.stackedLayoutAppearance.normal.badgeBackgroundColor = .altPrimary
            self.navigationController?.tabBarItem.scrollEdgeAppearance = appearance
        }
        #endif
        
    }
    
    override func viewWillAppear(_ animated: Bool)
    {
        super.viewWillAppear(animated)
        
        // show nav bar if not shown already
        self.navigationController?.setNavigationBarHidden(false, animated: animated)
        
        self.update()
    }
    
    override func viewWillDisappear(_ animated: Bool)
    {
        super.viewWillDisappear(animated)
        self.accountVerificationTask?.cancel()
    }
    
    override func viewDidLayoutSubviews()
    {
        super.viewDidLayoutSubviews()
        
        // NVD Sideload 1.0 build 3: tableHeaderView khong tu co gian theo
        // chieu rong bang — can lai khi xoay may / doi kich thuoc.
        if let profileHeroView = self.profileHeroView, profileHeroView.frame.width != self.tableView.bounds.width
        {
            profileHeroView.frame.size.width = self.tableView.bounds.width
            self.tableView.tableHeaderView = profileHeroView
        }
    }
    
    override func prepare(for segue: UIStoryboardSegue, sender: Any?) {
        if segue.identifier == "anisetteServers" || segue.identifier == "developerServices" || segue.identifier == "profileManagement" || segue.identifier == "certificateManagement" || segue.identifier == "diagnostics" {
            let controller = segue.destination
            
        #if !os(tvOS)
            if segue.identifier == "anisetteServers"        || 
                segue.identifier == "developerServices"      ||
                segue.identifier == "profileManagement"      ||
                segue.identifier == "certificateManagement" || 
                segue.identifier == "diagnostics"
            {
                let appearance = UINavigationBarAppearance()
                appearance.configureWithDefaultBackground()
                // NVD Sideload 1.0 build 5: tieu de nav dung mau adaptive
                // (trang co dinh doc khong duoc o light mode — nen mac dinh sang).
                appearance.titleTextAttributes = [.foregroundColor: UIColor.nvdDoomText]
                appearance.largeTitleTextAttributes = [.foregroundColor: UIColor.nvdDoomText]
                controller.navigationItem.largeTitleDisplayMode = .always
                controller.navigationItem.standardAppearance = appearance
                controller.navigationItem.scrollEdgeAppearance = appearance
            }
        #endif
            
            // disable bottom tab bar since 'back' button is already available
//            controller.hidesBottomBarWhenPushed = true
            
            self.show(controller, sender: nil)
        } else {
            super.prepare(for: segue, sender: sender)
        }
    }

}


private extension SettingsViewController
{
    
    private func getVersionAttributedString() -> NSAttributedString {
        let appVersion = Bundle.Info.activeBundleVersion
        let iosVersion = "iOS \(UIDevice.current.systemVersion) (\(ProcessInfo.processInfo.operatingSystemBuild))"
        
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .center
        paragraphStyle.lineSpacing = 4
        
        let fullString = NSMutableAttributedString()
        
        let appVersionAttr = NSAttributedString(
            string: appVersion,
            attributes: [
                .font: UIFont.systemFont(ofSize: 14),
                .foregroundColor: UIColor.nvdDoomSecondaryText,
                .paragraphStyle: paragraphStyle
            ]
        )
        
        let iosVersionAttr = NSAttributedString(
            string: "\n" + iosVersion,
            attributes: [
                .font: UIFont.systemFont(ofSize: 12),
                .foregroundColor: UIColor.nvdDoomSecondaryText,
                .paragraphStyle: paragraphStyle
            ]
        )
        
        fullString.append(appVersionAttr)
        fullString.append(iosVersionAttr)
        return fullString
    }
    
    @objc private func copyVersionLabelTapped() {
        let appVersion = Bundle.Info.activeBundleVersion
        let iosVersion = "iOS \(UIDevice.current.systemVersion) (\(ProcessInfo.processInfo.operatingSystemBuild))"
        let fullText = "\(appVersion)\n\(iosVersion)"
        #if !os(tvOS)
        UIPasteboard.general.string = fullText.hasPrefix("Version ") ? String(fullText.dropFirst("Version ".count)) : fullText
        #endif
        
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .center
        let attributed = NSMutableAttributedString(
            string: "Copied! ",
            attributes: [
                .font: UIFont.systemFont(ofSize: 14),
                .foregroundColor: UIColor.nvdDoomSecondaryText,
                .paragraphStyle: paragraphStyle
            ]
        )
        attributed.append(NSAttributedString(string: "✓", attributes: [
            .font: UIFont.systemFont(ofSize: 14),
            .foregroundColor: UIColor.systemGreen
        ]))
        self.versionLabel.attributedText = attributed
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.versionLabel.attributedText = self?.getVersionAttributedString()
        }
    }
    
    
    func update()
    {
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            let currentActiveTeam = try? await AuthManager.shared.getAuthenticatedTeam()
            let appleID = AuthManager.shared.currentAppleID
            verboseLog("[SettingsVC] update() called. activeTeam: \(currentActiveTeam?.identifier ?? "nil"), account: \(appleID ?? "nil")")
            
            if let team = currentActiveTeam, AuthManager.shared.isAuthenticated
            {
                self.accountNameLabel.text = team.name
                self.accountEmailLabel.text = appleID
                self.accountTypeLabel.text = team.type.localizedDescription
                
                self.activeTeam = team
                self.startAccountVerification(for: team)
            }
            else
            {
                self.activeTeam = nil
                self.accountVerificationTask?.cancel()
                self.accountVerificationTask = nil
                self.accountStatus = .completed
                self.updateAccountCardRowStyles()
            }
            self.updateProfileHero()
            // NVD Sideload 1.0 build 5: dam bao danh sach server
            // Anisette du phong luon co trong danh sach cuc bo (de che
            // do Tu dong chay ngay ca tren may moi cai — nguon dong bo
            // mac dinh da chet nen danh sach co the rong).
            await NVDAnisetteSettings.ensureFallbackServersPresent()
            self.tableView.reloadData()
        }
        
        // AppRefreshRow
        self.backgroundRefreshSwitch.isOn = UserDefaults.standard.isBackgroundRefreshEnabled
        self.noIdleTimeoutSwitch.isOn = UserDefaults.standard.isIdleTimeoutDisableEnabled

        // DiagnosticsRow
        // DiagnosticsRow (managed via DeveloperOptionsView)
        self.disableResponseCachingSwitch?.isOn = UserDefaults.standard.responseCachingDisabled
        self.verboseOperationsLoggingSwitch?.isOn = UserDefaults.standard.isVerboseOperationsLoggingEnabled
        self.altSignVerboseLoggingSwitch?.isOn = UserDefaults.standard.isAltSignVerboseLoggingEnabled
        self.minimuxerVerboseLoggingSwitch?.isOn = UserDefaults.standard.isMinimuxerVerboseLoggingEnabled
        self.rotateLogsOnStartupSwitch?.isOn = UserDefaults.standard.isRotateLogsOnStartupEnabled
        self.recreateDatabaseSwitch?.isOn = UserDefaults.standard.recreateDatabaseOnNextStart

        if self.isViewLoaded
        {
            self.tableView.reloadData()
        }
    }
    
    private func startAccountVerification(for team: ALTTeam)
    {
        self.accountVerificationTask?.cancel()
        self.accountVerificationTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            if !UserDefaults.standard.isDeviceRegistered {
                self.accountStatus = .checking
                self.tableView.reloadData()
                self.updateAccountCardRowStyles()
                self.updateProfileHero()
            }
            let status = await AccountVerificationRow.verifyStatus(for: team)
            if !Task.isCancelled {
                self.accountStatus = status
                self.tableView.reloadData()
                self.updateAccountCardRowStyles()
                self.updateProfileHero()
            }
        }
    }
    
    private func updateAccountCardRowStyles()
    {
        guard self.isViewLoaded else { return }
        let typeIndexPath = IndexPath(row: 2, section: Section.account.rawValue)
        if let typeCell = self.tableView.cellForRow(at: typeIndexPath) as? InsetGroupTableViewCell {
            typeCell.style = (self.accountStatus == .completed) ? .bottom : .middle
        }
    }
    
    // NVD Sideload 1.0 build 3: icon SF Symbol rieng cho tung hang Cai dat —
    // moi hang thanh 1 the Doom co icon (xanh emerald), khac han hang text
    // tron cua SideStore. Tra ve nil cho hang khong co icon (hang xac minh
    // tai khoan co view rieng). Gan theo VI TRI HIEN THI / enum hang, khong
    // theo rawValue storyboard, de doi thu tu khong lech icon.
    private func nvdSettingsRowIcon(for indexPath: IndexPath) -> String?
    {
        switch Section.allCases[indexPath.section]
        {
        case .signIn: return "person.crop.circle.badge.plus"
        case .account:
            switch indexPath.row
            {
            case 0: return "person"
            case 1: return "envelope"
            case 2: return "tag"
            default: return nil
            }
        case .appRefresh:
            switch AppRefreshRow.allCases[indexPath.row]
            {
            case .backgroundRefresh: return "arrow.triangle.2.circlepath"
            case .noIdleTimeout: return "bolt"
            }
        case .anisette: return "server.rack"
        case .techyThings:
            switch TechyThingsRow(rawValue: indexPath.row)
            {
            case .healthCheck: return "stethoscope"
            case .errorLog: return "exclamationmark.triangle"
            case .storageExplorer: return "folder"
            case .clearCache: return "trash"
            case .none: return nil
            }
        case .advancedSettings:
            switch AdvancedSettingsRow.allCases[indexPath.row]
            {
            case .connectionConfig: return "cable.connector"
            case .certificateManagement: return "checkmark.seal"
            case .refreshAttempts: return "clock.arrow.circlepath"
            case .pairingFileManagement: return "link"
            case .backupAndRestore: return "externaldrive"
            case .anisetteServers: return "server.rack"
            case .networkDiscovery: return "antenna.radiowaves.left.and.right"
            case .developerServices: return "hammer"
            case .profileManagement: return "person.badge.key"
            case .refreshSideJITServer: return "bolt.horizontal"
            case .userCustomizations: return "slider.horizontal.3"
            }
        case .diagnostics:
            switch DiagnosticsRow(rawValue: indexPath.row)
            {
            case .developerOptions: return "wrench.and.screwdriver"
            case .experimentalFeatures: return "flask"
            case .none: return nil
            }
        }
    }
    
    // NVD Sideload 1.0 build 3: the ho so len dau tab Cai dat — the Doom
    // (logo lon xanh + ten/Apple ID/team/trang thai chung chi), Beam chay
    // quanh vien the. SideStore khong co the nay: bang Cai dat cua no chi
    // co hang + tieu de nhom.
    private func makeProfileHeroView() -> UIView
    {
        let outerView = UIView()
        outerView.backgroundColor = .clear
        
        let cardView = UIView()
        cardView.backgroundColor = .nvdDoomCard
        cardView.layer.cornerRadius = 18
        cardView.layer.masksToBounds = true
        cardView.translatesAutoresizingMaskIntoConstraints = false
        outerView.addSubview(cardView)
        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: outerView.topAnchor, constant: 12),
            cardView.leadingAnchor.constraint(equalTo: outerView.leadingAnchor, constant: 15),
            cardView.trailingAnchor.constraint(equalTo: outerView.trailingAnchor, constant: -15),
            cardView.bottomAnchor.constraint(equalTo: outerView.bottomAnchor, constant: -8),
        ])
        
        let beamView = NVDUIKitBeamView(shape: .rounded(18))
        beamView.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(beamView)
        NSLayoutConstraint.activate([
            beamView.topAnchor.constraint(equalTo: cardView.topAnchor),
            beamView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            beamView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            beamView.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),
        ])
        
        // NVD Sideload 1.0 build 4: UIImage(named: "AppIcon") tra ve nil
        // (app icon set trong Assets.car khong tra qua image lookup) nen
        // the ho so build 3 khong hien logo — dung helper doc file icon
        // 60x60 trong bundle.
        let pigImageView = UIImageView(image: UIImage.nvdAppIcon())
        pigImageView.contentMode = .scaleAspectFill
        pigImageView.layer.cornerRadius = 14
        pigImageView.layer.masksToBounds = true
        pigImageView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            pigImageView.widthAnchor.constraint(equalToConstant: 56),
            pigImageView.heightAnchor.constraint(equalToConstant: 56),
        ])
        
        let titleLabel = UILabel()
        titleLabel.font = UIFont.systemFont(ofSize: 18, weight: .bold)
        // NVD Sideload 1.0 build 5: chu the ho so dung mau adaptive
        // (trang co dinh doc khong duoc o light mode).
        titleLabel.textColor = .nvdDoomText
        titleLabel.numberOfLines = 1
        
        let detailLabel = UILabel()
        detailLabel.font = UIFont.systemFont(ofSize: 14)
        detailLabel.textColor = UIColor.nvdDoomSecondaryText
        detailLabel.numberOfLines = 2
        
        let statusLabel = UILabel()
        statusLabel.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        statusLabel.numberOfLines = 1
        
        let textStackView = UIStackView(arrangedSubviews: [titleLabel, detailLabel, statusLabel])
        textStackView.axis = .vertical
        textStackView.spacing = 2
        
        let contentStackView = UIStackView(arrangedSubviews: [pigImageView, textStackView])
        contentStackView.axis = .horizontal
        contentStackView.spacing = 14
        contentStackView.alignment = .center
        contentStackView.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(contentStackView)
        NSLayoutConstraint.activate([
            contentStackView.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 14),
            contentStackView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 16),
            contentStackView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -16),
            contentStackView.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -14),
        ])
        
        self.profileHeroTitleLabel = titleLabel
        self.profileHeroDetailLabel = detailLabel
        self.profileHeroStatusLabel = statusLabel
        
        return outerView
    }
    
    private func updateProfileHero()
    {
        guard let titleLabel = self.profileHeroTitleLabel,
              let detailLabel = self.profileHeroDetailLabel,
              let statusLabel = self.profileHeroStatusLabel else { return }
        
        if let team = self.activeTeam, AuthManager.shared.isAuthenticated
        {
            titleLabel.text = team.name
            let appleID = AuthManager.shared.currentAppleID ?? ""
            detailLabel.text = appleID.isEmpty ? team.type.localizedDescription : "\(appleID) • \(team.type.localizedDescription)"
            
            switch self.accountStatus
            {
            case .completed:
                statusLabel.text = NSLocalizedString("Đã đăng ký thiết bị", comment: "")
                statusLabel.textColor = .nvdDoomAccent
            case .checking:
                statusLabel.text = NSLocalizedString("Đang kiểm tra thiết bị…", comment: "")
                statusLabel.textColor = UIColor.nvdDoomSecondaryText
            case .actionRequired(let certMissing, let deviceUnregistered):
                if deviceUnregistered
                {
                    statusLabel.text = NSLocalizedString("Chưa đăng ký thiết bị", comment: "")
                }
                else if certMissing
                {
                    statusLabel.text = NSLocalizedString("Thiếu chứng chỉ ký", comment: "")
                }
                else
                {
                    statusLabel.text = NSLocalizedString("Cần thao tác", comment: "")
                }
                statusLabel.textColor = .systemOrange
            }
        }
        else
        {
            titleLabel.text = "NVD Sideload"
            detailLabel.text = NSLocalizedString("Chưa đăng nhập bằng Apple ID", comment: "")
            statusLabel.text = NSLocalizedString("Đăng nhập để ký và cài app", comment: "")
            statusLabel.textColor = UIColor.nvdDoomSecondaryText
        }
    }
    
    private func resolvePendingAccountActions()
    {
        guard let team = self.activeTeam else { return }
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            await AccountVerificationRow.resolvePendingActions(for: self.accountStatus, team: team, presentingViewController: self)
            self.startAccountVerification(for: team)
        }
    }
    
    private func prepare(_ settingsHeaderFooterView: SettingsHeaderFooterView, for section: Section, isHeader: Bool)
    {
        settingsHeaderFooterView.primaryLabel.isHidden = !isHeader
        settingsHeaderFooterView.secondaryLabel.isHidden = isHeader
        settingsHeaderFooterView.button.isHidden = true
        
        // NVD Sideload 1.0 build 3: tieu de nhom mau accent Doom, dam hon —
        // tach khoi dang chu xam cua SideStore.
        if isHeader
        {
            settingsHeaderFooterView.primaryLabel.font = UIFont.systemFont(ofSize: 13, weight: .bold)
            settingsHeaderFooterView.primaryLabel.textColor = .nvdDoomAccent
        }
        else
        {
            // NVD Sideload 1.0 build 5: chu mo ta footer dung mau adaptive
            // (XIB de trang 0.75 co dinh, doc khong duoc o light mode).
            settingsHeaderFooterView.secondaryLabel.textColor = .nvdDoomSecondaryText
        }
        
        settingsHeaderFooterView.layoutMargins.bottom = isHeader ? 0 : 8
        
        switch section
        {
        case .signIn:
            if isHeader
            {
                settingsHeaderFooterView.primaryLabel.text = NSLocalizedString("ACCOUNT", comment: "")
            }
            else
            {
                settingsHeaderFooterView.secondaryLabel.text = NSLocalizedString("Sign in with your Apple ID to sign, install and refresh apps.", comment: "")
            }
            
        case .account:
            settingsHeaderFooterView.primaryLabel.text = NSLocalizedString("ACCOUNT", comment: "")
            
            settingsHeaderFooterView.button.setTitle(NSLocalizedString("SIGN OUT", comment: ""), for: .normal)
            settingsHeaderFooterView.button.addTarget(self, action: #selector(SettingsViewController.signOut(_:)), for: .primaryActionTriggered)
            settingsHeaderFooterView.button.isHidden = false
            
        case .appRefresh:
            // NVD fix: nhom "Dang gia han ung dung" da an o isSectionHidden
            // (bo Gia han nen / Tat cho het han / lich 23:00) — giu case
            // cho switch du, khong hien gi.
            break

        case .anisette:
            settingsHeaderFooterView.primaryLabel.text = NSLocalizedString("ANISETTE", comment: "")

        case .techyThings:
            if isHeader
            {
                settingsHeaderFooterView.primaryLabel.text = NSLocalizedString("TECHY THINGS", comment: "")
            }
            else
            {
                settingsHeaderFooterView.secondaryLabel.text = NSLocalizedString("Free up disk space by removing non-essential data, such as temporary files and backups for uninstalled apps.", comment: "")
            }
            
        case .advancedSettings:
            settingsHeaderFooterView.primaryLabel.text = NSLocalizedString("ADVANCED SETTINGS", comment: "")

        case .diagnostics:
            settingsHeaderFooterView.primaryLabel.text = NSLocalizedString("DIAGNOSTICS", comment: "")
            
        // case .macDirtyCow:
        //     if isHeader
        //     {
        //         settingsHeaderFooterView.primaryLabel.text = NSLocalizedString("MACDIRTYCOW", comment: "")
        //     }
        //     else
        //     {
        //         settingsHeaderFooterView.secondaryLabel.text = NSLocalizedString("If you've removed the 3-sideloaded app limit via the MacDirtyCow exploit, disable this setting to sideload more than 3 apps at a time.", comment: "")
        //     }
            
        }
    }
    
    private func preferredHeight(for settingsHeaderFooterView: SettingsHeaderFooterView, in section: Section, isHeader: Bool) -> CGFloat
    {
        let widthConstraint = settingsHeaderFooterView.contentView.widthAnchor.constraint(equalToConstant: tableView.bounds.width)
        NSLayoutConstraint.activate([widthConstraint])
        defer { NSLayoutConstraint.deactivate([widthConstraint]) }
        
        self.prepare(settingsHeaderFooterView, for: section, isHeader: isHeader)
        
        let size = settingsHeaderFooterView.contentView.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        return size.height
    }
    
    private func isSectionHidden(_ section: Section) -> Bool
    {
        // NVD fix: an them nhom Gia han ung dung (appRefresh) — bo Gia han nen /
        // Tat cho het han / lich 23:00 (xem muc 1).
        // NVD Sideload 1.0 build 4: an het nhom Ky thuat (Techy Things),
        // Cai dat nang cao (Advanced Settings) va Chan doan (Diagnostics)
        // — anh bao khong dung den. Cac man van con trong binary nhung
        // khong vao duoc tu tab Cai dat; cai dat nao luong ky/gia han/
        // dang nhap doc thi giu mac dinh hop ly trong code (xem NOTES.md §8).
        switch section
        {
        case .appRefresh, .techyThings, .advancedSettings, .diagnostics: return true
        default: return false
        }
    }
}

private extension SettingsViewController
{
    @objc func showAccounts()
    {
        // NVD 1.2 build 1 (multi-account): danh sach tai khoan Apple —
        // them/xoa, xem app tung tai khoan, doi tai khoan ky app.
        let controller = AccountsViewController(style: .insetGrouped)
        self.navigationController?.pushViewController(controller, animated: true)
    }

    func signIn()
    {
        debugLog("[SettingsVC] signIn() invoked by user action")
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            do {
                let result = try await AuthManager.shared.signIn(presentingViewController: self)
                debugLog("[SettingsVC] signIn() authentication succeeded for team: \(result.team.name) (\(result.team.identifier))")
            } catch is CancellationError {
                debugLog("[SettingsVC] signIn() authentication cancelled by user")
            } catch {
                debugLog("[SettingsVC] signIn() authentication failed with error: \(error)")
                let toastView = ToastView(error: error)
                toastView.show(in: self.view)
            }
            
            debugLog("[SettingsVC] signIn() calling update()...")
            self.update()
        }
    }
    
    @objc func signOut(_ sender: UIBarButtonItem)
    {
        debugLog("[SettingsVC] signOut() invoked by user action")
        let contentVC = SignOutAlertViewController()
        
        let alertController = UIAlertController(
            title: NSLocalizedString("Sign Out", comment: ""),
            message: NSLocalizedString("Are you sure you want to sign out? You will no longer be able to install or refresh apps once you sign out.", comment: ""),
            preferredStyle: .alert
        )
        
        alertController.setValue(contentVC, forKey: "contentViewController")
        
        let cancelAction = UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel, handler: nil)
        
        let signOutAction = UIAlertAction(title: NSLocalizedString("Sign Out", comment: ""), style: .destructive) { [weak self] _ in
            let keepCert = contentVC.isChecked
            let keepAnisette = contentVC.isKeepAnisetteChecked
            let keepAnisetteHeaders = contentVC.isKeepAnisetteHeadersChecked
            let keepSideSignHeaders = contentVC.isKeepSideSignHeadersChecked
            Task.detached { [weak self] in
                await AuthManager.shared.signOut(
                    keepCertificate: keepCert,
                    keepAnisetteData: keepAnisette,
                    keepAnisetteHeaders: keepAnisetteHeaders,
                    keepSideSignHeaders: keepSideSignHeaders
                )
                await MainActor.run {
                    self?.update()
                }
            }
        }
        
        alertController.addAction(cancelAction)
        alertController.addAction(signOutAction)
        
        self.present(alertController, animated: true, completion: nil)
    }
    
    // NVD Sideload 1.0 build 4: chon Anisette don gian (1 hang).
    // - Tu dong (mac dinh): server da kiem chung mac-ani.jkcoxson.com.
    // - Tuy chon: chon server trong danh sach hoac nhap URL tuy chinh.
    // Chi doi server khi anh tu chon; tu dong hoat dong ngay.
    private func presentAnisettePicker()
    {
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            let servers = await NVDAnisetteSettings.knownServers()
            let alertController = UIAlertController(
                title: NSLocalizedString("Anisette", comment: ""),
                message: NSLocalizedString("Choose how NVD Sideload gets Anisette data for signing in.", comment: ""),
                preferredStyle: .actionSheet
            )

            let autoTitle = NSLocalizedString("Automatic (default)", comment: "") + (NVDAnisetteSettings.mode == .automatic ? " ✓" : "")
            alertController.addAction(UIAlertAction(title: autoTitle, style: .default) { _ in
                Task { @MainActor [weak self] in
                    await NVDAnisetteSettings.apply(mode: .automatic, serverAddress: nil)
                    self?.updateAnisetteRow()
                }
            })

            for server in servers
            {
                let isSelected = NVDAnisetteSettings.mode == .custom && UserDefaults.standard.menuAnisetteURL == server.address
                let title = "\(server.name) — \(server.address)" + (isSelected ? " ✓" : "")
                alertController.addAction(UIAlertAction(title: title, style: .default) { _ in
                    Task { @MainActor [weak self] in
                        await NVDAnisetteSettings.apply(mode: .custom, serverAddress: server.address)
                        self?.updateAnisetteRow()
                    }
                })
            }

            alertController.addAction(UIAlertAction(title: NSLocalizedString("Enter custom URL…", comment: ""), style: .default) { [weak self] _ in
                guard let self = self else { return }
                let prompt = UIAlertController(title: NSLocalizedString("Custom Anisette server", comment: ""), message: nil, preferredStyle: .alert)
                prompt.addTextField { textField in
                    textField.placeholder = "https://"
                    textField.keyboardType = .URL
                    textField.autocapitalizationType = .none
                }
                prompt.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel))
                prompt.addAction(UIAlertAction(title: NSLocalizedString("Save", comment: ""), style: .default) { _ in
                    guard let urlString = prompt.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                          let url = URL(string: urlString), url.scheme == "https", url.host != nil else {
                        ToastView(text: NSLocalizedString("Invalid server URL", comment: ""), detailText: nil).show(in: self.view)
                        return
                    }
                    Task { @MainActor [weak self] in
                        await NVDAnisetteSettings.apply(mode: .custom, serverAddress: url.absoluteString)
                        self?.updateAnisetteRow()
                    }
                })
                self.present(prompt, animated: true)
            })

            alertController.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel))

            if let popoverController = alertController.popoverPresentationController
            {
                popoverController.sourceView = self.view
                popoverController.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 0, height: 0)
            }
            self.present(alertController, animated: true)
        }
    }

    private func updateAnisetteRow()
    {
        let indexPath = IndexPath(row: 0, section: Section.anisette.rawValue)
        if self.tableView.cellForRow(at: indexPath) != nil
        {
            self.tableView.reloadRows(at: [indexPath], with: .none)
        }
    }

    @IBAction func toggleDisableAppLimit(_ sender: UISwitch) {
        if UserDefaults.standard.isCowExploitSupported || !ProcessInfo().sparseRestorePatched {
            // accept state change only when valid
            UserDefaults.standard.isAppLimitDisabled = sender.isOn
            
            // TODO: Here we force reload the activeAppsLimit after detecting change in isAppLimitDisabled
            //       Why do we need to do this, once identified if this is intentional and working as expected, remove this todo
            if UserDefaults.standard.activeAppsLimit != nil
            {
                UserDefaults.standard.activeAppsLimit = InstalledApp.freeAccountActiveAppsLimit
            }
        }
    }
    
    @IBAction func toggleVerboseOperationsLogging(_ sender: UISwitch) {
        // update it in database
        UserDefaults.standard.isVerboseOperationsLoggingEnabled = sender.isOn
    }

    @IBAction func toggleAltSignVerboseLogging(_ sender: UISwitch) {
        // update it in database
        UserDefaults.standard.isAltSignVerboseLoggingEnabled = sender.isOn
        AltSign.setLogging(sender.isOn)
    }

    @IBAction func toggleMinimuxerVerboseLogging(_ sender: UISwitch) {
        // update it in database
        UserDefaults.standard.isMinimuxerVerboseLoggingEnabled = sender.isOn
        minimuxerSetLogging(sender.isOn)
    }

    @IBAction func toggleRotateLogsOnStartup(_ sender: UISwitch) {
        UserDefaults.standard.isRotateLogsOnStartupEnabled = sender.isOn
        let suffixFormat: SuffixFormat = sender.isOn ? .timestamp : .none
        let appDelegate = UIApplication.shared.delegate as! AppDelegate
        appDelegate.consoleLog.updateConfiguration(baseName: "console", suffixFormat: suffixFormat, policy: .immediate)
    }

    @IBAction func toggleRecreateDatabaseSwitch(_ sender: UISwitch) {
        // Update the setting in UserDefaults
        UserDefaults.standard.recreateDatabaseOnNextStart = sender.isOn

        guard sender.isOn else { return }
        
        DispatchQueue.global().async {
            for time in (1...3).reversed() {
                DispatchQueue.main.async {
                    guard UserDefaults.standard.recreateDatabaseOnNextStart else {
                        return
                    }
                    let toast = ToastView(text: "Đã lên lịch xóa cơ sở dữ liệu khi khởi chạy lần tới", detailText: "App sẽ đóng trong \(time) giây...")
                    toast.tintColor = .altPrimary
                    toast.preferredDuration = 1
                    toast.show(in: self)
                }
                sleep(1) // Background sleep
            }

            DispatchQueue.main.async {
                guard UserDefaults.standard.recreateDatabaseOnNextStart else {
                    return
                }
                exit(0)
            }
        }
    }

    
    @IBAction func toggleIsBackgroundRefreshEnabled(_ sender: UISwitch)
    {
        UserDefaults.standard.isBackgroundRefreshEnabled = sender.isOn
    }
    
    @IBAction func toggleNoIdleTimeoutEnabled(_ sender: UISwitch)
    {
        UserDefaults.standard.isIdleTimeoutDisableEnabled = sender.isOn
    }
    
    @IBAction func toggleDisableResponseCaching(_ sender: UISwitch)
    {
        UserDefaults.standard.responseCachingDisabled = sender.isOn
    }
    
    func clearCache()
    {
        let makeCacheTitle: (String) -> String = { sizeString in
            String(format: NSLocalizedString("Are you sure you want to clear SideStore's cache?\n\nCache Size: %@", comment: ""), sizeString)
        }
        let alertController = UIAlertController(title: makeCacheTitle(NSLocalizedString("Calculating…", comment: "")),
                                                message: NSLocalizedString("This will remove all temporary files as well as backups for uninstalled apps.", comment: ""),
                                                preferredStyle: .actionSheet)
        alertController.addAction(UIAlertAction(title: UIAlertAction.cancel.title, style: UIAlertAction.cancel.style) { [weak self] _ in
            self?.tableView.indexPathForSelectedRow.map { self?.tableView.deselectRow(at: $0, animated: true) }
        })
        alertController.addAction(UIAlertAction(title: NSLocalizedString("Clear Cache", comment: ""), style: .destructive) { [weak self] _ in
            AppManager.shared.clearAppCache { result in
                DispatchQueue.main.async {
                    self?.tableView.indexPathForSelectedRow.map { self?.tableView.deselectRow(at: $0, animated: true) }
                    
                    switch result
                    {
                    case .success: break
                    case .failure(let error):
                        let alertController = UIAlertController(title: NSLocalizedString("Unable to Clear Cache", comment: ""), message: error.localizedDescription, preferredStyle: .alert)
                        alertController.addAction(.ok)
                        self?.present(alertController, animated: true)
                    }
                }
            }
        })
        
        if let popoverController = alertController.popoverPresentationController {
            popoverController.sourceView = self.view
            popoverController.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 0, height: 0)
        }
        
        self.present(alertController, animated: true)
        
        // Update title once the actual cache size is computed in background
        CacheManager.shared.formattedCacheSize { [weak alertController] sizeString in
            DispatchQueue.main.async {
                alertController?.title = makeCacheTitle(sizeString)
            }
        }
    }
    
    @IBAction func handleDebugModeGesture(_ gestureRecognizer: UISwipeGestureRecognizer)
    {
        self.debugGestureCounter += 1
        self.debugGestureTimer?.invalidate()
        
        if self.debugGestureCounter >= 3
        {
            self.debugGestureCounter = 0
            
            UserDefaults.standard.isDebugModeEnabled.toggle()
            self.tableView.reloadData()
        }
        else
        {
            self.debugGestureTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] (timer) in
                self?.debugGestureCounter = 0
            }
        }
    }
    
}

extension SettingsViewController
{
    // NVD Sideload 1.0 build 9: de internal (khong private) de
    // TabBarController goi duoc khi mo nhat ky loi tu toast — block nay
    // chi co ham nay.
    @objc func openErrorLog(_: Notification) {
        guard self.presentedViewController == nil else { return }

        // NVD Sideload 1.0 build 9: man Cai dat gio nam tren stack cua
        // tab Quan ly (khong con la root cua nav rieng) — quay ve chinh
        // no thay vi pop 1 cap (pop 1 cap se day bay man Cai dat).
        // Neu no dang la top thi khong lam gi.
        self.navigationController?.popToViewController(self, animated: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            self.performSegue(withIdentifier: "showErrorLog", sender: nil)
        }
    }
}

extension SettingsViewController
{
    override func numberOfSections(in tableView: UITableView) -> Int
    {
        var numberOfSections = super.numberOfSections(in: tableView)
        
        if !UserDefaults.standard.isDebugModeEnabled
        {
            numberOfSections -= 1
        }
        
        return numberOfSections
    }
    
    override func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat
    {
        if Section.allCases[indexPath.section] == .account && indexPath.row == 3 {
            return AccountVerificationRow.preferredHeight
        }
        let effectiveIndexPath: IndexPath
        if Section.allCases[indexPath.section] == .advancedSettings {
            let row = AdvancedSettingsRow.allCases[indexPath.row]
            effectiveIndexPath = IndexPath(row: row.rawValue, section: indexPath.section)
        } else {
            effectiveIndexPath = indexPath
        }
        return super.tableView(tableView, heightForRowAt: effectiveIndexPath)
    }

    override func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath)
    {
        if Section.allCases[indexPath.section] == .account {
            if indexPath.row == 2, let insetCell = cell as? InsetGroupTableViewCell {
                insetCell.style = (self.accountStatus == .completed) ? .bottom : .middle
            } else if indexPath.row == 3, let actionCell = cell as? AccountVerificationRow {
                actionCell.style = .bottom
                actionCell.backgroundColor = .clear
                actionCell.contentView.backgroundColor = .clear
                actionCell.backgroundConfiguration = .clear()
            }
        }
    }

    override func tableView(_ tableView: UITableView, indentationLevelForRowAt indexPath: IndexPath) -> Int
    {
        if Section.allCases[indexPath.section] == .account && indexPath.row == 3 {
            return 0
        }
        let effectiveIndexPath: IndexPath
        if Section.allCases[indexPath.section] == .advancedSettings {
            let row = AdvancedSettingsRow.allCases[indexPath.row]
            effectiveIndexPath = IndexPath(row: row.rawValue, section: indexPath.section)
        } else {
            effectiveIndexPath = indexPath
        }
        return super.tableView(tableView, indentationLevelForRowAt: effectiveIndexPath)
    }
    
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int
    {
        let section = Section.allCases[section]
        switch section
        {
        case _ where isSectionHidden(section): return 0
        case .signIn: return (self.activeTeam == nil) ? 1 : 0
        case .account: return (self.activeTeam == nil) ? 0 : (self.accountStatus == .completed ? 3 : 4)
        case .appRefresh: return AppRefreshRow.allCases.count
        case .anisette: return 1
        case .advancedSettings: return AdvancedSettingsRow.allCases.count
        default: return super.tableView(tableView, numberOfRowsInSection: section.rawValue)
        }
    }
    
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell
    {
        if Section.allCases[indexPath.section] == .account && indexPath.row == 3 {
            let cell = tableView.dequeueReusableCell(withIdentifier: AccountVerificationRow.reuseIdentifier) as? AccountVerificationRow
                ?? AccountVerificationRow()
            cell.configure(with: self.accountStatus)
            cell.style = .bottom
            return cell
        }
        
        let effectiveIndexPath: IndexPath
        if Section.allCases[indexPath.section] == .advancedSettings {
            let row = AdvancedSettingsRow.allCases[indexPath.row]
            effectiveIndexPath = IndexPath(row: row.rawValue, section: indexPath.section)
        } else {
            effectiveIndexPath = indexPath
        }
        let cell = super.tableView(tableView, cellForRowAt: effectiveIndexPath)

        // NVD Sideload 1.0 build 3: gán style bo góc theo VỊ TRÍ HIỂN THỊ.
        // Style gán sẵn trong storyboard ăn theo thứ tự rawValue gốc, còn
        // build 2 đổi thứ tự hiển thị qua AdvancedSettingsRow.allCases nên
        // style lệch: hàng đầu hiển thị thành .middle (vuông góc), hàng
        // giữa thành .top (bo tròn chồng lên nhóm trên). Gán lại ở đây cho
        // mọi InsetGroupTableViewCell trong bảng Cài đặt: hàng đầu .top,
        // hàng cuối .bottom, một hàng duy nhất .single, còn lại .middle.
        // (Hàng AccountVerificationRow đã return sớm ở trên nên không chạm;
        // hàng Tài khoản / Gia hạn nền ở dưới + willDisplay gán lại cùng
        // giá trị nên không xung đột.)
        if let insetCell = cell as? InsetGroupTableViewCell {
            let rowCount = tableView.numberOfRows(inSection: indexPath.section)
            if rowCount <= 1 {
                insetCell.style = .single
            } else if indexPath.row == 0 {
                insetCell.style = .top
            } else if indexPath.row == rowCount - 1 {
                insetCell.style = .bottom
            } else {
                insetCell.style = .middle
            }
            
            // NVD Sideload 1.0 build 3: icon rieng cho tung hang — moi hang la
            // 1 the Doom co icon, khac han hang text tron cua SideStore.
            // Gan lai o moi lan dequeue de cell tai su dung khong sot icon cu.
            // NVD Sideload 1.0 build 4: cell Custom (nhan tu ve, textLabel
            // nil) KHONG dung cell.imageView — no de len nhan. Dung
            // setRowIcon (UIImageView rieng + doi nhan sang phai); cell co
            // textLabel he thong (Value1/Default) van dung imageView.
            let iconName = self.nvdSettingsRowIcon(for: indexPath)
            if let iconName = iconName
            {
                let icon = UIImage(systemName: iconName, withConfiguration: UIImage.SymbolConfiguration(pointSize: 21, weight: .semibold))
                if cell.textLabel == nil
                {
                    insetCell.setRowIcon(icon, tintColor: .nvdDoomAccent)
                }
                else
                {
                    insetCell.setRowIcon(nil)
                    cell.imageView?.image = icon
                    cell.imageView?.tintColor = .nvdDoomAccent
                }
            }
            else
            {
                insetCell.setRowIcon(nil)
                cell.imageView?.image = nil
            }
            insetCell.setSeparatorAlignedWithIcon(iconName != nil)
        }
        
        if Section.allCases[indexPath.section] == .account {
            if indexPath.row == 2 {
                if let insetCell = cell as? InsetGroupTableViewCell {
                    insetCell.style = (self.accountStatus == .completed) ? .bottom : .middle
                }
            }
            // NVD 1.2 build 1: cham the tai khoan mo danh sach tai khoan.
            if indexPath.row <= 2 {
                cell.accessoryType = .disclosureIndicator
            }
        }
        

        // NVD Sideload 1.0 build 4: hang Anisette don gian — hien che do
        // dang dung o detail (Tu dong / host server tuy chon).
        if Section.allCases[indexPath.section] == .anisette
        {
            cell.textLabel?.text = NSLocalizedString("Anisette", comment: "")
            cell.detailTextLabel?.text = NVDAnisetteSettings.modeDisplayString
            cell.accessoryType = .disclosureIndicator
        }

        if AppRefreshRow.AllCases().count == 1
        {
            if let cell = cell as? InsetGroupTableViewCell,
               indexPath.section == Section.appRefresh.rawValue,
               indexPath.row == AppRefreshRow.backgroundRefresh.rawValue
            {
                cell.style = .single
            }
        }
        
        if let cell = cell as? InsetGroupTableViewCell,
               indexPath.section == Section.appRefresh.rawValue,
               indexPath.row == AppRefreshRow.allCases.count-1      // last row
        {
            cell.setValue(3, forKey: "style")
        }
        
        
        return cell
    }
    
    override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView?
    {
        let section = Section.allCases[section]
        switch section
        {
        case _ where isSectionHidden(section): return nil
        case .signIn where self.activeTeam != nil: return nil
        case .account where self.activeTeam == nil: return nil
        case .signIn, .account, .appRefresh, .anisette, .techyThings, .advancedSettings, .diagnostics /* ,.macDirtyCow */:
            let headerView = tableView.dequeueReusableHeaderFooterView(withIdentifier: "HeaderFooterView") as! SettingsHeaderFooterView
            self.prepare(headerView, for: section, isHeader: true)
            return headerView
        }
    }
    
    override func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView?
    {
        let section = Section.allCases[section]
        switch section
        {
        case _ where isSectionHidden(section): return nil
        case .signIn where self.activeTeam != nil: return nil
        // case .signIn, .appRefresh, .techyThings, .macDirtyCow:
        case .signIn, .appRefresh, .techyThings:
            let footerView = tableView.dequeueReusableHeaderFooterView(withIdentifier: "HeaderFooterView") as! SettingsHeaderFooterView
            self.prepare(footerView, for: section, isHeader: false)
            return footerView
            
        case .account, .anisette, .advancedSettings, .diagnostics: return nil
        }
    }

    override func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat
    {
        let section = Section.allCases[section]
        switch section
        {
        case _ where isSectionHidden(section): return 1.0
        case .signIn where self.activeTeam != nil: return 1.0
        case .account where self.activeTeam == nil: return 1.0
        case .signIn, .account, .appRefresh, .anisette, .techyThings, .advancedSettings, .diagnostics:
            let height = self.preferredHeight(for: self.prototypeHeaderFooterView, in: section, isHeader: true)
            return height
        }
    }
    
    override func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat
    {
        let section = Section.allCases[section]
        switch section
        {
        case _ where isSectionHidden(section): return 1.0
        case .signIn where self.activeTeam != nil: return 1.0
        case .account where self.activeTeam == nil: return 1.0            
        // case .signIn, .appRefresh, .techyThings, .macDirtyCow:
        case .signIn, .appRefresh, .techyThings:
            let height = self.preferredHeight(for: self.prototypeHeaderFooterView, in: section, isHeader: false)
            return height
            
        // NVD Sideload 1.0 build 3: khoang trong 16pt sau moi nhom (view nil
        // nen chi la khoang cach) — cac the nhom tach roi nhau, khac han
        // bang grouped dinh sat cua SideStore.
        case .account, .anisette, .advancedSettings, .diagnostics: return 16.0
        }
    }
}

extension SettingsViewController
{
    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath)
    {
        let section = Section.allCases[indexPath.section]
        verboseLog("[SettingsVC] didSelectRowAt: section \(section) (index \(indexPath.section)), row \(indexPath.row)")
        switch section
        {
        case .signIn: self.signIn()
        case .account:
            if indexPath.row == 3 {
                tableView.deselectRow(at: indexPath, animated: true)
                self.resolvePendingAccountActions()
            } else {
                // NVD 1.2 build 1: cham the tai khoan mo danh sach tai khoan.
                tableView.deselectRow(at: indexPath, animated: true)
                self.showAccounts()
            }
        case .appRefresh:
            // Chi 2 hang cong tac — cham hang khong lam gi (doi trang thai
            // qua cong tac). Khong con hang Siri / gioi han app (build 4).
            break

        case .anisette:
            self.presentAnisettePicker()

        case .techyThings:
            let row = TechyThingsRow.allCases[indexPath.row]
            switch row
            {
            case .healthCheck:
                let healthCheckView = HealthCheckView()
                let vc = UIHostingController(rootView: healthCheckView)
                
                #if !os(tvOS)
                let appearance = UINavigationBarAppearance()
                appearance.configureWithDefaultBackground()
                vc.navigationItem.scrollEdgeAppearance = appearance
                vc.navigationItem.standardAppearance = appearance
                #endif
                
                navigationController?.pushViewController(vc, animated: true)
                
            case .errorLog: break
            case .storageExplorer:
                verboseLog("[SettingsVC] Storage Explorer selected")
                StorageExplorerView.clearCache()
                func makeExplorerVC(url: URL? = nil) -> UIViewController {
                    let onSelectFolder: (URL) -> Void = { [weak self] targetURL in
                        guard let self = self else { return }
                        verboseLog("[SettingsVC] Navigating to child folder: \(targetURL.path)")
                        let childVC = makeExplorerVC(url: targetURL)
                        self.navigationController?.pushViewController(childVC, animated: true)
                    }
                    if let url = url {
                        verboseLog("[SettingsVC] Creating DirectoryExplorerView for: \(url.path)")
                        let view = DirectoryExplorerView(url: url, onSelectFolder: onSelectFolder)
                        return UIHostingController(rootView: view)
                    } else {
                        verboseLog("[SettingsVC] Creating root StorageExplorerView")
                        let view = StorageExplorerView(onSelectFolder: onSelectFolder)
                        return UIHostingController(rootView: view)
                    }
                }
                let vc = makeExplorerVC()
                verboseLog("[SettingsVC] Pushing root StorageExplorerView controller onto navigationController")
                navigationController?.pushViewController(vc, animated: true)
                
            case .clearCache: self.clearCache()
            }
            
        case .advancedSettings:
            let row = AdvancedSettingsRow.allCases[indexPath.row]
            switch row
            {
            case .refreshSideJITServer:
                let jitConfigView = SideJITServerConfigView()
                let vc = UIHostingController(rootView: jitConfigView)
                #if !os(tvOS)
                let appearance = UINavigationBarAppearance()
                appearance.configureWithDefaultBackground()
                vc.navigationItem.scrollEdgeAppearance = appearance
                vc.navigationItem.standardAppearance = appearance
                #endif
                self.navigationController?.pushViewController(vc, animated: true)
                self.tableView.deselectRow(at: indexPath, animated: true)
                
            case .pairingFileManagement:
                let pairingView = PairingFileManagementView()
                let vc = UIHostingController(rootView: pairingView)
                #if !os(tvOS)
                let appearance = UINavigationBarAppearance()
                appearance.configureWithDefaultBackground()
                vc.navigationItem.scrollEdgeAppearance = appearance
                vc.navigationItem.standardAppearance = appearance
                #endif
                self.navigationController?.pushViewController(vc, animated: true)
                self.tableView.deselectRow(at: indexPath, animated: true)
                
            case .anisetteServers:
                let anisetteServersView = AnisetteServersView(
                    selected: UserDefaults.standard.menuAnisetteURL,
                    onResetAdiPb: { [weak self] in
                        guard let self = self else { return }
                        ToastView(text: "Đã xóa adi.pb!", detailText: "Cần đăng nhập lại Apple ID trong NVD Sideload.")
                            .show(in: self)
                    }
                )
                
                let vc = UIHostingController(rootView: anisetteServersView)
                self.prepare(for: UIStoryboardSegue(identifier: "anisetteServers", source: self, destination: vc), sender: nil)

            case .connectionConfig:
                let connectionConfigView = ConnectionConfigView()
                let vc = UIHostingController(rootView: connectionConfigView)

                #if !os(tvOS)
                let appearance = UINavigationBarAppearance()
                appearance.configureWithDefaultBackground()   // gives solid background
                vc.navigationItem.scrollEdgeAppearance = appearance
                vc.navigationItem.standardAppearance = appearance
                #endif

                navigationController?.pushViewController(vc, animated: true)

            case .networkDiscovery:
                let discoveryView = BonjourDiscoveryView()
                let vc = UIHostingController(rootView: discoveryView)
                vc.view.backgroundColor = .settingsBackground
                vc.title = NSLocalizedString("Network Discovery", comment: "")
                self.prepare(for: UIStoryboardSegue(identifier: "diagnostics", source: self, destination: vc), sender: nil)

            case .developerServices:
                let developerServicesView = DeveloperServicesView(presentingViewController: self)
                let vc = UIHostingController(rootView: developerServicesView)
                self.prepare(for: UIStoryboardSegue(identifier: "developerServices", source: self, destination: vc), sender: nil)

            case .profileManagement:
                let profileManagementView = ProfileManagementView(presentingViewController: self)
                let vc = UIHostingController(rootView: profileManagementView)
                self.prepare(for: UIStoryboardSegue(identifier: "profileManagement", source: self, destination: vc), sender: nil)

            case .certificateManagement:
                let certificateManagementView = CertificatesView(presentingViewController: self)
                let vc = UIHostingController(rootView: certificateManagementView)
                self.prepare(for: UIStoryboardSegue(identifier: "certificateManagement", source: self, destination: vc), sender: nil)
                
            case .backupAndRestore:
                let backupView = BackupAndRestoreView()
                let vc = UIHostingController(rootView: backupView)
                vc.view.backgroundColor = .settingsBackground
                vc.title = NSLocalizedString("Backup & Restore", comment: "")
                self.prepare(for: UIStoryboardSegue(identifier: "diagnostics", source: self, destination: vc), sender: nil)
                
            case .userCustomizations:
                let userCustomizationsView = UserCustomizationsView()
                let vc = UIHostingController(rootView: userCustomizationsView)
                vc.view.backgroundColor = .settingsBackground
                vc.title = NSLocalizedString("User Customizations", comment: "")
                self.prepare(for: UIStoryboardSegue(identifier: "diagnostics", source: self, destination: vc), sender: nil)
                
            case .refreshAttempts: break
            }
        
        case .diagnostics:
            let row = DiagnosticsRow.allCases[indexPath.row]
            switch row {
            case .developerOptions:
                let developerOptionsView = DeveloperOptionsView()
                let hostingController = UIHostingController(rootView: developerOptionsView)
                hostingController.view.backgroundColor = .settingsBackground
                hostingController.title = NSLocalizedString("Developer Options", comment: "")
                self.prepare(for: UIStoryboardSegue(identifier: "diagnostics", source: self, destination: hostingController), sender: nil)
            case .experimentalFeatures:
                let experimentalFeaturesView = ExperimentalFeaturesView()
                let hostingController = UIHostingController(rootView: experimentalFeaturesView)
                hostingController.view.backgroundColor = .settingsBackground
                hostingController.title = NSLocalizedString("Experimental Features", comment: "")
                self.prepare(for: UIStoryboardSegue(identifier: "diagnostics", source: self, destination: hostingController), sender: nil)
            }
            
            
        // case .account, .macDirtyCow: break
        }
        
        
        // deselect the row before returning (so that it doesn't look like stuck selected)
        tableView.deselectRow(at: indexPath, animated: true)
    }
}

#if !os(tvOS)
extension SettingsViewController: MFMailComposeViewControllerDelegate
{
    func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?)
    {
        if let error = error
        {
            let toastView = ToastView(error: error)
            toastView.show(in: self)
        }
        
        controller.dismiss(animated: true, completion: nil)
    }
}
#endif

extension SettingsViewController: UIGestureRecognizerDelegate
{
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool
    {
        return true
    }
}


