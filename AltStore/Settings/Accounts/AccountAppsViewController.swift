//
//  AccountAppsViewController.swift
//  AltStore
//
//  NVD 1.2 build 1: app do mot tai khoan ky — gia han rieng, doi tai
//  khoan ky, dat lam mac dinh.
//

import UIKit

final class AccountAppsViewController: UITableViewController {
    private let accountID: String
    private var apps: [InstalledApp] = []
    private var isDefaultAccount = false

    init(accountID: String) {
        self.accountID = accountID
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        let context = DatabaseManager.shared.viewContext
        let account = AccountManager.shared.account(self.accountID, in: context)
        self.title = account?.teams.first(where: { $0.isActiveTeam })?.name ?? account?.appleID ?? self.accountID
        self.navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: NSLocalizedString("Refresh All", comment: ""),
            style: .plain,
            target: self,
            action: #selector(refreshAll)
        )
        self.navigationItem.rightBarButtonItem?.tintColor = .altPrimary
        self.tableView.register(UITableViewCell.self, forCellReuseIdentifier: "AccountAppCell")
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        self.reloadApps()
    }

    private func reloadApps() {
        let context = DatabaseManager.shared.viewContext
        self.apps = AccountManager.shared.appsForAccount(self.accountID, in: context)
        self.isDefaultAccount = AccountManager.shared.defaultAccount(in: context)?.identifier == self.accountID
        self.tableView.reloadData()
    }

    @objc private func refreshAll() {
        guard !self.apps.isEmpty else { return }
        let group = AppManager.shared.refresh(self.apps, presentingViewController: self)
        group.completionHandler = { [weak self] results in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.reloadApps()
                let failures = results.values.compactMap { result -> Error? in
                    if case .failure(let error) = result, !(error is CancellationError) { return error }
                    return nil
                }
                if let failure = failures.first {
                    ToastView(error: failure).show(in: self)
                }
            }
        }
    }

    private func setAsDefault() {
        Task.detached {
            await DatabaseManager.shared.persistentContainer.performBackgroundTask { context in
                AccountManager.shared.setDefaultAccount(self.accountID, in: context)
                try? context.save()
            }
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.reloadApps()
                ToastView(text: NSLocalizedString("Account set as default.", comment: ""), detailText: nil).show(in: self)
            }
        }
    }

    private func changeSigningAccount(for app: InstalledApp) {
        let context = DatabaseManager.shared.viewContext
        let others = AccountManager.shared.listAccounts(in: context).filter { $0.identifier != self.accountID }
        guard !others.isEmpty else { return }
        let sheet = UIAlertController(
            title: NSLocalizedString("Change Signing Account", comment: ""),
            message: app.name,
            preferredStyle: .actionSheet
        )
        for other in others {
            sheet.addAction(UIAlertAction(title: other.appleID, style: .default) { [weak self] _ in
                self?.assignAndResign(app: app, toAccountID: other.identifier)
            })
        }
        sheet.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel))
        self.present(sheet, animated: true)
    }

    private func assignAndResign(app: InstalledApp, toAccountID newAccountID: String) {
        let bundleID = app.bundleIdentifier
        Task.detached {
            let assigned = await DatabaseManager.shared.persistentContainer.performBackgroundTask { context in
                let ok = AccountManager.shared.assignAccount(newAccountID, toAppWithBundleIdentifier: bundleID, in: context)
                if ok { try? context.save() }
                return ok
            }
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                guard assigned else {
                    ToastView(text: NSLocalizedString("Could not change the signing account.", comment: ""), detailText: nil).show(in: self)
                    return
                }
                // Lay lai app tren viewContext roi ky lai bang tai
                // khoan moi (AppManager.resign chay ngay sau assignAccount).
                let context = DatabaseManager.shared.viewContext
                let predicate = NSPredicate(format: "%K == %@", #keyPath(InstalledApp.bundleIdentifier), bundleID)
                guard let installedApp = InstalledApp.first(satisfying: predicate, in: context) else { return }
                AppManager.shared.resign(installedApp, presentingViewController: self) { [weak self] result in
                    DispatchQueue.main.async {
                        guard let self = self else { return }
                        self.reloadApps()
                        if case .failure(let error) = result {
                            ToastView(error: error).show(in: self)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Table view

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        // Row 0: nut "Dat lam mac dinh" (khi chua phai mac dinh);
        // cac row sau: danh sach app.
        self.apps.count + (self.isDefaultAccount ? 0 : 1)
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if !self.isDefaultAccount && indexPath.row == 0 {
            let cell = tableView.dequeueReusableCell(withIdentifier: "AccountAppCell", for: indexPath)
            var config = cell.defaultContentConfiguration()
            config.text = NSLocalizedString("Set as Default Account", comment: "")
            config.textProperties.color = .altPrimary
            cell.contentConfiguration = config
            cell.accessoryType = .none
            return cell
        }
        let app = self.apps[indexPath.row - (self.isDefaultAccount ? 0 : 1)]
        let cell = tableView.dequeueReusableCell(withIdentifier: "AccountAppCell", for: indexPath)
        var config = cell.defaultContentConfiguration()
        config.text = app.name
        config.secondaryText = app.bundleIdentifier
        cell.contentConfiguration = config
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if !self.isDefaultAccount && indexPath.row == 0 {
            self.setAsDefault()
            return
        }
        let app = self.apps[indexPath.row - (self.isDefaultAccount ? 0 : 1)]
        let sheet = UIAlertController(title: app.name, message: app.bundleIdentifier, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: NSLocalizedString("Refresh", comment: ""), style: .default) { [weak self] _ in
            guard let self = self else { return }
            let group = AppManager.shared.refresh([app], presentingViewController: self)
            group.completionHandler = { [weak self] results in
                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.reloadApps()
                    if case .failure(let error) = results[app.bundleIdentifier], !(error is CancellationError) {
                        ToastView(error: error).show(in: self)
                    }
                }
            }
        })
        sheet.addAction(UIAlertAction(title: NSLocalizedString("Change Signing Account", comment: ""), style: .default) { [weak self] _ in
            self?.changeSigningAccount(for: app)
        })
        sheet.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel))
        self.present(sheet, animated: true)
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard self.apps.isEmpty else { return nil }
        return NSLocalizedString("No apps signed by this account yet.", comment: "")
    }
}
