//
//  Keychain.swift
//  AltStore
//
//  Created by Riley Testut on 6/4/19.
//  Copyright © 2019 Riley Testut. All rights reserved.
//

import Foundation
private import KeychainAccess
import SideSign

@propertyWrapper
public struct KeychainItem<Value>
{
    public let key: String
    
    public var wrappedValue: Value? {
        get {
            switch Value.self
            {
            case is Data.Type: return try? Keychain.shared.keychain.getData(self.key) as? Value
            case is String.Type: return try? Keychain.shared.keychain.getString(self.key) as? Value
            default: return nil
            }
        }
        set {
            switch Value.self
            {
            case is Data.Type: Keychain.shared.keychain[data: self.key] = newValue as? Data
            case is String.Type: Keychain.shared.keychain[self.key] = newValue as? String
            default: break
            }
        }
    }
    
    public init(key: String)
    {
        self.key = key
    }
}

public class Keychain
{
    public static let shared = Keychain()
    
    fileprivate let keychain = KeychainAccess.Keychain(service: Bundle.Info.appbundleIdentifier)
                                            .accessibility(.afterFirstUnlock)
                                            .synchronizable(true)
    
    @KeychainItem(key: "appleIDEmailAddress")
    public var appleIDEmailAddress: String?
    
    @KeychainItem(key: "appleIDPassword")
    public var appleIDPassword: String?
    
    @KeychainItem(key: "appleIDAdsid")
    public var appleIDAdsid: String?
    
    @KeychainItem(key: "appleIDXcodeToken")
    public var appleIDXcodeToken: String?

    @KeychainItem(key: "appleIDIdmsToken")
    public var appleIDIdmsToken: String?

    @KeychainItem(key: "appleIDPetToken")
    public var appleIDPetToken: String?

    @KeychainItem(key: "appleIDSessionKey")
    public var appleIDSessionKey: Data?

    @KeychainItem(key: "appleIDTokenCookie")
    public var appleIDTokenCookie: Data?

    @KeychainItem(key: "appleIDTokenExpirationDate")
    public var appleIDTokenExpirationDate: String?
    
    @KeychainItem(key: "signingCertificate")
    public var signingCertificate: Data?
    
    @KeychainItem(key: "signingCertificatePassword")
    public var signingCertificatePassword: String?
    
    // TODO: mahee96: remove legacy keys in later versions after 0.6.4 coz by now our migrations should be effectively moved all
    // Legacy
    @KeychainItem(key: "signingCertificatePrivateKey")
    public var signingCertificatePrivateKey: Data?
    
    // TODO: mahee96: remove legacy keys in later versions after 0.6.4 coz by now our migrations should be effectively moved all
    // Legacy
    @KeychainItem(key: "signingCertificateSerialNumber")
    public var signingCertificateSerialNumber: String?
    
    @KeychainItem(key: "identifier")
    public var identifier: String?
    
    @KeychainItem(key: "adiPb")
    public var adiPb: String?

    @KeychainItem(key: "deviceUDID")
    public var deviceUDID: String?

    // MARK: - Dynamic Imported Certificates Storage

    public subscript(certificateSerial serial: String) -> Data? {
        get { try? self.keychain.getData("importedCert_" + serial) }
        set {
            if let data = newValue {
                try? self.keychain.set(data, key: "importedCert_" + serial)
            } else {
                try? self.keychain.remove("importedCert_" + serial)
            }
        }
    }
    
    private init()
    {
        self.migrateLegacyKeychainItems()
    }
    
