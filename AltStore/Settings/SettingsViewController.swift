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
        case techyThings
        case advancedSettings
        case anisette    // NVD Sideload 1.0 build 4: hang Anisette don gian (Tu dong/Tuy chon)
        case diagnostics    // diagnostics section, will be enabled on release builds only on swipe down with 3 fingers 3 times
        // case macDirtyCow
    }
    
    // NVD 1.2 build 23: 3 nhom Ky thuat / Cai dat nang cao / Chan doan
    // da an tu 1.0 build 4 (isSectionHidden ben duoi); toan bo hang +
    // man chi toi duoc tu cac nhom do da xoa sach (xem NOTES.md §40) nen
    // khong con enum hang nao o day nua. Section van giu nguyen vi
    // rawValue anh xa theo storyboard — xoa case se lech nhom Anisette.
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
        let appearance = UINavigationBarAppearance()
        // NVD Sideload 1.0 build 5: tieu de nav dung mau adaptive
        // (trang co dinh doc khong duoc o light mode — nen nav mac dinh sang).
        appearance.titleTextAttributes = [.foregroundColor: UIColor.nvdDoomText]
        appearance.largeTitleTextAttributes = [.foregroundColor: UIColor.nvdDoomText]
        navigationController?.navigationBar.standardAppearance = appearance
        navigationController?.navigationBar.scrollEdgeAppearance = appearance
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
        
        // NVD 1.2 build 21: gỡ nút đa tài khoản (person.2.circle)
        // ở góc phải — chưa có phương án cài 6 app bằng 2 Apple ID
        // trên cùng 1 thiết bị, chỉ giữ đăng nhập 1 tài khoản.
        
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
    
    // NVD 1.2 build 23: override prepare(for:) cu da xoa — no chi
    // xu ly 5 segue cua cac man chet (anisetteServers /
    // developerServices / profileManagement / certificateManagement /
    // diagnostics), khong con segue nao dung toi nua. Cac segue con
    // lai (showErrorLog tu toast, showRefreshAttempts khong dung)
    // khong can xu ly rieng.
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
        
        // NVD 1.2 build 23: 2 dong chu thich cu da xoa cung man Diagnostics.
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
    // tron cua ban goc. Tra ve nil cho hang khong co icon (hang xac minh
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
        case .anisette: return "server.rack"
        // NVD 1.2 build 23: nhom an khong co hang nao hien ra nen
        // khong co icon.
        default: return nil
        }
    }
    
    // NVD Sideload 1.0 build 3: the ho so len dau tab Cai dat — the Doom
    // (logo lon xanh + ten/Apple ID/team/trang thai chung chi), Beam chay
    // quanh vien the. Ban goc khong co the nay: bang Cai dat cua no chi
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
        // tach khoi dang chu xam cua ban goc.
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
            
        case .anisette:
            settingsHeaderFooterView.primaryLabel.text = NSLocalizedString("ANISETTE", comment: "")

        // NVD 1.2 build 23: nhom an khong co tieu de (0 hang, khong
        // hien header/footer).
        default: break
            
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
        // NVD Sideload 1.0 build 4: an het nhom Ky thuat (Techy Things),
        // Cai dat nang cao (Advanced Settings) va Chan doan (Diagnostics)
        // — anh bao khong dung den. Cac man van con trong binary nhung
        // khong vao duoc tu tab Cai dat; cai dat nao luong ky/gia han/
        // dang nhap doc thi giu mac dinh hop ly trong code (xem NOTES.md §8).
        switch section
        {
        case .techyThings, .advancedSettings, .diagnostics: return true
        default: return false
        }
    }
}

