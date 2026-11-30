//
//  SIPAccount.swift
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

import CTelephoneSIP
import Foundation
import UseCases

/// A SIP account registered through PJSUA. Counterpart of AKSIPAccount.
public final class SIPAccount: @unchecked Sendable {
    public enum Registration: Equatable, Sendable {
        case unregistered
        case registering
        case registered(expires: Int)
        case failed(code: Int, reason: String)

        public var isRegistered: Bool {
            if case .registered = self { return true }
            return false
        }
    }

    public let identifier: Int32
    public let configuration: AccountConfiguration
    public let isLocal: Bool
    public private(set) var registration: Registration
    public var onRegistrationChange: ((SIPAccount) -> Void)?
    private unowned let agent: SIPUserAgent

    init(identifier: Int32, configuration: AccountConfiguration, agent: SIPUserAgent, isLocal: Bool = false) {
        self.identifier = identifier
        self.configuration = configuration
        self.agent = agent
        self.isLocal = isLocal
        registration = configuration.registers && !isLocal ? .registering : .unregistered
    }

    public var sipAddress: String { configuration.sipAddress }

    func registrationDidChange(code: Int, text: String, expires: Int) {
        if code / 100 == 2 {
            registration = expires > 0 ? .registered(expires: expires) : .unregistered
        } else if code == 0 || code == 100 {
            registration = .registering
        } else {
            registration = .failed(code: code, reason: text)
        }
        onRegistrationChange?(self)
    }

    public func reregister() throws {
        guard !isLocal, configuration.registers else { return }
        registration = .registering
        onRegistrationChange?(self)
        try check(tsip_account_set_registration(identifier, 1), "Could not register")
    }

    public func unregister() throws {
        guard !isLocal, configuration.registers else { return }
        try check(tsip_account_set_registration(identifier, 0), "Could not unregister")
    }

    /// Calls a SIP URI, a `user@host` address, or a user/phone number in the account's domain.
    @discardableResult
    public func makeCall(to destination: String) throws -> SIPCall {
        guard let uri = SIPURIParser.destinationURI(destination, domain: isLocal ? "" : configuration.domain,
                                                    transport: configuration.transport) else {
            throw SIPError(message: "“\(destination)” is not a valid SIP address")
        }
        return try agent.makeCall(from: self, to: uri)
    }
}

extension SIPAccount: Account {
    public var uuid: String { configuration.uuid }
    public var domain: String { configuration.domain }

    @MainActor
    public func makeCall(to uri: URI, label: String) {
        do {
            try makeCall(to: uri.host.isEmpty ? uri.user : "sip:\(uri.user.isEmpty ? "" : uri.user + "@")\(uri.address.stringValue)")
        } catch {
            print("\(error)")
        }
    }
}