    private func migrateLegacyKeychainItems()
    {
        let signingCertificateKey   = "signingCertificate"
        let privateKeyKey           = "signingCertificatePrivateKey"
        let serialNumberKey         = "signingCertificateSerialNumber"
        
        // 1. Check if signingCertificate contains data and is NOT a PKCS#12 archive
        guard let certData = try? self.keychain.getData(signingCertificateKey), !certData.isPKCS12 else { return }
        
        // 2. Check if we have the private key
        guard let privateKey = try? self.keychain.getData(privateKeyKey) else { return }
        
        // 3. Load the raw certificate and pair with private key
        guard let x509 = ALTX509Certificate(data: certData) else { return }
        let cert = ALTCertificate(x509: x509, privateKey: privateKey)
        
        // 4. Create PKCS12 data structure
        do {
            let p12Data = try cert.unencryptedP12Data()
            // 5. Store the new PKCS12 format in signingCertificate slot
            try self.keychain.set(p12Data, key: signingCertificateKey)
            try self.keychain.set("", key: "signingCertificatePassword")
            
            // 6. Clear legacy keys
            try self.keychain.remove(privateKeyKey)
            try self.keychain.remove(serialNumberKey)
            
            debugLog("[Keychain] Successfully migrated legacy certificate and private key to PKCS12 format and cleared legacy keys.")
        } catch {
            debugLog("[Keychain] Failed to migrate legacy certificate to PKCS12 format: \(error)")
        }
    }
    
    public func clearCertificates()
    {
        // Legacy
        self.signingCertificatePrivateKey = nil
        self.signingCertificateSerialNumber = nil

        self.signingCertificate = nil
        self.signingCertificatePassword = nil
        
        debugLog("[Keychain] Cleared signing certificate & private key from Keychain.")
    }
    
    public func clearSignInInfo(keepAnisetteData: Bool = true)
    {
        debugLog("[Keychain] Clearing sign-in info from Keychain (keepAnisetteData: \(keepAnisetteData))...")
        
        self.appleIDEmailAddress = nil
        self.appleIDPassword = nil
        self.appleIDAdsid = nil
        self.appleIDXcodeToken = nil
        self.appleIDIdmsToken = nil
        self.appleIDPetToken = nil
        self.appleIDSessionKey = nil
        self.appleIDTokenCookie = nil
        self.appleIDTokenExpirationDate = nil
        debugLog("[Keychain] Cleared Apple ID credentials & tokens (email, password, adsid, xcodeToken).")

        if !keepAnisetteData {
            self.adiPb = nil
            debugLog("[Keychain] Cleared Anisette ADI data (adiPb).")
        } else {
            debugLog("[Keychain] Preserved Anisette ADI data (adiPb).")
        }
        
        debugLog("[Keychain] Cleared sign-in info from Keychain.")
    }

    public func clearAll()
    {
        debugLog("[Keychain] Clearing all Keychain items related to this instance...")
        try? self.keychain.removeAll()
        debugLog("[Keychain] All Keychain items cleared.")
    }

    // MARK: - NVD 1.2 build 1: thong tin dang nhap theo tung tai khoan
    //
    // Moi tai khoan Apple ID co khoang Keychain rieng, khoa theo
    // Account.identifier: `account.<id>.<field>` (11 field: 6 goc +
    // 5 token GrandSlam cua build 6). Slot global giu nguyen lam ban sao cua tai khoan mac dinh
    // (tai khoan active) de code cu khong doi hanh vi. Chi Anisette
    // (identifier/adiPb), deviceUDID va cert nhap tay (importedCert_*)
    // van dung chung toan cuc theo thiet bi — dung chung nhu cu.

    public struct AccountCredentials: Sendable {
        public var email: String?
        public var password: String?
        public var adsid: String?
        public var xcodeToken: String?
        public var idmsToken: String?
        public var petToken: String?
        public var sessionKey: Data?
        public var tokenCookie: Data?
        public var tokenExpirationDate: String?
        public var signingCertificate: Data?
        public var signingCertificatePassword: String?

        public var canAuthenticate: Bool {
            email != nil && (password != nil || xcodeToken != nil)
        }

        public init(email: String? = nil, password: String? = nil, adsid: String? = nil,
                    xcodeToken: String? = nil, idmsToken: String? = nil, petToken: String? = nil,
                    sessionKey: Data? = nil, tokenCookie: Data? = nil,
                    tokenExpirationDate: String? = nil, signingCertificate: Data? = nil,
                    signingCertificatePassword: String? = nil) {
            self.email = email
            self.password = password
            self.adsid = adsid
            self.xcodeToken = xcodeToken
            self.idmsToken = idmsToken
            self.petToken = petToken
            self.sessionKey = sessionKey
            self.tokenCookie = tokenCookie
            self.tokenExpirationDate = tokenExpirationDate
            self.signingCertificate = signingCertificate
            self.signingCertificatePassword = signingCertificatePassword
        }
    }