private extension SettingsViewController
{
    // NVD 1.2 build 21: gỡ mục đa tài khoản — showAccounts() và
    // showCurrentAccountDetail() đã xoá cùng nút person.2.circle.
    // Màn AccountsViewController / AccountAppsViewController vẫn
    // còn trong binary nhưng không còn đường nào vào được.
    // Đăng nhập 1 tài khoản (signIn) và hệ thống tài khoản giữ nguyên.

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
                // NVD 1.2 build 36: neo bong bong vao hang Anisette,
                // khong neo giua man hinh (mui ten chi sai len the
                // Tai khoan phia tren).
                let indexPath = IndexPath(row: 0, section: Section.anisette.rawValue)
                if let cell = self.tableView.cellForRow(at: indexPath)
                {
                    popoverController.sourceView = self.tableView
                    popoverController.sourceRect = cell.frame
                }
                else
                {
                    popoverController.sourceView = self.view
                    popoverController.sourceRect = CGRect(x: self.view.bounds.midX, y: self.view.bounds.midY, width: 0, height: 0)
                    popoverController.permittedArrowDirections = []
                }
            }
            self.present(alertController, animated: true)
        }
    }

    private func updateAnisetteRow()
    {
        // NVD 1.2 build 25: KHONG reloadRows (bang tinh + header tu ve
        // lam header "ANISETTE" de len icon/chu cua hang) — chi doi chu.
        let indexPath = IndexPath(row: 0, section: Section.anisette.rawValue)
        if let cell = self.tableView.cellForRow(at: indexPath)
        {
            cell.detailTextLabel?.text = NVDAnisetteSettings.modeDisplayString
            cell.setNeedsLayout()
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

    
    @IBAction func toggleDisableResponseCaching(_ sender: UISwitch)
    {
        UserDefaults.standard.responseCachingDisabled = sender.isOn
    }
    
    // NVD 1.2 build 23: clearCache() da xoa cung hang "Clear Cache"
    // cua nhom Ky thuat (man chet). Xoa cache that van chay qua
    // AppManager.shared.clearAppCache o cho khac, khong phu thuoc ham nay.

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
        return super.tableView(tableView, heightForRowAt: indexPath)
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
        return super.tableView(tableView, indentationLevelForRowAt: indexPath)
    }
    
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int
    {
        let section = Section.allCases[section]
        switch section
        {
        case _ where isSectionHidden(section): return 0
        case .signIn: return (self.activeTeam == nil) ? 1 : 0
        case .account: return (self.activeTeam == nil) ? 0 : (self.accountStatus == .completed ? 3 : 4)
        case .anisette: return 1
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
        
        let cell = super.tableView(tableView, cellForRowAt: indexPath)

        // NVD Sideload 1.0 build 3: gán style bo góc theo VỊ TRÍ HIỂN THỊ.
        // Style gán sẵn trong storyboard ăn theo thứ tự rawValue gốc nên
        // có thể lệch: hàng đầu hiển thị thành .middle (vuông góc), hàng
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
            // 1 the Doom co icon, khac han hang text tron cua ban goc.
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
            // NVD 1.2 build 9: cac dong Ten / Email / Loai chi de xem —
            // BO tap + BO dau > (truoc day cham vao mo nham man Tai khoan /
            // Them tai khoan). Chi nut + tren man Tai khoan moi them duoc
            // tai khoan.
            if indexPath.row <= 2 {
                cell.accessoryType = .none
                cell.selectionStyle = .none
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
        case .signIn, .account, .anisette:
            let headerView = tableView.dequeueReusableHeaderFooterView(withIdentifier: "HeaderFooterView") as! SettingsHeaderFooterView
            self.prepare(headerView, for: section, isHeader: true)
            return headerView
        // NVD 1.2 build 23: nhom an da bi case guard isSectionHidden
        // chan o tren; default nay chi de switch du exhaustive.
        default: return nil
        }
    }
    
    override func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView?
    {
        let section = Section.allCases[section]
        switch section
        {
        case _ where isSectionHidden(section): return nil
        case .signIn where self.activeTeam != nil: return nil
        // case .signIn, .techyThings, .macDirtyCow:
        case .signIn:
            let footerView = tableView.dequeueReusableHeaderFooterView(withIdentifier: "HeaderFooterView") as! SettingsHeaderFooterView
            self.prepare(footerView, for: section, isHeader: false)
            return footerView
            
        case .account, .anisette: return nil
        // NVD 1.2 build 23: nhu tren — default chi de switch du exhaustive.
        default: return nil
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
        case .signIn, .account, .anisette:
            let height = self.preferredHeight(for: self.prototypeHeaderFooterView, in: section, isHeader: true)
            return height
        default: return 1.0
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
        // case .signIn, .macDirtyCow:
        case .signIn:
            let height = self.preferredHeight(for: self.prototypeHeaderFooterView, in: section, isHeader: false)
            return height
            
        // NVD Sideload 1.0 build 3: khoang trong 16pt sau moi nhom (view nil
        // nen chi la khoang cach) — cac the nhom tach roi nhau, khac han
        // bang grouped dinh sat cua ban goc.
        case .account, .anisette: return 16.0
        default: return 1.0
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
                // NVD 1.2 build 9: dong Ten / Email / Loai chi de xem —
                // cham vao khong lam gi (truoc day mo nham man Tai khoan /
                // Them tai khoan).
                tableView.deselectRow(at: indexPath, animated: true)
            }
        case .anisette:
            self.presentAnisettePicker()

        // NVD 1.2 build 23: cac nhom Ky thuat / Cai dat nang cao /
        // Chan doan da an tu 1.0 build 4 (0 hang) — khong con case nao
        // o day; toan bo man chi toi duoc tu cac nhom do da xoa sach.
        default: break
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


