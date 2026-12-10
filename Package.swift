// swift-tools-version: 5.9
// NVD Sideload 2.0 — viết lại từ đầu. Không dùng lại code app cũ.
// NVDSideloadCore là lõi Foundation-only để test logic được cả trên Linux.
// App target (SwiftUI) nằm ở App/ và cần Xcode — thêm vào project Xcode ở M0 sau.
import PackageDescription

let package = Package(
    name: "NVDSideload",
    platforms: [
        .iOS(.v16),
        .macOS(.v13)
    ],
    products: [
        .library(name: "NVDSideloadCore", targets: ["NVDSideloadCore"])
    ],
    dependencies: [
        // ĐÃ NỐI ở M7 (đối chiếu symbol thật trong /tmp/m7-symbols.md):
        // - minimuxer: fork nvd29u1/minimuxer, nhánh nvd-heartbeat-fix,
        //   AGPL-3.0 — tunnel + pairing RP. Product "Minimuxer"
        //   (`import Minimuxer`), target "Minimuxer".
        // - SideSign: lekhanh9/SideSign, nhánh main (KHÔNG có nhánh master),
        //   GPL-3.0 — Anisette/auth/ký/cert. Product "SideSign"
        //   (`import SideSign`), target "SideSign".
        // CHÚ Ý: 2 package này CHỈ link vào app target trong Xcode project
        // (bước sau), KHÔNG thêm vào dependencies của NVDSideloadCore —
        // Core giữ Foundation-only để test logic được cả trên Linux.
        .package(url: "https://github.com/nvd29u1/minimuxer.git",
                 branch: "nvd-heartbeat-fix"),
        .package(url: "https://github.com/lekhanh9/SideSign.git",
                 branch: "main"),
    ],
    targets: [
        .target(
            name: "NVDSideloadCore",
            path: "Sources/NVDSideloadCore"
        ),
        .testTarget(
            name: "NVDSideloadCoreTests",
            dependencies: ["NVDSideloadCore"],
            path: "Tests/NVDSideloadCoreTests"
        )
    ]
)
