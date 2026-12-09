//
//  PairingFileManager.swift
//  SideStore
//
//  Created by Magesh K on 17/06/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import Foundation
import UniformTypeIdentifiers
import MinimuxerCommon

public struct PairingFileMetadata: Sendable {
    public let exists: Bool
    public let size: Int64
    public let creationDate: Date?
    public let modificationDate: Date?
}

// NVD Sideload 1.0 build 10: loi tieng Viet khi tep ghep noi thieu ca
// 2 bo chung chi (Lockdown + Remote Pairing) — khong hien nguyen van
// tieng Anh cua parser cho nguoi dung (ManagementView hien
// error.localizedDescription trong alert "Khong nhap duoc tep ghep noi").
enum NVDPairingImportError: LocalizedError {
    case bothProtocolsIncomplete(lockdownMissing: [String], rpMissing: [String])

    var errorDescription: String? {
        switch self {
        case .bothProtocolsIncomplete(let lockdownMissing, let rpMissing):
            return "Tệp ghép nối không đầy đủ: thiếu chứng chỉ Lockdown (\(lockdownMissing.joined(separator: ", "))) và Remote Pairing (\(rpMissing.joined(separator: ", "))). Hãy dùng tệp ghép nối do máy tính tạo ra."
        }
    }
}

final class PairingFileManager: NSObject {
    static let shared = PairingFileManager()

    static var supportedContentTypes: [UTType] {
        var types = AppConstants.Pairing.supportedExtensions.compactMap { UTType(filenameExtension: $0) }
        // NVD Sideload 1.0 build 8 (du phong): neu tra cuu theo extension
        // that bai, dung truc tiep identifier da khai bao trong Info.plist
        // (UTExportedTypeDeclarations) de file .mobiledevicepairing khong
        // bi mo trong picker.
        if let pairingType = UTType("org.nvdsideload.mobiledevicepairing"), !types.contains(pairingType) {
            types.append(pairingType)
        }
        types.append(contentsOf: [.propertyList, .xml])
        return types
    }

    var activeProtocol: PairingProtocol {
        minimuxerPairingProtocol()
    }

    var persistedActiveProtocol: PairingProtocol? {
        get { UserDefaults.standard.activePairingProtocol }
        set { UserDefaults.standard.activePairingProtocol = newValue }
    }

    var preferredProtocol: PairingProtocol? {
        get { UserDefaults.standard.preferredPairingProtocol }
        set { UserDefaults.standard.preferredPairingProtocol = newValue }
    }

    nonisolated func pairingFileURL(for mode: PairingProtocol) -> URL {
        let fileName = mode == .rppairing ? AppConstants.Pairing.remotePairingFileName : AppConstants.Pairing.lockdownPairingFileName
        return FileManager.default.documentsDirectory.appendingPathComponent(fileName)
    }

    nonisolated func hasPairingFile(for mode: PairingProtocol) -> Bool {
        return FileManager.default.fileExists(atPath: pairingFileURL(for: mode).path)
    }

    nonisolated func hasPairingFile() -> Bool {
        guard !UserDefaults.standard.isPairingReset else { return false }
        if let target = preferredProtocol, hasPairingFile(for: target) {
            return true
        }
        if let mode = persistedActiveProtocol, hasPairingFile(for: mode) {
            return true
        }
        // NVD 1.2 build 3 (muc 2): nhu fetchPairingFile() — file da luu
        // phai duoc nhan lai ca khi chua co co giao thuc.
        if hasPairingFile(for: .rppairing) || hasPairingFile(for: .lockdown) {
            return true
        }
        let legacyURL = FileManager.default.documentsDirectory.appendingPathComponent(AppConstants.Pairing.legacyPairingFileName)
        return FileManager.default.fileExists(atPath: legacyURL.path)
    }

    nonisolated func metadata(for mode: PairingProtocol) -> PairingFileMetadata {
        let fileURL = pairingFileURL(for: mode)
        let path = fileURL.path
        let fm = FileManager.default
        guard fm.fileExists(atPath: path) else {
            return PairingFileMetadata(exists: false, size: 0, creationDate: nil, modificationDate: nil)
        }
        let attrs = (try? fm.attributesOfItem(atPath: path)) ?? [:]
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let creation = (attrs[.creationDate] as? Date) ?? (attrs[.modificationDate] as? Date)
        let mod = attrs[.modificationDate] as? Date
        return PairingFileMetadata(exists: true, size: size, creationDate: creation, modificationDate: mod)
    }

    nonisolated func fetchPairingFile(for mode: PairingProtocol) -> String? {
        let fileURL = pairingFileURL(for: mode)
        let fm = FileManager.default
        if fm.fileExists(atPath: fileURL.path),
           let contents = try? String(contentsOf: fileURL), !contents.isEmpty 
        {
            return contents
        }
        return nil
    }

