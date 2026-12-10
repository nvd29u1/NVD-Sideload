//
//  ConnectionConfigView.swift
//  NVD Sideload
//
//  Created by Magesh K on 02/03/26.
//  Copyright © 2026 SideStore. All rights reserved.
//

import SwiftUI
import Combine
import Minimuxer
import Darwin

private typealias SButton = SwiftUI.Button

enum ActiveState: String {
    case yes = "Yes"
    case no = "No"
}

struct AnimatedCheckmarkView: View {
    @State private var outerCircleTrim: CGFloat = 0.0
    @State private var checkmarkTrim: CGFloat = 0.0

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.green.opacity(0.2), lineWidth: 4)
                .frame(width: 70, height: 70)
            
            Circle()
                .trim(from: 0.0, to: outerCircleTrim)
                .stroke(Color.green, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .frame(width: 70, height: 70)
                .rotationEffect(.degrees(-90))
            
            Path { path in
                path.move(to: CGPoint(x: 21, y: 35))
                path.addLine(to: CGPoint(x: 30, y: 44))
                path.addLine(to: CGPoint(x: 49, y: 25))
            }
            .trim(from: 0.0, to: checkmarkTrim)
            .stroke(Color.green, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            .frame(width: 70, height: 70)
        }
        .onAppear {
            withAnimation(.easeIn(duration: 0.4)) {
                outerCircleTrim = 1.0
            }
            withAnimation(.easeIn(duration: 0.3).delay(0.4)) {
                checkmarkTrim = 1.0
            }
        }
    }
}

struct ConnectionConfigView: View {
    @Environment(\.presentationMode) var presentationMode
    @ObservedObject private var config = ConnectionConfig.shared
    @State private var draftUseLocalVPN: Bool = ConnectionConfig.shared.useLocalVPN
    @State private var draftOverrideTunnelPeerIp: String = ConnectionConfig.shared.overrideTunnelPeerIp
    @State private var draftRemoteServerIp: String = ConnectionConfig.shared.remoteServerIp
    @State private var draftRemotePairingPortOverride: String = ""
    @State private var draftWireGuardServerHost: String = ConnectionConfig.shared.wireguardServerHost
    @State private var draftWireGuardServerPort: String = String(ConnectionConfig.shared.wireguardServerPort)
    @State private var alwaysShowWireGuardConfig: Bool = UserDefaults.standard.alwaysShowWireGuardConfig
    @State private var acceptIPv6ConnectionConfig: Bool = UserDefaults.standard.acceptIPv6ConnectionConfig
    @State private var showConfirmDialog = false
    @State private var validationError: String?
    @State private var showValidationErrorAlert = false
    // NVD Sideload 1.0: UDID-first — UDID lấy được + nguồn, nút kiểm tra
    // kết nối gọi thẳng resolver (MobileGestalt → tệp ghép nối →
    // Anisette → tunnel) và hiển thị kết quả thật.
    @State private var resolvedUDID: NVDDeviceUDID?
    @State private var connectionTestResult: String?
    @State private var isCheckingConnection = false
    @State private var showPairingPicker = false
    @State private var pairingImportMessage: String?

