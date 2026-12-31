// swift-tools-version:5.3
import PackageDescription
let package = Package(
    name: "openssl-ap",
    products: [.library(name: "OpenSSLAP", targets: ["OpenSSLAP"])],
    targets: [
        .target(name: "OpenSSLAP", dependencies: ["libssl"], path: "Source/OpenSSLAP"),
        .binaryTarget(name: "libssl", url: "https://github.com/Lakr233/openssl-spm/releases/download/storage.4.1.1/libssl.xcframework.zip", checksum: "672f935fff4bb207aafe3e39d1c6acb4d5e0e3f6ed8fd188918e91b84df8c58b"),
    ]
)
