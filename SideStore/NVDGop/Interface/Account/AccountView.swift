//
//  AccountView.swift
//  NVDAppleIDDownload
//
//  Created by 秋星桥 on 2024/7/11.
//

import ApplePackage
import SwiftUI

struct AccountView: View {
    @StateObject private var vm = AppStore.this
    @State private var addAccount = false
    @State private var selectedID: AppStore.UserAccount.ID?
    @State private var navigationPath = NavigationPath()

    var body: some View {
        #if os(macOS)
            macOSBody
        #else
            iOSBody
        #endif
    }

    #if os(macOS)
        private var macOSBody: some View {
            NavigationStack(path: $navigationPath) {
                Group {
                    if vm.accounts.isEmpty {
                        NVDContentUnavailableView(
                            "No Accounts",
                            systemImage: "person.crop.circle.badge.questionmark",
                            description: "Add an Apple ID to start downloading IPA packages."
                        ) {
                            SwiftUI.Button("Add Account") { addAccount.toggle() }
                        }
                        .padding()
                    } else {
                        accountsTable
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationDestination(for: AppStore.UserAccount.ID.self) { id in
                    AccountDetailView(accountId: id)
                }
                .navigationTitle("Accounts")
                .toolbar { macToolbar }
            }
            .sheet(isPresented: $addAccount) {
                AddAccountView()
                    .frame(minWidth: 480, idealWidth: 520, minHeight: 340, idealHeight: 380)
            }
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        }

        private var accountsTable: some View {
            Table(vm.accounts, selection: $selectedID) {
                TableColumn("Email") { account in
                    Text(account.account.email)
                        .redacted(reason: .placeholder, isEnabled: vm.demoMode)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .width(min: 240, ideal: 400, max: .infinity)

                TableColumn("Region") { account in
                    Text(account.account.store)
                }
                .width(min: 72, ideal: 88, max: 100)

                TableColumn("Storefront") { account in
                    Text(ApplePackage.Configuration.countryCode(for: account.account.store) ?? String(localized: "Unknown"))
                }
                .width(min: 56, ideal: 64, max: 80)

                TableColumn("") { account in
                    SwiftUI.Button {
                        navigationPath.append(account.id)
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .buttonStyle(.borderless)
                }
                .width(32)
            }
            .contextMenu(forSelectionType: AppStore.UserAccount.ID.self) { ids in
                if let id = ids.first {
                    SwiftUI.Button("View Details") {
                        navigationPath.append(id)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }

        private var footer: some View {
            HStack(spacing: 12) {
                Image(systemName: "lock.shield")
                    .font(.title3)
                Text("Accounts are stored securely in your Keychain and can be removed at any time from the detail view.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }

        @ToolbarContentBuilder
        private var macToolbar: some ToolbarContent {
            ToolbarItem(placement: .primaryAction) {
                SwiftUI.Button {
                    addAccount.toggle()
                } label: {
                    Label("Add Account", systemImage: "plus")
                }
            }
        }
    #endif

    #if !os(macOS)
        private var iOSBody: some View {
            NavigationStack(path: $navigationPath) {
                Group {
                    if vm.accounts.isEmpty {
                        NVDContentUnavailableView(
                            "No Accounts",
                            systemImage: "person.crop.circle.badge.questionmark",
                            description: "Add an Apple ID to start downloading IPA packages."
                        ) {
                            SwiftUI.Button("Add Account") { addAccount.toggle() }
                        }
                    } else {
                        SwiftUI.Form {
                            SwiftUI.Section {
                                ForEach(vm.accounts) { account in
                                    NavigationLink(value: account.id) {
                                        HStack {
                                            if vm.activeDownloadAccount?.id == account.id {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .foregroundStyle(Color.nvdDoomAccent)
                                            }
                                            Text(account.account.email)
                                                .redacted(reason: .placeholder, isEnabled: vm.demoMode)
                                            Spacer()
                                        }
                                        .badge(ApplePackage.Configuration.countryCode(for: account.account.store) ?? account.account.store)
                                    }
                                    .contextMenu {
                                        SwiftUI.Button {
                                            vm.selectDownloadAccount(id: account.id)
                                        } label: {
                                            Label("Dùng tài khoản này để tải", systemImage: "checkmark.circle")
                                        }
                                        SwiftUI.Button(role: .destructive) {
                                            vm.delete(id: account.id)
                                        } label: {
                                            Label("Xoá tài khoản", systemImage: "trash")
                                        }
                                    }
                                }
                                .onDelete { offsets in
                                    for offset in offsets {
                                        vm.delete(id: vm.accounts[offset].id)
                                    }
                                }
                            } header: {
                                Text("Apple IDs")
                            } footer: {
                                Text("Có thể đăng nhập nhiều tài khoản để tải IPA mã hoá từ App Store. Dấu tích là tài khoản đang dùng để tải; giữ lâu một tài khoản để chuyển hoặc xoá.")
                            }
                        }
                        .formStyle(.grouped)
                    }
                }
                .navigationDestination(for: AppStore.UserAccount.ID.self) { id in
                    AccountDetailView(accountId: id)
                }
                .navigationTitle("Accounts")
                .toolbar {
                    ToolbarItem {
                        SwiftUI.Button {
                            addAccount.toggle()
                        } label: {
                            Label("Add Account", systemImage: "plus")
                        }
                    }
                }
            }
            .sheet(isPresented: $addAccount) {
                NavigationStack {
                    AddAccountView()
                }
            }
        }
    #endif
}
