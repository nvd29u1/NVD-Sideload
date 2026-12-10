import SwiftUI

/// Cài đặt tài khoản (M3): 3 hàng Tên / Email / Loại CHỈ ĐỂ XEM — không sửa
/// tại chỗ (sửa đúng của build 9/10, plan §4.8). Chưa đăng nhập thì có nút
/// mở màn Đăng nhập; đăng nhập xong lưu tài khoản vào NVDStore.
struct AccountView: View {
    var account: NVDAppleAccount?
    var onSignedIn: (NVDAppleAccount) -> Void = { _ in }

    @State private var currentAccount: NVDAppleAccount?

    var body: some View {
        List {
            Section("Tài khoản đang đăng nhập") {
                BorderBeamView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let shown = currentAccount ?? account {
                            // Chỉ để xem — Text thuần, không ô nhập liệu.
                            HStack {
                                Text("Tên")
                                Spacer()
                                Text(shown.name).foregroundStyle(.secondary)
                            }
                            HStack {
                                Text("Email")
                                Spacer()
                                Text(shown.email).foregroundStyle(.secondary)
                            }
                            HStack {
                                Text("Loại")
                                Spacer()
                                Text(shown.isFreeAccount ? "Tài khoản miễn phí" : "Nhà phát triển")
                                    .foregroundStyle(.secondary)
                            }
                            HStack {
                                Text("Team ID")
                                Spacer()
                                Text(shown.teamID.isEmpty ? "—" : shown.teamID)
                                    .foregroundStyle(.secondary).font(.footnote).monospaced()
                            }
                        } else {
                            Text("Chưa đăng nhập tài khoản nào.")
                                .foregroundStyle(.secondary)
                            NavigationLink(destination: SignInView(onSignedIn: { signedIn in
                                currentAccount = signedIn
                                onSignedIn(signedIn)
                            })) {
                                Label("Đăng nhập Apple ID", systemImage: "person.crop.circle.badge.plus")
                            }
                        }
                    }
                    .padding(4)
                }
            }
            if currentAccount ?? account != nil {
                Section {
                    BorderBeamView {
                        NavigationLink(destination: SignInView(onSignedIn: { signedIn in
                            currentAccount = signedIn
                            onSignedIn(signedIn)
                        })) {
                            Label("Đổi tài khoản", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .padding(4)
                    }
                }
            }
        }
        .navigationTitle("Tài khoản")
    }
}
