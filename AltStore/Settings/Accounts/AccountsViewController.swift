//
//  AccountsViewController.swift
//  AltStore
//
//  NVD 1.2 build 1: danh sach tai khoan Apple (da tai khoan).
//  Moi app nho tai khoan da ky no; gia han tung tai khoan rieng nen mot
//  tai khoan loi khong anh huong tai khoan khac. Tai khoan mac dinh chi
//  dung cho app cai moi.
//

import UIKit

final class AccountsViewController: UITableViewController {
    private var accounts: [Account] = []
    private var defaultAccountID: String?

    override func viewDidLoad() {
        super.viewDidLoad()
        self.title = NSLocalizedString("Accounts", comment: "")
        self.navigationItem.rightBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .add,
            target: self,
            action: #selector(addAccount)
        )
        self.tableView.register(UITableViewCell.self, forCellReuseIdentifier: "AccountCell")
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        self.reloadAccounts()
    }

    private func reloadAccounts() {
        let context = DatabaseManager.shared.viewContext
        self.accounts = AccountManager.shared.listAccounts(in: context)
        self.defaultAccountID = AccountManager.shared.defaultAccount(in: context)?.identifier
        self.tableView.reloadData()
    }

    @objc private func addAccount() {
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            do {
                // Dang nhap tai khoan moi; tai khoan dau tien tu thanh
                // mac dinh, tai khoan sau giu mac dinh cu (xem
                // SignInOperation.shouldMakeDefault).
                _ = try await AuthManager.shared.signIn(presentingViewController: self)
            } catch is CancellationError {
                // Nguoi dung huy — khong lam gi.
            } catch {
                ToastView(error: error).show(in: self)
            }
            self.reloadAccounts()
        }
    }

    // MARK: - Table view

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        self.accounts.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "AccountCell", for: indexPath)
        let account = self.accounts[indexPath.row]
        let context = DatabaseManager.shared.viewContext
        let appCount = AccountManager.shared.appsForAccount(account.identifier, in: context).count
        let teamName = account.teams.first(where: { $0.isActiveTeam })?.name ?? account.teams.first?.name

        var config = cell.defaultContentConfiguration()
        config.text = teamName ?? account.appleID
        var detail = account.appleID
        if appCount > 0 {
            detail += " • \(appCount) app"
        }
        if account.identifier == self.defaultAccountID {
            detail += " • " + NSLocalizedString("Default", comment: "")
        }
        config.secondaryText = detail
        cell.contentConfiguration = config
        cell.accessoryType = .disclosureIndicator
        cell.tintColor = .altPrimary
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let account = self.accounts[indexPath.row]
        let controller = AccountAppsViewController(accountID: account.identifier)
        self.navigationController?.pushViewController(controller, animated: true)
    }

    override func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let account = self.accounts[indexPath.row]
        let deleteAction = UIContextualAction(style: .destructive, title: NSLocalizedString("Delete", comment: "")) { [weak self] _, _, completion in
            guard let self = self else { return }
            let alert = UIAlertController(
                title: NSLocalizedString("Delete Account", comment: ""),
                message: String(format: NSLocalizedString("Delete account %@? Apps signed by this account will not refresh until the account is added again.", comment: ""), account.appleID),
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: NSLocalizedString("Cancel", comment: ""), style: .cancel) { _ in completion(false) })
            alert.addAction(UIAlertAction(title: NSLocalizedString("Delete", comment: ""), style: .destructive) { _ in
                Task.detached {
                    try? await DatabaseManager.shared.persistentContainer.performBackgroundTask { context in
                        try AccountManager.shared.deleteAccount(account.identifier, in: context)
                    }
                    await MainActor.run { [weak self] in
                        self?.reloadAccounts()
                        completion(true)
                    }
                }
            })
            self.present(alert, animated: true)
        }
        return UISwipeActionsConfiguration(actions: [deleteAction])
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        NSLocalizedString("Each app remembers the account that signed it. Accounts refresh independently — a problem with one account does not affect the others.", comment: "")
    }
}
