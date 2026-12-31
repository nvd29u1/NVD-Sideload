//
//  AddAccountView.swift
//  NVDAppleIDDownload
//
//  Created by 秋星桥 on 2024/7/11.
//

import ApplePackage
import ButtonKit
import SwiftUI

struct AddAccountView: View {
    @StateObject private var vm = AppStore.this
    @Environment(\.dismiss) private var dismiss

    @State private var email: String = ""
    @State private var password: String = ""
    @State private var isPasswordHidden = true

    @State private var codeRequired: Bool = false
    @State private var code: String = ""

    @State private var authenticator: ApplePackage.Authenticator?
    @State private var isAuthenticating = false
    @State private var error: Error?

    var body: some View {
        SwiftUI.Form {
            SwiftUI.Section {
                TextField("Email (Apple ID)", text: $email)
                #if os(iOS)
                    .disableAutocorrection(true)
                    .autocapitalization(.none)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                #endif
                if isPasswordHidden {
                    SecureField("Password", text: $password)
                    #if os(iOS)
                        .textContentType(.password)
                    #endif
                } else {
                    TextField(text: $password) {
                        Text("Password")
                            .font(.body)
                    }
                    #if os(iOS)
                    .disableAutocorrection(true)
                    .autocapitalization(.none)
                    .textContentType(.password)
                    #endif
                    .font(.body.monospaced())
                }
            } header: {
                HStack {
                    Text("Apple ID")
                    Spacer()
                    SwiftUI.Button(isPasswordHidden ? "Show Password" : "Hide Password") {
                        isPasswordHidden.toggle()
                    }
                    .disabled(password.isEmpty)
                }
            } footer: {
                Text("Your account is saved in your Keychain and will be synced across devices with the same iCloud account signed in.")
            }
            if codeRequired {
                SwiftUI.Section {
                    TextField("2FA Code (Optional)", text: $code)
                    #if os(iOS)
                        .disableAutocorrection(true)
                        .autocapitalization(.none)
                        .keyboardType(.numberPad)
                    #endif
                } header: {
                    Text("2FA Code")
                } footer: {
                    Text("Although the 2FA code is marked as optional, it's because we don't know if you have it enabled or just entered an incorrect password. Provide it if you have 2FA enabled.\n\nhttps://support.apple.com/102606")
                }
                .transition(.opacity)
            }
            SwiftUI.Section {
                AsyncButton {
                    isAuthenticating = true
                    defer { isAuthenticating = false }
                    logger.info("starting authentication for user")
                    do {
#if os(iOS)
                        // 2.1 build 20: đăng nhập bằng hệ iPadn (runtime SAP
                        // trên máy + URLSession), không tạo session fork nữa.
                        _ = try await vm.authenticateIPadn(email: email, password: password, code: code)
#else
                        let session: ApplePackage.Authenticator
                        if let authenticator {
                            session = authenticator
                        } else {
                            session = try await ApplePackage.Authenticator()
                            authenticator = session
                        }
                        _ = try await vm.authenticate(email: email, password: password, code: code, using: session)
#endif
                        logger.info("authentication successful for user")
                        dismiss()
                    } catch {
                        logger.error("authentication failed: \(error.localizedDescription)")
                        self.error = error
                        if case ApplePackage.AuthenticationError.verificationCodeRequired = error {
                            codeRequired = true
                        }
                        throw error
                    }
                } label: {
                    Text("Authenticate")
                }
                .disabledWhenLoading()
                .disabled(email.isEmpty || password.isEmpty)
            } footer: {
                if let error {
                    Text(error.localizedDescription)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                        .transition(.opacity)
                }
            }
        }
        .disabled(isAuthenticating)
        .formStyle(.grouped)
        .animation(.spring, value: codeRequired)
        // Đợt 5, build 17: closure 0 tham số chỉ khớp overload
        // onChange(of:initial:) của iOS 17+ — thêm `_ in` để dùng
        // overload 1 tham số có từ iOS 14 (CI run 45615578760).
        .onChange(of: email) { _ in resetAuthentication() }
        .onChange(of: password) { _ in resetAuthentication() }
        #if os(iOS)
            .listStyle(.insetGrouped)
            .navigationBarTitleDisplayMode(.inline)
        #endif
            .navigationTitle("Add Account")
            .onAppear { prefillFromSideloadAccount() }
    }

    /// NVD Sideload build 48: dien san Apple ID da dang nhap Sideload
    /// (Keychain cua Sideload) de khoi go lai. Chi dung chung thong
    /// tin tai khoan: phien store SAP dang nhap rieng khi bam
    /// Authenticate, khong dang nhap dong thoi hai he, tranh da
    /// phien kieu -29004. Khong tu dang nhap san.
    private func prefillFromSideloadAccount() {
        guard email.isEmpty, password.isEmpty,
              let savedEmail = Keychain.shared.appleIDEmailAddress, !savedEmail.isEmpty,
              !vm.accounts.contains(where: { $0.account.email.caseInsensitiveCompare(savedEmail) == .orderedSame })
        else { return }
        email = savedEmail
        password = Keychain.shared.appleIDPassword ?? ""
    }

    private func resetAuthentication() {
        authenticator = nil
        codeRequired = false
        code = ""
        error = nil
    }
}