    nonisolated func fetchPairingFile(preferred: PairingProtocol? = nil) -> String? {
        guard !UserDefaults.standard.isPairingReset else { return nil }
        let targetPreferred = preferred ?? preferredProtocol
        if let targetPreferred, let contents = fetchPairingFile(for: targetPreferred) {
            return contents
        }
        if let persisted = persistedActiveProtocol {
            return fetchPairingFile(for: persisted)
        }
        // NVD 1.2 build 3 (muc 2): fallback — thu het ten file chuan de
        // file da luu (vd file RP do tu ghep doi build 15 tao ra truoc
        // khi co co giao thuc) duoc nhan lai ngay khi mo app. Tim thay
        // thi gan lai co de lan mo sau tim thang.
        for mode in [PairingProtocol.rppairing, .lockdown] {
            if let contents = fetchPairingFile(for: mode) {
                persistedActiveProtocol = mode
                return contents
            }
        }
        let legacyURL = FileManager.default.documentsDirectory.appendingPathComponent(AppConstants.Pairing.legacyPairingFileName)
        if FileManager.default.fileExists(atPath: legacyURL.path),
           let contents = try? String(contentsOf: legacyURL), !contents.isEmpty {
            if let parsed = try? parse(content: contents) {
                persistedActiveProtocol = parsed.mode
            }
            return contents
        }
        return nil
    }
    
    @discardableResult
    nonisolated func parse(content: String, preferred: PairingProtocol? = nil) throws -> any PairingFile {
        // NVD Sideload 1.0 build 10: file ghep noi kieu SideStore moi gop
        // ca 2 bo chung chi (Remote Pairing + Lockdown) trong mot file.
        // Parser khong co preferred se throw ambiguous thay vi tu chon
        // (PairingFile.swift:129) — app phai tu xu ly: thu Lockdown
        // truoc (chay ca iOS 16 lan 27; duong discovery/override-rescue
        // xay tren Lockdown; file nay ve goc la file Lockdown co kem
        // them chung chi RP), neu thieu khoa thi thu rppairing. Chi bao
        // loi (tieng Viet) khi ca 2 deu thieu khoa. Dat o day — diem
        // chung cua moi duong nhap (tab Quan ly, Cau hinh ket noi,
        // Onboarding, Quan ly tep ghep noi, deep link) — nen tat ca
        // deu huong. Nguoi goi truyen preferred cu the thi giu nguyen.
        if let preferred {
            return try PairingFileParser.parse(content: content, preferred: preferred)
        }
        do {
            return try PairingFileParser.parse(content: content, preferred: nil)
        } catch let error as PairingError {
            guard case .ambiguous = error else { throw error }
            do {
                return try PairingFileParser.parse(content: content, preferred: .lockdown)
            } catch let lockdownError as PairingError {
                guard case .incomplete(_, let lockdownMissing) = lockdownError else { throw lockdownError }
                do {
                    return try PairingFileParser.parse(content: content, preferred: .rppairing)
                } catch let rpError as PairingError {
                    guard case .incomplete(_, let rpMissing) = rpError else { throw rpError }
                    throw NVDPairingImportError.bothProtocolsIncomplete(lockdownMissing: lockdownMissing, rpMissing: rpMissing)
                }
            }
        }
    }

    @discardableResult
    func savePairingFile(contents: String, preferred: PairingProtocol? = nil) throws -> any PairingFile {
        let parsed = try parse(content: contents, preferred: preferred)
        let destinationURL = pairingFileURL(for: parsed.mode)
        let fm = FileManager.default
        if fm.fileExists(atPath: destinationURL.path) {
            try? fm.removeItem(at: destinationURL)
        }
        try contents.write(to: destinationURL, atomically: true, encoding: .utf8)
        debugLog("[PairingFile] Saved \(parsed.mode.rawValue) pairing file to: \(destinationURL.path)")
        UserDefaults.standard.isPairingReset = false
        return parsed
    }

    func inspectPairingFile(from url: URL) throws -> (content: String, file: any PairingFile) {
        let isSecured = url.startAccessingSecurityScopedResource()
        defer {
            if isSecured {
                url.stopAccessingSecurityScopedResource()
            }
        }
        let data = try Data(contentsOf: url)
        guard let content = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        let parsed = try parse(content: content, preferred: nil)
        return (content, parsed)
    }

    func importPairingFile(from url: URL, preferred: PairingProtocol? = nil) throws {
        let (content, _) = try inspectPairingFile(from: url)
        let parsed = try savePairingFile(contents: content, preferred: preferred)
        persistedActiveProtocol = parsed.mode
    }

    func deletePairingFile(for mode: PairingProtocol) {
        let fileURL = pairingFileURL(for: mode)
        let fm = FileManager.default
        if fm.fileExists(atPath: fileURL.path) {
            try? fm.removeItem(at: fileURL)
            debugLog("[PairingFile] Deleted \(mode.rawValue) pairing file: \(fileURL.path)")
        }
        if mode == persistedActiveProtocol {
            persistedActiveProtocol = nil
        }
    }

    func resetAllPairingFiles() {
        let fm = FileManager.default
        let files = [
            AppConstants.Pairing.lockdownPairingFileName,
            AppConstants.Pairing.remotePairingFileName,
            AppConstants.Pairing.legacyPairingFileName
        ]
        for name in files {
            let path = fm.documentsDirectory.appendingPathComponent(name)
            if fm.fileExists(atPath: path.path) {
                try? fm.removeItem(at: path)
            }
        }
        UserDefaults.standard.isPairingReset = true
        persistedActiveProtocol = nil
        debugLog("[PairingFile] Reset all pairing files.")
    }
}
