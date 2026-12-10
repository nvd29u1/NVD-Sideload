//
//  PairingFileManagementViewModel.swift
//  NVD Sideload
//
//  Created by Magesh K on 20/09/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import Foundation
import UIKit
import SwiftUI
import Combine
import MinimuxerCommon

@MainActor
public final class PairingFileManagementViewModel: ObservableObject {
    public enum ActiveAlert: Identifiable {
        case deleteConfirmation(PairingProtocol)
        case resetConfirmation
        case resetCompleted
        case error(String)

        public var id: String {
            switch self {
            case .deleteConfirmation(let p): return "delete_\(p.rawValue)"
            case .resetConfirmation: return "reset"
            case .resetCompleted: return "resetCompleted"
            case .importError(let msg): return "importError_\(msg)"
            }
        }
    }

    @Published public var activeProtocol: PairingProtocol = .unknown
    @Published public var preferredProtocol: PairingProtocol? = nil
    @Published public var isGlobalHideActive: Bool = true
    @Published public var revealedFieldKeys: Set<String> = []
    @Published public var activeAlert: ActiveAlert? = nil
    @Published public var isActivating: Bool = false

    public let supportedProtocols: [PairingProtocol] = [.lockdown, .rppairing]


    public init() {
        refresh()
    }

    public func refresh() {
        activeProtocol = PairingFileManager.shared.activeProtocol
        preferredProtocol = PairingFileManager.shared.preferredProtocol
    }

    public func toggleGlobalHide() {
        isGlobalHideActive.toggle()
        if isGlobalHideActive {
            revealedFieldKeys.removeAll()
        }
    }

    public func toggleReveal(for fieldKey: String) {
        if revealedFieldKeys.contains(fieldKey) {
            revealedFieldKeys.remove(fieldKey)
        } else {
            revealedFieldKeys.insert(fieldKey)
        }
    }






    public func activate(proto: PairingProtocol) async {
        isActivating = true
        defer { isActivating = false }
        do {
            try await minimuxerSwitchPairingProtocol(to: proto)
            refresh()
        } catch {
            debugLog("[PairingFileManagementViewModel] Failed to activate \(proto.rawValue): \(error)")
            activeAlert = .error("Failed to activate \(proto.rawValue): \(error.localizedDescription)")
            refresh()
        }
    }

    public func setPreferred(proto: PairingProtocol) {
        PairingFileManager.shared.preferredProtocol = proto
        refresh()
    }

    public func clearPreferred() {
        PairingFileManager.shared.preferredProtocol = nil
        refresh()
    }

    public func confirmDelete(for proto: PairingProtocol) {
        activeAlert = .deleteConfirmation(proto)
    }

    #if !os(tvOS)
    // NVD 1.2 build 1 (Xarber §4.2 #11): xuat file ghep noi ra Files de
    // gui sang may khac / luu du phong. Chi mo hop xuat file, khong doi
    // file goc.
    @MainActor
    public func exportPairingFile(at fileURL: URL) {
        guard let topVC = UIApplication.shared.topViewController() else { return }
        let picker = UIDocumentPickerViewController(forExporting: [fileURL], asCopy: true)
        topVC.present(picker, animated: true)
    }
    #endif

    public func deletePairingFile(for proto: PairingProtocol) {
        PairingFileManager.shared.deletePairingFile(for: proto)
        refresh()
    }

    public func confirmReset() {
        activeAlert = .resetConfirmation
    }

    public func resetAllPairingFiles() {
        PairingFileManager.shared.resetAllPairingFiles()
        refresh()
        activeAlert = .resetCompleted
    }
}
