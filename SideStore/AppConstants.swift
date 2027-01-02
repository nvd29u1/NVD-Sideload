//
//  AppConstants.swift
//  NVD Sideload
//
//  Created by Joseph Mattiello on 11/7/22.
//  Copyright © 2022 Riley Testut. All rights reserved.
//

import Foundation
import SideSign
import Minimuxer

public enum AppConstants {
    // features required for functioning
    public static let mandatoryFeatures: Set<ALTFeature> = [
        .appGroups
    ]

    public enum Database {
        public static let name           = "NVDSideload"
        public static let legacyName     = "AltStore"
        public static let fileName       = "\(name).sqlite"
        public static let legacyFileName = "\(legacyName).sqlite"
        // NVD 1.2 build 24: ten file DB truoc build 24 (ghep luc chay de
        // IPA khong chua chuoi ten cu) — doi ten sang `name` khi mo app.
        public static var previousName: String { String("erotSediSDVN".reversed()) }
    }

    public enum Proxy {
        public static let address             = MinimuxerConstants.empServerHost
        public static let defaultPort: UInt16 = MinimuxerConstants.empServerPort
        public static let port                = String(defaultPort)
        public static let serverURL           = "\(address):\(port)"
    }
    
    public enum Connection {
        public static let defaultOverrideIP     = "10.7.0.1"
        public static let defaultRemoteServerIP = "10.7.0.1"
    }
    
    public enum Bonjour {
        public static let defaultDomain                         = "local."
        public static let defaultDiscoveryTimeout: TimeInterval = 2.0
        public static let periodicRefreshInterval: TimeInterval = 6.0
    }
    
    public enum SideJIT {
        public static let bonjourServiceName    = "SideJITServer"
        public static let bonjourServiceType    = "_http._tcp"
        public static let timeout: TimeInterval = 2.0
        public static let defaultServerURL      = "http://\(bonjourServiceName).\(bonjourServiceType).local:8080".lowercased()
    }
    
    public enum WebTransferServer {
        public static let defaultPort: UInt16 = 8080
    }
    public typealias PairingWebServer = WebTransferServer

    public enum Anisette {
        public static let hiddenBaseDirectoryName     = ".anisette"
        public static let appSupportSubdirectory      = "NVDSideload"
        public static var previousAppSupportSubdirectory: String { Database.previousName }
        public static let defaultDeviceSerialNumber   = "C02000010000"
        public static let defaultODAMetadataURL       = URL(string: "https://zzz.haus/oda.json")!
        public static var defaultODAMetadataURLString: String { defaultODAMetadataURL.absoluteString }

        // NVD 1.1 build 7: literal thay vi Constants.Anisette.defaultClientInfo —
        // Apple tra 503 voi header X-Mme-Client-Info chua "macOS;" tu 20/11/2026,
        // phai la "Mac OS X;". Chi doi chuoi nay, giu nguyen UA.
        public static let defaultClientInfo           = "<MacBookPro17,1> <Mac OS X;26.2.2;25C56> <com.apple.AuthKit/1 (com.apple.akd/1.0)>"
        public static let defaultUserAgent            = Constants.Anisette.defaultUserAgent

        public enum URLs {
            public static let grandSlamLookup = Constants.Anisette.URLs.grandSlamLookup
        }

        public enum Headers {
            public static let machineID        = Constants.Anisette.Headers.machineID
            public static let oneTimePassword  = Constants.Anisette.Headers.oneTimePassword
            public static let localUserID      = Constants.Anisette.Headers.localUserID
            public static let routingInfo      = Constants.Anisette.Headers.routingInfo
            public static let deviceID         = Constants.Anisette.Headers.deviceID
            public static let serialNumber     = Constants.Anisette.Headers.serialNumber
            public static let clientInfo       = Constants.Anisette.Headers.clientInfo
            public static let userAgent        = Constants.Anisette.Headers.userAgent
            public static let clientTime       = Constants.Anisette.Headers.clientTime
            public static let locale           = Constants.Anisette.Headers.locale
            public static let timeZone         = Constants.Anisette.Headers.timeZone
        }

        public enum Libraries {
            public static let requiredNames = Constants.Anisette.Libraries.requiredNames
        }

        public enum Servers {
            // NVD 1.1 build 7: server mac dinh la Mac-based (jkcoxson, server cong cong
            // cua ben thu ba) thay cho server Android-ADI cu (Apple tu choi
            // o finishMachineProvisioning -29003 -> 401/-22410 o PTM/TK).
            public static let defaultServerURL     = "https://mac-ani.jkcoxson.com"
            public static let connectivityCheckURL = URL(string: "https://www.apple.com/library/test/success.html")!
        }

