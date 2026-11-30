//
//  SIPURIParser.swift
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

/// Turns what the user typed into a SIP URI and parses remote party strings reported by PJSIP.
public enum SIPURIParser {
    /// Returns a dialable `sip:` URI string.
    ///
    /// - `sip:alice@example.com` and `sips:` URIs are used as is.
    /// - `alice@example.com` gets the `sip:` scheme.
    /// - `alice` or `+1 (555) 123-4567` are put into `domain`.
    public static func destinationURI(
        _ input: String, domain: String, transport: AccountConfiguration.TransportKind = .udp
    ) -> String? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if s.hasPrefix("<") && s.hasSuffix(">") { s = String(s.dropFirst().dropLast()) }
        let lower = s.lowercased()
        if lower.hasPrefix("sip:") || lower.hasPrefix("sips:") {
            return s.count > 4 ? s : nil
        }
        if lower.hasPrefix("tel:") {
            s = String(s.dropFirst(4))
        }
        let suffix = transport == .udp ? "" : ";transport=\(transport.rawValue)"
        if s.contains("@") {
            return s.contains(" ") ? nil : "sip:\(s)\(suffix)"
        }
        let phone = s.filter { !" -().".contains($0) }
        let user = (phone as NSString).isTelephoneNumber ? phone : s
        guard !user.contains(" ") else { return nil }
        if domain.isEmpty {
            // Treat a bare host or IP address as a direct call.
            return user.contains(".") || user.contains(":") ? "sip:\(user)" : nil
        }
        return "sip:\(user)@\(domain)\(suffix)"
    }

    /// Parses `"Name" <sip:user@host;params>` into a URI, dropping URI parameters.
    public static func uri(from string: String) -> URI {
        var s = string.trimmingCharacters(in: .whitespacesAndNewlines)
        // Drop URI parameters and headers inside the angle brackets or at the end.
        if let open = s.firstIndex(of: "<"), let close = s[open...].firstIndex(of: ">") {
            var inner = String(s[s.index(after: open)..<close])
            if let semicolon = inner.firstIndex(of: ";") { inner = String(inner[..<semicolon]) }
            if let question = inner.firstIndex(of: "?") { inner = String(inner[..<question]) }
            s = String(s[..<open]) + "<" + inner + ">"
        } else {
            if let semicolon = s.firstIndex(of: ";") { s = String(s[..<semicolon]) }
        }
        if s.lowercased().hasPrefix("sips:") { s = "sip:" + s.dropFirst(5) }
        if let uri = URI(s.replacingOccurrences(of: "<sips:", with: "<sip:")) {
            return URI(
                user: uri.user,
                address: ServiceAddress(uri.host),
                displayName: uri.displayName.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
            )
        }
        return URI(user: string, host: "", displayName: "")
    }
}

public extension URI {
    /// Name to show in the UI: display name, else user, else host.
    var displayString: String {
        if !displayName.isEmpty { return displayName }
        if !user.isEmpty { return user }
        return host
    }

    /// `user@host` without scheme and parameters.
    var addressString: String {
        if host.isEmpty { return user }
        return user.isEmpty ? address.stringValue : "\(user)@\(address.stringValue)"
    }
}
