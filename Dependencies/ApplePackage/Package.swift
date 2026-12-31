// swift-tools-version: 6.2
import PackageDescription
let package = Package(
    name: "ApplePackage",
    platforms: [.iOS(.v15), .macCatalyst(.v15), .macOS(.v11), .tvOS(.v15), .visionOS(.v1)],
    products: [.library(name: "ApplePackage", targets: ["ApplePackage"])],
    dependencies: [
        .package(path: "../openssl-ap"),
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", .upToNextMajor(from: "0.9.0")),
        .package(url: "https://github.com/swift-server/async-http-client.git", from: "1.9.0"),
        .package(url: "https://github.com/apple/swift-collections.git", from: "1.2.1"),
        .package(url: "https://github.com/apple/swift-log.git", from: "1.5.0"),
    ],
    targets: [
        .target(name: "CApplePackage", publicHeadersPath: "include"),
        .target(
            name: "ApplePackage",
            dependencies: [
                .target(name: "CApplePackage"),
                .product(name: "OpenSSLAP", package: "openssl-ap"),
                .product(name: "ZIPFoundation", package: "ZIPFoundation"),
                .product(name: "AsyncHTTPClient", package: "async-http-client"),
                .product(name: "Collections", package: "swift-collections"),
                .product(name: "Logging", package: "swift-log"),
            ],
            resources: [.process("SAP/Resources")]
        ),
    ],
    swiftLanguageModes: [.v6]
)
