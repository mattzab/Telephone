//
//  AccountConfiguration.swift
//  Telephone
//
//  Copyright © 2008-2016 Alexey Kuznetsov
//  Copyright © 2016-2022 64 Characters
//
//  Telephone is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  Telephone is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//

import Foundation
import UseCases

/// SIP account settings, the Linux counterpart of the account dictionaries in the macOS preferences.
public struct AccountConfiguration: Codable, Equatable, Sendable {
    public enum TransportKind: String, Codable, CaseIterable, Sendable {
        case udp, tcp, tls

        public var transport: Transport {
            switch self {
            case .udp: return .udp
            case .tcp: return .tcp
            case .tls: return .tls
            }
        }
    }

    public var uuid: String
    public var isEnabled: Bool
    public var fullName: String
    /// SIP address of record, e.g. `alice@example.com`.
    public var sipAddress: String
    /// Registrar host[:port]. Empty means the domain of `sipAddress`.
    public var registrar: String
    /// Authentication user name. Empty means the user part of `sipAddress`.
    public var username: String
    public var password: String
    /// Outbound proxy host[:port], optional.
    public var proxy: String
    public var transport: TransportKind
    public var reregistrationTime: Int
    /// Register with the registrar. Turn off for direct IP calls.
    public var registers: Bool

    public init(
        uuid: String = UUID().uuidString,
        isEnabled: Bool = true,
        fullName: String = "",
        sipAddress: String = "",
        registrar: String = "",
        username: String = "",
        password: String = "",
        proxy: String = "",
        transport: TransportKind = .udp,
        reregistrationTime: Int = 300,
        registers: Bool = true
    ) {
        self.uuid = uuid
        self.isEnabled = isEnabled
        self.fullName = fullName
        self.sipAddress = sipAddress
        self.registrar = registrar
        self.username = username
        self.password = password
        self.proxy = proxy
        self.transport = transport
        self.reregistrationTime = reregistrationTime
        self.registers = registers
    }

    /// The user part of `sipAddress`.
    public var user: String {
        let address = strippedAddress
        if let at = address.lastIndex(of: "@") {
            return String(address[..<at])
        }
        return address
    }

    /// The domain part of `sipAddress`.
    public var domain: String {
        let address = strippedAddress
        if let at = address.lastIndex(of: "@") {
            return String(address[address.index(after: at)...])
        }
        return ""
    }

    public var isValid: Bool {
        return !user.isEmpty && !domain.isEmpty && !domain.contains(" ") && !user.contains(" ")
    }

    private var strippedAddress: String {
        var s = sipAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased().hasPrefix("sip:") { s.removeFirst(4) }
        return s
    }
}

/// Persists account configurations as JSON readable only by the owner (passwords are stored in this file; the macOS
/// app uses the Keychain instead).
public final class AccountConfigurationStore: @unchecked Sendable {
    private let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func load() -> [AccountConfiguration] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([AccountConfiguration].self, from: data)) ?? []
    }

    public func save(_ accounts: [AccountConfiguration]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(accounts)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