    private static func accountKey(_ accountID: String, field: String) -> String {
        "account.\(accountID).\(field)"
    }

    public func credentials(forAccount accountID: String) -> AccountCredentials? {
        let creds = AccountCredentials(
            email: try? self.keychain.getString(Self.accountKey(accountID, field: "appleIDEmailAddress")),
            password: try? self.keychain.getString(Self.accountKey(accountID, field: "appleIDPassword")),
            adsid: try? self.keychain.getString(Self.accountKey(accountID, field: "appleIDAdsid")),
            xcodeToken: try? self.keychain.getString(Self.accountKey(accountID, field: "appleIDXcodeToken")),
            idmsToken: try? self.keychain.getString(Self.accountKey(accountID, field: "appleIDIdmsToken")),
            petToken: try? self.keychain.getString(Self.accountKey(accountID, field: "appleIDPetToken")),
            sessionKey: try? self.keychain.getData(Self.accountKey(accountID, field: "appleIDSessionKey")),
            tokenCookie: try? self.keychain.getData(Self.accountKey(accountID, field: "appleIDTokenCookie")),
            tokenExpirationDate: try? self.keychain.getString(Self.accountKey(accountID, field: "appleIDTokenExpirationDate")),
            signingCertificate: try? self.keychain.getData(Self.accountKey(accountID, field: "signingCertificate")),
            signingCertificatePassword: try? self.keychain.getString(Self.accountKey(accountID, field: "signingCertificatePassword"))
        )
        guard creds.email != nil || creds.password != nil || creds.adsid != nil
                || creds.xcodeToken != nil || creds.signingCertificate != nil else { return nil }
        return creds
    }

    public func setCredentials(_ credentials: AccountCredentials, forAccount accountID: String) {
        self.keychain[Self.accountKey(accountID, field: "appleIDEmailAddress")] = credentials.email
        self.keychain[Self.accountKey(accountID, field: "appleIDPassword")] = credentials.password
        self.keychain[Self.accountKey(accountID, field: "appleIDAdsid")] = credentials.adsid
        self.keychain[Self.accountKey(accountID, field: "appleIDXcodeToken")] = credentials.xcodeToken
        self.keychain[Self.accountKey(accountID, field: "appleIDIdmsToken")] = credentials.idmsToken
        self.keychain[Self.accountKey(accountID, field: "appleIDPetToken")] = credentials.petToken
        if let data = credentials.sessionKey {
            try? self.keychain.set(data, key: Self.accountKey(accountID, field: "appleIDSessionKey"))
        } else {
            try? self.keychain.remove(Self.accountKey(accountID, field: "appleIDSessionKey"))
        }
        if let data = credentials.tokenCookie {
            try? self.keychain.set(data, key: Self.accountKey(accountID, field: "appleIDTokenCookie"))
        } else {
            try? self.keychain.remove(Self.accountKey(accountID, field: "appleIDTokenCookie"))
        }
        self.keychain[Self.accountKey(accountID, field: "appleIDTokenExpirationDate")] = credentials.tokenExpirationDate
        if let data = credentials.signingCertificate {
            try? self.keychain.set(data, key: Self.accountKey(accountID, field: "signingCertificate"))
        } else {
            try? self.keychain.remove(Self.accountKey(accountID, field: "signingCertificate"))
        }
        self.keychain[Self.accountKey(accountID, field: "signingCertificatePassword")] = credentials.signingCertificatePassword
    }

    public func removeCredentials(forAccount accountID: String) {
        for field in ["appleIDEmailAddress", "appleIDPassword", "appleIDAdsid",
                      "appleIDXcodeToken", "appleIDIdmsToken", "appleIDPetToken",
                      "appleIDSessionKey", "appleIDTokenCookie", "appleIDTokenExpirationDate",
                      "signingCertificate", "signingCertificatePassword"] {
            try? self.keychain.remove(Self.accountKey(accountID, field: field))
        }
        debugLog("[Keychain] Cleared per-account credentials for account \(accountID).")
    }

    public func hasCredentials(forAccount accountID: String) -> Bool {
        credentials(forAccount: accountID)?.canAuthenticate == true
    }
}
