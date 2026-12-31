//
//  NVDGopTabs.swift
//  NVD Sideload build 48: goc hai tab cay tu NVDAppleIDDownload.
//  - Tab Ky .p12: SignRootView (loi C SayoSign) + environment object
//    nhu app goc cap o WindowGroup.
//  - Tab Tai IPA: cac man Tim kiem / Luot tai / Tai khoan / Da mua /
//    Dang theo doi / Cai dat cua app goc, chuyen muc bang thanh nut
//    trong tab (khong long TabView hai thanh tab chong nhau).
//  MainTab/MainTabSelection giu nguyen ten de ma cay (PackageView nut
//  "Mo tab Ky IPA") dung tiep; doi muc thi bao TabBarController chuyen
//  tab that cua Sideload.
//

#if os(iOS)
    import SwiftUI

    enum MainTab: Hashable {
        case accounts
        case search
        case downloads
        case sign
        case purchased
        case watchlist
        case settings
    }

    @MainActor
    final class MainTabSelection: ObservableObject {
        static let shared = MainTabSelection()
        @Published var tab = MainTab.downloads {
            didSet {
                NotificationCenter.default.post(name: .nvdGopSelectTab, object: tab)
            }
        }
    }

    extension Notification.Name {
        /// Ma cay yeu cau chuyen tab that (object la MainTab).
        static let nvdGopSelectTab = Notification.Name("NVDGopSelectTab")
    }

    struct NVDSignTabRootView: View {
        var body: some View {
            SignRootView()
                .environmentObject(SignAppState.shared)
                .environmentObject(CertificateImportCoordinator.shared)
        }
    }

    struct NVDDownloadTabRootView: View {
        @StateObject private var selection = MainTabSelection.shared
        @StateObject private var downloads = Downloads.this

        private struct Section: Identifiable {
            let tab: MainTab
            let title: String
            let systemImage: String
            var id: MainTab { tab }
        }

        private let sections: [Section] = [
            Section(tab: .search, title: "Tìm kiếm", systemImage: "magnifyingglass"),
            Section(tab: .downloads, title: "Lượt tải", systemImage: "arrow.down.circle"),
            Section(tab: .accounts, title: "Tài khoản", systemImage: "person"),
            Section(tab: .purchased, title: "Đã mua", systemImage: "bag"),
            Section(tab: .watchlist, title: "Đang theo dõi", systemImage: "eye"),
        ]

        var body: some View {
            VStack(spacing: 0) {
                sectionBar
                Group {
                    switch selection.tab {
                    case .search:
                        SearchView()
                    case .accounts:
                        AccountView()
                    case .purchased:
                        PurchasedView()
                    case .watchlist:
                        WatchlistView()
                    default:
                        DownloadView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color.nvdDoomBackground.ignoresSafeArea())
            .tint(Color.nvdDoomAccent)
            .onAppear {
                if selection.tab == .sign || selection.tab == .settings { selection.tab = .downloads }
            }
        }

        private var sectionBar: some View {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(sections) { section in
                        SwiftUI.Button {
                            selection.tab = section.tab
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: section.systemImage)
                                Text(section.title)
                                if section.tab == .downloads, downloads.runningTaskCount > 0 {
                                    Text("\(downloads.runningTaskCount)")
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.nvdDoomAccent.opacity(0.2))
                                        .clipShape(Capsule())
                                }
                            }
                            .font(.subheadline.weight(selection.tab == section.tab ? .semibold : .regular))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                selection.tab == section.tab
                                    ? Color.nvdDoomAccent.opacity(0.18)
                                    : Color.nvdDoomSilver.opacity(0.18)
                            )
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
        }
    }
#endif
