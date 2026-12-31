//
//  InstallerView.swift
//  NVDAppleIDDownload
//
//  Created by 秋星桥 on 2024/7/11.
//

#if os(iOS)
    import SwiftUI
    import UIKit

    struct InstallerView: View {
        @ObservedObject var installer: Installer

        var icon: String {
            switch installer.status {
            case .ready:
                "app.gift"
            case .sendingManifest:
                "paperplane.fill"
            case .sendingPayload:
                "paperplane.fill"
            case let .completed(result):
                switch result {
                case .success:
                    "app.badge.checkmark"
                case .failure:
                    "exclamationmark.triangle.fill"
                }
            case .broken:
                "exclamationmark.triangle.fill"
            }
        }

        var text: String {
            switch installer.status {
            case .ready: String(localized: "Ready To Install")
            case .sendingManifest: String(localized: "Sending Manifest...")
            case .sendingPayload: String(localized: "Sending Payload...")
            case let .completed(result):
                switch result {
                case .success:
                    String(localized: "Install Completed")
                case let .failure(failure):
                    failure.localizedDescription
                }
            case let .broken(error):
                error.localizedDescription
            }
        }

        var body: some View {
            ZStack {
                SwiftUI.Button {
                    if case .ready = installer.status {
                        installer.beginInstall()
                        Task { @MainActor in _ = await UIApplication.shared.open(installer.iTunesLink) }
                    }
                } label: {
                    VStack(spacing: 32) {
                        ForEach([icon], id: \.self) { icon in
                            Image(systemName: icon)
                                .font(.system(.largeTitle, design: .rounded))
                                .transition(.opacity.combined(with: .scale))
                        }
                        ForEach([text], id: \.self) { text in
                            Text(text)
                                .font(.system(.body, design: .rounded))
                                .transition(.opacity)
                        }
                    }
                }
                .buttonStyle(.plain)
                .onAppear {
                    if case .ready = installer.status {
                        installer.beginInstall()
                        Task { @MainActor in _ = await UIApplication.shared.open(installer.iTunesLink) }
                    }
                }
                VStack {
                    if installer.usesManifestServer {
                        Text("Install via Manifest Server")
                    } else {
                        Text("Grant local network permission to install apps and communicate with system services.")
                    }
                }
                .font(.system(.footnote, design: .rounded))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .padding(32)
            }
            .animation(.spring, value: text)
            .animation(.spring, value: icon)
            .onDisappear {
                installer.destroy()
            }
        }
    }
#endif