        public static let remoteCacheDuration     = Constants.Anisette.remoteCacheDuration
        public static let serverValidationTimeout = Constants.Anisette.serverValidationTimeout
        public static let remoteRequestTimeout    = Constants.Anisette.remoteRequestTimeout
    }

    public enum GrandSlam {
        public static let service        = Constants.GrandSlam.service
        public static let headerVersion  = Constants.GrandSlam.headerVersion
        public static let authApp        = Constants.GrandSlam.authApp
        public static let userAgent      = Constants.GrandSlam.userAgent
    }

    public enum AppleAuth {
        public static let appIDKey   = Constants.AppleAuth.appIDKey
        public static let userAgent  = Constants.AppleAuth.userAgent
    }

    public enum DeveloperServices {
        public static let clientID                = Constants.DeveloperServices.clientID
        public static let protocolVersion         = Constants.DeveloperServices.protocolVersion
        public static let servicesProtocolVersion = Constants.DeveloperServices.servicesProtocolVersion
        public static let userAgent               = Constants.DeveloperServices.userAgent
    }

    public enum URLs {
        // Proxied upstream URLs from SideSign
        public static let developerAccount          = Constants.URLs.developerAccount
        public static let developerServicesBase     = Constants.URLs.developerServicesBase
        public static let developerServicesV1Base   = Constants.URLs.developerServicesV1Base
        public static let grandSlamAuth             = Constants.URLs.grandSlamAuth
        public static let grandSlamValidate         = Constants.URLs.grandSlamValidate
        public static let trustedDevice             = Constants.URLs.trustedDevice
        public static let appleAuthDevices          = Constants.URLs.appleAuthDevices
        public static let appleAccount              = URL(string: "https://account.apple.com")!

    }

    public enum Minimuxer {
        public static let remotePairingPort                     = MinimuxerConstants.remotePairingPort
        public static let lockdowndPort                         = MinimuxerConstants.lockdowndPort
        public static let defaultTCPProbeTimeoutMs              = MinimuxerConstants.defaultTCPProbeTimeoutMs
        public static let empServerHost                         = MinimuxerConstants.empServerHost
        public static let empServerPort                         = MinimuxerConstants.empServerPort
        public static let defaultHostName                       = MinimuxerConstants.defaultHostName
        public static let defaultHostModel                      = MinimuxerConstants.defaultHostModel
        public static let remotePairingDaemonServiceType        = MinimuxerConstants.remotePairingDaemonServiceType
        public static let remotePairingPairableHostServiceType  = MinimuxerConstants.remotePairingPairableHostServiceType
        public static let remotePairingManualPairingServiceType = MinimuxerConstants.remotePairingManualPairingServiceType
        public static let defaultRPPairingFileName              = MinimuxerConstants.defaultRPPairingFileName
        public static let rpPairingFileSuffix                   = MinimuxerConstants.rpPairingFileSuffix
        public static let vpnHandshakeTimeoutNs                 = MinimuxerConstants.vpnHandshakeTimeoutNs
    }

    public enum Pairing {
        public static let legacyPairingFileName     = "ALTPairingFile.mobiledevicepairing"
        public static let lockdownPairingFileName   = "PairingFile_Lockdown.plist"
        public static let remotePairingFileName     = "PairingFile_RemoteRP.plist"
    }

    public enum Shortcuts {
        public static let defaultTurnOffDataShortcutName = "Tắt 5G"
        public static let defaultTurnOnDataShortcutName  = "Bật 5G"
        public static let defaultTurnOffDataBaseDelay: TimeInterval = 1.0
        public static let defaultTurnOnDataBaseDelay: TimeInterval  = 1.0

        public static let turnOffDataURL = URL(string: "shortcuts://run-shortcut?name=T%E1%BA%AFt%205G")!
        public static let turnOnDataURL  = URL(string: "shortcuts://run-shortcut?name=B%E1%BA%ADt%205G")!
    }

    public enum Installation {
        public static let selfInstallSuspendDelayNs: UInt64 = 500_000_000
    }

    public static let accountConfigurationFileName = "Account.sideconf"
    public static let defaultAccountRepairMessage  = Constants.defaultAccountRepairMessage

    public typealias HTTPStatusCodes            = SideSign.HTTPStatusCodes
    public typealias GrandSlamAuthErrorCodes    = SideSign.GrandSlamAuthErrorCodes
    public typealias DeveloperPortalResultCodes = SideSign.DeveloperPortalResultCodes
    public typealias UIDeviceFamilyCodes        = SideSign.UIDeviceFamilyCodes
}
