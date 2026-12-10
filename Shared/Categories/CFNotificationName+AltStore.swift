//
//  CFNotificationName+AltStore.swift
//  AltStore
//
//  Created by Magesh K on 2026-06-28.
//

import Foundation

public let ALTWiredServerConnectionAvailableRequest = CFNotificationName("io.nvdsideload.Request.WiredServerConnectionAvailable" as CFString)
public let ALTWiredServerConnectionAvailableResponse = CFNotificationName("io.nvdsideload.Response.WiredServerConnectionAvailable" as CFString)
public let ALTWiredServerConnectionStartRequest = CFNotificationName("io.nvdsideload.Request.WiredServerConnectionStart" as CFString)

extension CFNotificationName {
    public static let wiredServerConnectionAvailableRequest = ALTWiredServerConnectionAvailableRequest
    public static let wiredServerConnectionAvailableResponse = ALTWiredServerConnectionAvailableResponse
    public static let wiredServerConnectionStartRequest = ALTWiredServerConnectionStartRequest
}
