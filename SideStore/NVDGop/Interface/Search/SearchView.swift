//
//  SearchView.swift
//  NVDAppleIDDownload
//
//  Created by 秋星桥 on 2024/7/11.
//

import ApplePackage
import Kingfisher
import SwiftUI

/// Lets menu commands ask the search field to take focus. SearchView consumes
/// the request on its next appearance, or immediately if already visible, and
/// clears it — so the one-shot survives the view being recreated when the user
/// switches sidebar sections.
@MainActor
final class SearchFieldFocus: ObservableObject {
    static let shared = SearchFieldFocus()
    @Published var pending = false
    func requestFocus() {
        pending = true
    }
}

struct SearchView: View {
    @AppStorage("searchKey") var searchKey = ""
    @AppStorage("searchRegion") var searchRegion = "US"
    @FocusState var searchKeyFocused
    @StateObject private var searchFocus = SearchFieldFocus.shared
    @State private var searchType = EntityType.iPhone

    @State private var searching = false
    /// Toàn bộ 177 mã vùng (bảng tự viết, xem StoreRegionCatalog).
    let regionKeys = StoreRegionCatalog.all.map(\.code)

    @State private var searchError: String?
    #if DEBUG
        @AppStorage("searchResults") // reduce API calls
        var searchResult: [AppStore.AppPackage] = []
    #else
        @State private var searchResult: [AppStore.AppPackage] = []
    #endif

    @State private var navigationPath = NavigationPath()
    @StateObject private var vm = AppStore.this
    @Environment(\.horizontalSizeClass) var horizontalSizeClass

    var body: some View {
        #if os(iOS)
            NavigationStack(path: $navigationPath) {
                if #available(iOS 26.0, *) {
                    modernContent
                } else {
                    legacyContent
                }
            }
        #else
            NavigationStack(path: $navigationPath) {
                legacyContent
            }
        #endif
    }

    var searchTypePicker: some View {
        Picker(selection: $searchType) {
            ForEach(EntityType.allCases) { type in
                Text(type.rawValue).tag(type)
            }
        } label: {
            Label("Type", systemImage: searchType.iconName)
        }
        .onChange(of: searchType) { _ in
            searchResult = []
        }
    }

    /// Vùng ưa thích của người dùng (đặt trong Cài đặt), hiện đầu menu
    /// chọn vùng. Lọc mã lạ phòng khi bảng vùng đổi.
    var favoriteRegionKeys: [String] {
        vm.searchFavoriteRegions.filter { StoreRegionCatalog.region(for: $0) != nil }
    }

    func searchRegionView() -> some View {
        Menu {
            // Vùng ưa thích hiện riêng đầu menu (inline), rồi tới tất cả
            // 177 vùng trong menu con — đỡ phải cuộn dài mỗi lần đổi vùng.
            if !favoriteRegionKeys.isEmpty {
                buildPickView(
                    for: favoriteRegionKeys,
                ) {
                    Label("Vùng ưa thích", systemImage: "star.fill")
                }
                .pickerStyle(.inline)

                buildPickView(
                    for: regionKeys,
                ) {
                    Label("Tất cả vùng", systemImage: "globe")
                }
                .pickerStyle(.menu)
            } else {
                buildPickView(
                    for: regionKeys,
                ) {}
                    .pickerStyle(.inline)
            }
        } label: {
            Label(searchRegion, systemImage: "globe")
        }
        .onChange(of: searchRegion) { _ in
            searchResult = []
        }
    }

    @ToolbarContentBuilder
    var tools: some ToolbarContent {
        ToolbarItem(placement: .automatic) {
            Menu {
                searchTypePicker
                    .labelsHidden()
                    .pickerStyle(.inline)
            } label: {
                Label("Type", systemImage: searchType.iconName)
            }
            .menuIndicator(.hidden)
        }

        ToolbarItem(placement: .automatic) {
            searchRegionView()
                .menuIndicator(.hidden)
        }
    }

    var content: some View {
        SwiftUI.Form {
            if let searchError {
                SwiftUI.Section {
                    Text(searchError)
                        .foregroundStyle(.red)
                }
            }
            if searching || !searchResult.isEmpty {
                SwiftUI.Section(searching ? "Searching..." : "\(searchResult.count) Results") {
                    ForEach(searchResult) { item in
                        NavigationLink(value: ProductDestination(archive: item, region: searchRegion)) {
                            ArchivePreviewView(archive: item)
                        }
                    }
                    .transition(.opacity)
                }
                .transition(.opacity)
            }
        }
        .formStyle(.grouped)
        .animation(.spring, value: searchError)
        .navigationDestination(for: ProductDestination.self) { dest in
            ProductView(archive: dest.archive, region: dest.region, navigationPath: $navigationPath)
        }
        .navigationDestination(for: PackageManifest.self) { manifest in
            PackageView(pkg: manifest)
        }
        .animation(.spring, value: searchResult)
        .onAppear { consumePendingFocus() }
        .onChange(of: searchFocus.pending) { isPending in
            if isPending {
                consumePendingFocus()
            }
        }
    }

    /// Focuses the search field if a focus request is pending (e.g. after the
    /// ⌘F menu command on macOS), then clears the request.
    private func consumePendingFocus() {
        guard searchFocus.pending else { return }
        searchFocus.pending = false
        // Defer so the search field exists when focus is assigned, whether the
        // view was already visible or is appearing for the first time.
        DispatchQueue.main.async { searchKeyFocused = true }
    }

    func buildPickView(for keys: [String], @ViewBuilder label: () -> some View) -> some View {
        Picker(selection: $searchRegion) {
            ForEach(keys, id: \.self) { key in
                Text(StoreRegionCatalog.pickerLabel(for: key))
                    .tag(key)
            }
        } label: {
            label()
        }
    }

    func search() {
        searchKeyFocused = false
        searching = true
        searchError = nil
        logger.info("search: term=\(searchKey) region=\(searchRegion) type=\(searchType.rawValue)")
        let entityType = searchType
        Task {
            do {
                var result = try await ApplePackage.Searcher.search(
                    term: searchKey,
                    countryCode: searchRegion,
                    limit: 32,
                    entityType: entityType,
                )
                if let app = try? await ApplePackage.Lookup.lookup(
                    bundleID: searchKey,
                    countryCode: searchRegion,
                    entityType: entityType,
                ) {
                    result.insert(app, at: 0)
                }
                logger.info("search completed: \(result.count) results for term=\(searchKey)")
                await MainActor.run {
                    searching = false
                    searchResult = result.map { AppStore.AppPackage(software: $0, entityType: entityType) }
                    searchError = nil
                }
            } catch {
                logger.error("search failed: term=\(searchKey) error=\(error.localizedDescription)")
                await MainActor.run {
                    searching = false
                    searchResult = []
                    searchError = error.localizedDescription
                }
            }
        }
    }
}

