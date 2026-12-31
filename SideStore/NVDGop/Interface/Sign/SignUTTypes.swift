#if os(iOS)
import UniformTypeIdentifiers

extension UTType {
    static let signIPA = UTType(filenameExtension: "ipa") ?? .data
    static let signTIPA = UTType(filenameExtension: "tipa") ?? .data
    static let signP12 = UTType(filenameExtension: "p12") ?? .data
    static let signMobileProvision = UTType(filenameExtension: "mobileprovision") ?? .data
    static let signDEB = UTType(filenameExtension: "deb") ?? .data
    static let signDylib = UTType(filenameExtension: "dylib") ?? .data
}
#endif