    var body: some View {
        ZStack {
            List {
                // MARK: Thiết bị (UDID-first)
                Section {
                    HStack {
                        Text("UDID thiết bị")
                        Spacer()
                        Text(resolvedUDID?.udid ?? "Chưa có")
                            .foregroundColor(.secondary)
                            .font(.system(.body, design: .monospaced))
                            .multilineTextAlignment(.trailing)
                    }
                    HStack {
                        Text("Lấy từ")
                        Spacer()
                        Text(resolvedUDID?.source.displayName ?? "—")
                            .foregroundColor(.secondary)
                    }
                    if let message = pairingImportMessage {
                        Text(message)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                    SButton("Nhập tệp ghép nối (.mobiledevicepairing)") {
                        showPairingPicker = true
                    }
                    .nvdBeamBorder(shape: .rounded(10), style: .small)
                    SButton(isCheckingConnection ? "Đang kiểm tra…" : "Kiểm tra kết nối") {
                        Task { await runConnectionTest() }
                    }
                    .disabled(isCheckingConnection)
                    .nvdBeamBorder(shape: .rounded(10), style: .small)
                    if let result = connectionTestResult {
                        Text(result)
                            .textSelection(.enabled)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                    }
                } header: {
                    Text("Thiết bị")
                } footer: {
                    Text("UDID được thử lấy lần lượt từ thiết bị, tệp ghép nối đã nhập, rồi mới qua VPN. Nút kiểm tra gọi thẳng tới thiết bị và hiển thị UDID thật hoặc lỗi thật.")
                }

                Section {
                    Picker("Chế độ kết nối", selection: $draftUseLocalVPN) {
                        Text("VPN cục bộ").tag(true)
                        Text("IP từ xa").tag(false)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Chế độ kết nối")
                } footer: {
                    Text("VPN cục bộ dùng LocalDevVPN trên máy. IP từ xa kết nối thẳng tới địa chỉ Wi-Fi của máy.")
                }

                if draftUseLocalVPN {
                    Section(header: Text("Tự phát hiện từ mạng")) {
                        Group {
                            networkConfigRow(label: "IP tunnel", text: Binding<String?>(get: { config.formattedTunnelIface }, set: { _ in }), editable: false)
                            networkConfigRow(label: "IP thiết bị", text: Binding<String?>(get: { config.formattedTunnelPeer }, set: { _ in }), editable: false)
                            if minimuxer.gateway.pairingFileType == .rppairing {
                                networkConfigRow(label: "RemotePair Port", text: Binding<String?>(get: { String(remotePairingPortCache) }, set: { _ in }), editable: false)
                            }
                            if config.overrideTunnelPeerIp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                let hasDiscoveredPeer = config.tunnelPeerIp != nil && !config.tunnelPeerIp!.isEmpty
                                networkConfigRow(
                                    label: "Tới được",
                                    text: Binding<String?>(get: { hasDiscoveredPeer ? config.tunnelPeerActive.rawValue : "N/A" }, set: { _ in }),
                                    editable: false,
                                    textColor: hasDiscoveredPeer ? (config.tunnelPeerActive == .yes ? .green : .red) : .gray
                                )
                            }
                        }
                    }
                    
                    Section {
                        networkConfigRow(
                            label: "IP thiết bị",
                            text: Binding<String?>(get: { draftOverrideTunnelPeerIp }, set: { draftOverrideTunnelPeerIp = $0 ?? "" }),
                            editable: true
                        )
                        if minimuxer.gateway.pairingFileType == .rppairing {
                            networkConfigRow(
                                label: "RemotePair Port",
                                text: Binding<String?>(get: { draftRemotePairingPortOverride }, set: { draftRemotePairingPortOverride = $0 ?? "" }),
                                editable: true,
                                isPort: true
                            )
                        }
                        if !config.overrideTunnelPeerIp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            networkConfigRow(
                                label: "Đang hoạt động",
                                text: Binding<String?>(get: { config.overrideTunnelPeerActive.rawValue }, set: { _ in }),
                                editable: false,
                                textColor: config.overrideTunnelPeerActive == .yes ? .green : .red
                            )
                        }
                    } header: {
                        Text("Cấu hình người dùng")
                    } footer: {
                        HStack(alignment: .top, spacing: 0) {
                            Text("Note: ")
                            Text("'Device IP' and 'RemotePair Port' are optional and if specified should match exactly as in the target VPN's config or Leave empty to prefer auto-discovery/default port \(String(AppConstants.Minimuxer.remotePairingPort)).")
                        }
                    }
                } else {
                    Section {
                        networkConfigRow(
                            label: "IP thiết bị",
                            text: Binding<String?>(get: { draftRemoteServerIp }, set: { draftRemoteServerIp = $0 ?? "" }),
                            editable: true
                        )
                        if minimuxer.gateway.pairingFileType == .rppairing {
                            networkConfigRow(
                                label: "RemotePair Port",
                                text: Binding<String?>(get: { draftRemotePairingPortOverride }, set: { draftRemotePairingPortOverride = $0 ?? "" }),
                                editable: true,
                                isPort: true
                            )
                        }
                        networkConfigRow(
                            label: "Tới được",
                            text: Binding<String?>(get: { config.remoteActive.rawValue }, set: { _ in }),
                            editable: false,
                            textColor: config.remoteActive == .yes ? .green : .red
                        )
                    } header: {
                        Text("Điểm cuối từ xa")
                    } footer: {
                        HStack(alignment: .top, spacing: 0) {
                            Text("Note: ")
                            Text("'Device IP' is mandatory. 'RemotePair Port' is optional (prefers auto-discovery or default \(String(AppConstants.Minimuxer.remotePairingPort)).")
                        }
                    }
                }

                if UserDefaults.standard.enableEMPforWireguard || UserDefaults.standard.alwaysShowWireGuardConfig {
                    Section {
                        networkConfigRow(
                            label: "Bind Host / IP",
                            text: Binding<String?>(get: { draftWireGuardServerHost }, set: { draftWireGuardServerHost = $0 ?? "" }),
                            editable: true
                        )
                        networkConfigRow(
                            label: "Bind Port",
                            text: Binding<String?>(get: { draftWireGuardServerPort }, set: { draftWireGuardServerPort = $0 ?? "" }),
                            editable: true,
                            isPort: true
                        )
                    } header: {
                        Text("WireGuard Server Parameters")
                    } footer: {
                        Text("Configures the local UDP loopback host and port bound by EMProxy.")
                    }
                }
            }
            .navigationTitle("Cấu hình kết nối")
            .nvdDoomListBackground()
            .sheet(isPresented: $showPairingPicker) {
                DocumentPickerView(contentTypes: PairingFileManager.supportedContentTypes) { url in
                    guard let url else { return }
                    do {
                        try PairingFileManager.shared.importPairingFile(from: url)
                        pairingImportMessage = "Đã nhập tệp ghép nối."
                        resolvedUDID = NVDDeviceUDIDResolver.localDeviceUDID()
                    } catch {
                        pairingImportMessage = "Không nhập được tệp ghép nối: \(error.localizedDescription)"
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    SButton("Xác nhận") {
                        Task { await commitChanges() }
                    }
                }
            }
            .disabled(showConfirmDialog)
            .onAppear {
                draftUseLocalVPN = config.useLocalVPN
                draftOverrideTunnelPeerIp = config.overrideTunnelPeerIp
                draftRemoteServerIp = config.remoteServerIp
                // Hiển thị UDID lấy được tại chỗ ngay khi mở màn hình
                // (không chạm tunnel); nút kiểm tra mới thử cả tunnel.
                resolvedUDID = NVDDeviceUDIDResolver.localDeviceUDID()
                let portOverride = UserDefaults.standard.remotePairingPortOverride
                draftRemotePairingPortOverride = (portOverride > 0 && portOverride <= 65535) ? String(portOverride) : ""
                draftWireGuardServerHost = config.wireguardServerHost
                draftWireGuardServerPort = String(config.wireguardServerPort)
                alwaysShowWireGuardConfig = UserDefaults.standard.alwaysShowWireGuardConfig
                acceptIPv6ConnectionConfig = UserDefaults.standard.acceptIPv6ConnectionConfig
            }
            .alert("Cấu hình không hợp lệ", isPresented: $showValidationErrorAlert) {
                SwiftUI.Button("OK", role: .cancel) {}
            } message: {
                Text(validationError ?? "Please check your configuration settings.")
            }
            
            if showConfirmDialog {
                Color.black.opacity(0.3)
                    .ignoresSafeArea()
                    #if !os(tvOS)
                    .onTapGesture {
                        showConfirmDialog = false
                    }
                    #endif
                
                VStack(spacing: 24) {
                    AnimatedCheckmarkView()
                        .padding(.top, 10)
                    
                    Text("Đã lưu thay đổi")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundColor(.white)
                    
                    SwiftUI.Button(action: {
                        showConfirmDialog = false
                    }) {
                        Text("OK")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(Color.white.opacity(0.12))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(PlainButtonStyle())
                }
                .padding(24)
                .frame(width: 320)
                .background(.ultraThinMaterial)
                .environment(\.colorScheme, .dark)
                .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                .shadow(color: Color.black.opacity(0.3), radius: 20, x: 0, y: 10)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.easeInOut, value: showConfirmDialog)
    }

    private func isIPv6Address(_ value: String) -> Bool {
        var clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        clean = clean.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if let scopeRange = clean.range(of: "%") {
            clean = String(clean[..<scopeRange.lowerBound])
        }
        var sin6 = sockaddr_in6()
        return inet_pton(AF_INET6, clean, &sin6.sin6_addr) == 1 || clean.contains(":")
    }

    private func isValidIPv6Address(_ value: String) -> Bool {
        var clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        clean = clean.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if let scopeRange = clean.range(of: "%") {
            clean = String(clean[..<scopeRange.lowerBound])
        }
        var sin6 = sockaddr_in6()
        return inet_pton(AF_INET6, clean, &sin6.sin6_addr) == 1
    }

    private func validateInputs() -> String? {
        let acceptIPv6 = UserDefaults.standard.acceptIPv6ConnectionConfig

        if draftUseLocalVPN {
            let overridePeer = draftOverrideTunnelPeerIp.trimmingCharacters(in: .whitespacesAndNewlines)
            if !overridePeer.isEmpty && isIPv6Address(overridePeer) {
                guard acceptIPv6 else {
                    return "IPv6 addresses are not supported for Device IP unless 'Accept IPv6 Config' is enabled in Developer Options."
                }
                guard isValidIPv6Address(overridePeer) else {
                    return "Invalid IPv6 address for Device IP."
                }
            }
        } else {
            let remoteIp = draftRemoteServerIp.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !remoteIp.isEmpty else {
                return "Device IP is mandatory for Remote Endpoint mode."
            }
            if isIPv6Address(remoteIp) {
                guard acceptIPv6 else {
                    return "IPv6 addresses are not supported for Device IP unless 'Accept IPv6 Config' is enabled in Developer Options."
                }
                guard isValidIPv6Address(remoteIp) else {
                    return "Invalid IPv6 address for Device IP."
                }
            }
        }
        if minimuxer.gateway.pairingFileType == .rppairing {
            let portStr = draftRemotePairingPortOverride.trimmingCharacters(in: .whitespacesAndNewlines)
            if !portStr.isEmpty {
                guard let port = UInt16(portStr), port > 0 else {
                    return "RemotePair Port must be a valid number between 1 and 65535 or left empty for auto-discovery."
                }
            }
        }
        if UserDefaults.standard.enableEMPforWireguard || UserDefaults.standard.alwaysShowWireGuardConfig {
            let host = draftWireGuardServerHost.trimmingCharacters(in: .whitespaces)
            guard !host.isEmpty else {
                return "Bind Host / IP cannot be empty."
            }
            if isIPv6Address(host) {
                guard acceptIPv6 else {
                    return "IPv6 addresses are not supported for Bind Host / IP unless 'Accept IPv6 Config' is enabled in Developer Options."
                }
                guard isValidIPv6Address(host) else {
                    return "Invalid IPv6 address for Bind Host / IP."
                }
            }
            guard let port = UInt16(draftWireGuardServerPort), port > 0 else {
                return "Bind Port must be a valid number between 1 and 65535."
            }
        }
        return nil
    }

    private func commitChanges() async {
        if let errorMsg = validateInputs() {
            self.validationError = errorMsg
            self.showValidationErrorAlert = true
            return
        }
        config.useLocalVPN = draftUseLocalVPN
        config.overrideTunnelPeerIp = draftOverrideTunnelPeerIp
        config.remoteServerIp = draftRemoteServerIp
        config.wireguardServerHost = draftWireGuardServerHost.trimmingCharacters(in: .whitespaces)
        config.wireguardServerPort = UInt16(draftWireGuardServerPort)!
        if minimuxer.gateway.pairingFileType == .rppairing {
            let portStr = draftRemotePairingPortOverride.trimmingCharacters(in: .whitespacesAndNewlines)
            if let port = Int(portStr), port > 0 && port <= 65535 {
                UserDefaults.standard.remotePairingPortOverride = port
            } else {
                UserDefaults.standard.remotePairingPortOverride = 0
            }
            syncMinimuxerBackendFromUserDefaults()
            try? await fetchUDID(forceLive: true)
        }
        await bindConnectionConfig()
        showConfirmDialog = true
    }
    
    private func runConnectionTest() async {
        isCheckingConnection = true
        connectionTestResult = nil
        defer { isCheckingConnection = false }
        // Lưu cấu hình đang sửa trước khi kiểm tra để chế độ Remote IP /
        // Override Peer IP mới có hiệu lực với lần thử tunnel cuối.
        if validateInputs() == nil {
            config.useLocalVPN = draftUseLocalVPN
            config.overrideTunnelPeerIp = draftOverrideTunnelPeerIp
            config.remoteServerIp = draftRemoteServerIp
            await bindConnectionConfig()
        }
        if let found = await NVDDeviceUDIDResolver.resolve(allowTunnel: true) {
            resolvedUDID = found
            if found.isRealDeviceUDID {
                Keychain.shared.deviceUDID = found.udid
                connectionTestResult = "Kết nối thành công — UDID: \(found.udid) (\(found.source.displayName))."
            } else {
                connectionTestResult = "Không lấy được UDID thật. Mã Anisette: \(found.udid) — chỉ để đối chiếu, không dùng đăng ký thiết bị." + "\n\n" + nvdConnectionDiagnostics()
            }
        } else {
            connectionTestResult = "Không kết nối được tới thiết bị. Kiểm tra VPN đã bật, tệp ghép nối đã nhập, hoặc IP từ xa đã đúng chưa." + "\n\n" + nvdConnectionDiagnostics()
        }
    }

    private func dismiss() {
        presentationMode.wrappedValue.dismiss()
    }

    private func networkConfigRow(
        label: LocalizedStringKey,
        text: Binding<String?>,
        editable: Bool,
        textColor: Color? = nil,
        isPort: Bool = false
    ) -> some View {

        let proxy = Binding<String>(
            get: { text.wrappedValue ?? "N/A" },
            set: { text.wrappedValue = $0.isEmpty || $0 == "N/A" ? nil : $0 }
        )

        return HStack {
            Text(label)
                .foregroundColor(editable ? .primary : .gray)
            Spacer()
            TextField(label, text: proxy)
                .multilineTextAlignment(.trailing)
                .foregroundColor(textColor ?? (editable ? .secondary : .gray))
                .disabled(!editable)
                .keyboardType(isPort ? .numberPad : .numbersAndPunctuation)
                .onChange(of: proxy.wrappedValue) { newValue in
                    guard editable else { return }
                    if isPort {
                        let digits = newValue.filter { "0123456789".contains($0) }
                        if let val = UInt32(digits), val <= 65535 {
                            proxy.wrappedValue = digits
                        } else if digits.isEmpty {
                            proxy.wrappedValue = ""
                        } else {
                            proxy.wrappedValue = String(digits.prefix(5).filter { "0123456789".contains($0) })
                        }
                    } else {
                        proxy.wrappedValue = newValue.filter { "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ.:%_".contains($0) }
                    }
                }
        }
    }
}