struct ProductDestination: Hashable {
    let archive: AppStore.AppPackage
    let region: String
}

extension SearchView {
    var legacyContent: some View {
        content
            .searchable(text: $searchKey, prompt: "Keyword") {}
        #if os(macOS)
            .searchFocused($searchKeyFocused)
        #endif
            .onSubmit(of: .search) { search() }
            .navigationTitle("Search - \(searchRegion.uppercased())")
            .toolbar { tools }
    }
}

// MARK: - Liquid Glass

#if os(iOS)
    @available(iOS 26.0, *)
    extension SearchView {
        var modernContent: some View {
            content
                .searchable(text: $searchKey, placement: searchablePlacement, prompt: "Keyword")
                .onSubmit(of: .search) { search() }
                .toolbarVisibility(navigationBarVisibility, for: .navigationBar)
                .navigationTitle(Text("Search - \(searchRegion.uppercased())"))
                .toolbar {
                    if navigationBarVisibility != .hidden {
                        tools
                    }
                }
                .safeAreaBar(edge: .top) {
                    if navigationBarVisibility == .hidden {
                        VStack(spacing: 8) {
                            // Ô TÌM KIẾM THẬT trên iPhone compact (build 13):
                            // `.searchable` với placement automatic chỉ hiện
                            // trong navigation bar — mà nav bar đang ẩn trên
                            // compact nên không còn chỗ nào để gõ (bản 12
                            // trống trơn, chỉ còn 2 pill loại/vùng). Ô này
                            // bind thẳng `$searchKey`, Enter/bấm Tìm là chạy
                            // `search()` như `.searchable` trước đây.
                            HStack(spacing: 8) {
                                Image(systemName: "magnifyingglass")
                                    .foregroundStyle(.secondary)
                                TextField("Tìm tên app hoặc Bundle ID", text: $searchKey)
                                    .focused($searchKeyFocused)
                                    .submitLabel(.search)
                                    .autocorrectionDisabled()
                                    .textInputAutocapitalization(.never)
                                    .onSubmit { search() }
                                if !searchKey.isEmpty {
                                    SwiftUI.Button {
                                        searchKey = ""
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                SwiftUI.Button("Tìm") { search() }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                            }
                            .padding(8)
                            .background(.bar, in: RoundedRectangle(cornerRadius: 10))
                            HStack {
                                Menu {
                                    searchTypePicker
                                } label: {
                                    Label(searchType.rawValue, systemImage: searchType.iconName)
                                }
                                .buttonStyle(.glass)

                                Spacer()

                                searchRegionView()
                                    .buttonStyle(.glass)
                            }
                        }
                        .padding([.bottom, .horizontal])
                    }
                }
                .animation(.spring, value: searchResult)
                .animation(.spring, value: searching)
        }

        var navigationBarVisibility: Visibility {
            switch horizontalSizeClass {
            case .compact:
                .hidden
            default:
                .automatic
            }
        }

        var searchablePlacement: SearchFieldPlacement {
            switch horizontalSizeClass {
            case .compact:
                .automatic
            default:
                .toolbar
            }
        }
    }
#endif

#if DEBUG
    private typealias AppPackages = [AppStore.AppPackage]
    extension AppPackages: @retroactive RawRepresentable {
        public init?(rawValue: String) {
            guard
                let data = rawValue.data(using: .utf8),
                let decoded = try? JSONDecoder().decode([AppStore.AppPackage].self, from: data)
            else { return nil }

            self = decoded
        }

        public var rawValue: String {
            guard let data = try? JSONEncoder().encode(self),
                  let rawValue = String(data: data, encoding: .utf8)
            else { return "" }

            return rawValue
        }
    }
#endif

extension ApplePackage.EntityType {
    var iconName: String {
        switch self {
        case .iPhone:
            "iphone"
        case .iPad:
            "ipad"
        case .appleTV:
            "appletv"
        }
    }
}
