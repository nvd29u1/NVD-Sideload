import SwiftUI

/// Màn Đăng nhập (M3): email + mật khẩu, rồi 2FA (chọn phương thức + nhập mã).
/// Dùng NVDSignInUseCase — lỗi nào ra lỗi đó, ghi log [auth] trước khi hiện UI.
/// Nút đang tải dùng sóng Siri, không spinner. Đăng nhập xong lưu tài khoản
/// vào NVDStore ở tầng cha qua `onSignedIn`.
struct SignInView: View {
    var authService: NVDAppleAuthService? = NVDSideSignAuthAdapter.makeIfAvailable()
    var anisetteService: NVDAnisetteService? = NVDSideSignAnisetteAdapter.makeIfAvailable()
    var onSignedIn: (NVDAppleAccount) -> Void = { _ in }

    @State private var email = ""
    @State private var password = ""
    @State private var twoFactorCode = ""
    @State private var selectedMethod: NVD2FAMethod = .trustedDevice
    @State private var awaitingTwoFactor = false
    @State private var twoFactorMethods: [NVD2FAMethod] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    // UseCase giữ suốt màn đăng nhập — tạo mới ở bước nhập mã sẽ mất
    // trạng thái chờ 2FA (submit sẽ throw vì chưa tới bước 2FA).
    @State private var signInUseCase: NVDSignInUseCase?

    var body: some View {
        Form {
            Section("Apple ID") {
                BorderBeamView {
                    VStack(alignment: .leading, spacing: 12) {
                        TextField("Email", text: $email)
                            .keyboardType(.emailAddress)
                            .textContentType(.emailAddress)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                        SecureField("Mật khẩu", text: $password)
                            .textContentType(.password)
                    }
                    .padding(4)
                }
            }

            if awaitingTwoFactor {
                Section("Xác minh hai yếu tố") {
                    BorderBeamView {
                        VStack(alignment: .leading, spacing: 12) {
                            Picker("Nhận mã qua", selection: $selectedMethod) {
                                ForEach(twoFactorMethods, id: \.self) { method in
                                    Text(method.displayName).tag(method)
                                }
                            }
                            .pickerStyle(.segmented)
                            TextField("Mã xác minh (6 số)", text: $twoFactorCode)
                                .keyboardType(.numberPad)
                                .textContentType(.oneTimeCode)
                            SiriWaveButton(title: "Xác nhận mã", loadingTitle: "Đang xác nhận…",
                                           isLoading: isLoading) {
                                submitTwoFactorCode()
                            }
                        }
                        .padding(4)
                    }
                }
            } else {
                Section {
                    BorderBeamView {
                        SiriWaveButton(title: "Đăng nhập", loadingTitle: "Đang đăng nhập…",
                                       isLoading: isLoading) {
                            signIn()
                        }
                    }
                }
            }

            if let errorMessage {
                Section {
                    BorderBeamView {
                        Text(errorMessage).foregroundStyle(.red).font(.footnote)
                    }
                }
            }

            Section {
                BorderBeamView {
                    Text("Anisette tự động lấy từ server dự phòng. Mật khẩu chỉ dùng để đăng nhập, không lưu trong app.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Đăng nhập")
        .onAppear {
            if signInUseCase == nil {
                signInUseCase = NVDSignInUseCase(
                    authService: authService, anisetteService: anisetteService)
            }
        }
    }

    private func makeUseCase() -> NVDSignInUseCase {
        if let signInUseCase { return signInUseCase }
        let useCase = NVDSignInUseCase(authService: authService, anisetteService: anisetteService)
        signInUseCase = useCase
        return useCase
    }

    private func signIn() {
        guard !email.isEmpty, !password.isEmpty else {
            errorMessage = "Hãy nhập đủ email và mật khẩu."
            return
        }
        errorMessage = nil
        isLoading = true
        let useCase = makeUseCase()
        Task {
            do {
                let account = try await useCase.signIn(email: email, password: password)
                isLoading = false
                onSignedIn(account)
            } catch let error as NVDAuthError {
                isLoading = false
                if case .twoFactorRequired(let methods) = error {
                    twoFactorMethods = methods
                    if let first = methods.first { selectedMethod = first }
                    awaitingTwoFactor = true
                }
                errorMessage = error.userMessage
            } catch {
                isLoading = false
                errorMessage = "Đăng nhập thất bại: \(error.localizedDescription)"
            }
        }
    }

    private func submitTwoFactorCode() {
        guard !twoFactorCode.isEmpty else {
            errorMessage = "Hãy nhập mã xác minh."
            return
        }
        errorMessage = nil
        isLoading = true
        let useCase = makeUseCase()
        Task {
            do {
                let account = try await useCase.submitTwoFactorCode(twoFactorCode)
                isLoading = false
                onSignedIn(account)
            } catch let error as NVDAuthError {
                isLoading = false
                errorMessage = error.userMessage
            } catch {
                isLoading = false
                errorMessage = "Xác minh thất bại: \(error.localizedDescription)"
            }
        }
    }
}
