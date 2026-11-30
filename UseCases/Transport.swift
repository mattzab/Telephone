//
//  Transport.swift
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

#if canImport(ObjectiveC)
@objc
#endif
public enum Transport: Int, Sendable {
    #if canImport(ObjectiveC)
    @objc(TransportUDP)
    #endif
    case udp
    #if canImport(ObjectiveC)
    @objc(TransportTCP)
    #endif
    case tcp
    #if canImport(ObjectiveC)
    @objc(TransportTLS)
    #endif
    case tls

    var stringValue: String {
        switch self {
        case .udp:
            return "udp"
        case .tcp:
            return "tcp"
        case .tls:
            return "tls"
        }
    }
}
