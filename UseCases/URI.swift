//
//  URI.swift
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

public final class URI: NSObject, Sendable {
    #if canImport(ObjectiveC)
    @objc
    #endif
    public let user: String
    #if canImport(ObjectiveC)
    @objc
    #endif
    public let address: ServiceAddress
    #if canImport(ObjectiveC)
    @objc
    #endif
    public let displayName: String
    #if canImport(ObjectiveC)
    @objc
    #endif
    public let transport: Transport

    #if canImport(ObjectiveC)
    @objc
    #endif
    public var host: String { return address.host }
    #if canImport(ObjectiveC)
    @objc
    #endif
    public var port: String { return address.port }

    #if canImport(ObjectiveC)
    @objc
    #endif
    public var stringValue: String {
        var a = user.isEmpty ? "\(address)" : "\(user)@\(address)"
        if transport == .tcp || transport == .tls {
            a.append(";transport=\(transport.stringValue)")
        }
        return displayName.isEmpty ? "sip:\(a)" : "\"\(displayName)\" <sip:\(a)>"
    }

    public override var description: String { return stringValue }

    #if canImport(ObjectiveC)
    @objc
    #endif
    public init(user: String, address: ServiceAddress, displayName: String, transport: Transport = .udp) {
        self.user = user
        self.address = address
        self.displayName = displayName
        self.transport = transport
    }

    #if canImport(ObjectiveC)
    @objc
    #endif
    public convenience init(user: String, host: String, displayName: String, transport: Transport = .udp) {
        self.init(user: user, address: ServiceAddress(host: host), displayName: displayName, transport: transport)
    }

    #if canImport(ObjectiveC)
    @objc
    #endif
    public convenience init(address: ServiceAddress, transport: Transport = .udp) {
        self.init(user: "", address: address, displayName: "", transport: transport)
    }

    #if canImport(ObjectiveC)
    @objc
    #endif
    public convenience init(host: String, port: String, transport: Transport = .udp) {
        self.init(address: ServiceAddress(host: host, port: port), transport: transport)
    }

    #if canImport(ObjectiveC)
    @objc
    #endif
    public convenience init(host: String, transport: Transport = .udp) {
        self.init(address: ServiceAddress(host: host), transport: transport)
    }

    #if canImport(ObjectiveC)
    @objc(URIWithHost:port:transport:)
    #endif
    public class func uri(host: String, port: String, transport: Transport) -> URI {
        return URI(host: host, port: port, transport: transport)
    }

    #if canImport(ObjectiveC)
    @objc(URIWithHost:transport:)
    #endif
    public class func uri(host: String, transport: Transport) -> URI {
        return URI(host: host, transport: transport)
    }

    public override func isEqual(_ object: Any?) -> Bool {
        guard let uri = object as? URI else { return false }
        return isEqual(to: uri)
    }

    public override var hash: Int {
        var hasher = Hasher()
        hasher.combine(user)
        hasher.combine(address)
        hasher.combine(displayName)
        hasher.combine(transport)
        return hasher.finalize()
    }
}

public extension URI {
    #if canImport(ObjectiveC)
    @objc(initWithString:)
    #endif
    convenience init?(_ string: String) {
        if let regex = try? NSRegularExpression(pattern: pattern),
            let match = regex.firstMatch(in: string, range: NSRange(string.startIndex..<string.endIndex, in: string)) {
            let host = substring(for: match.range(at: 4), in: string)
            if substring(for: match.range(at: 2), in: string).lowercased() == "sip" {
                self.init(
                    user: substring(for: match.range(at: 3), in: string),
                    host: host,
                    displayName: substring(for: match.range(at: 1), in: string)
                )
            } else {
                self.init(user: host, host: "", displayName: substring(for: match.range(at: 1), in: string))
            }
        } else {
            return nil
        }
    }
}

extension URI {
    private func isEqual(to uri: URI) -> Bool {
        return user == uri.user && address == uri.address && displayName == uri.displayName && transport == uri.transport
    }
}

private func substring(for range: NSRange, in string: String) -> String {
    return Range(range, in: string).map { String(string[$0]) } ?? ""
}

private let pattern = #"""
(?x)                     # Free-spacing mode.
^
  "?(.*?)"?              # Optional full name with optional quotes.
  \s?
  <?
    (?i)(sip|tel)(?-i):  # Case-insensitive scheme.
    (?:(.+)@)?([^>]+)    # Optional user and non-optional host excluding the > character.
  >?
$
"""#
