//
//  SIPURIParserTests.swift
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

@testable import TelephoneLinuxCore
import UseCases
import XCTest

final class SIPURIParserTests: XCTestCase {
    func testKeepsSIPURI() {
        XCTAssertEqual(SIPURIParser.destinationURI("sip:bob@example.com", domain: "x.org"), "sip:bob@example.com")
        XCTAssertEqual(SIPURIParser.destinationURI("<sips:bob@example.com>", domain: ""), "sips:bob@example.com")
    }

    func testAddsSchemeToAddress() {
        XCTAssertEqual(SIPURIParser.destinationURI(" bob@example.com ", domain: "x.org"), "sip:bob@example.com")
    }

    func testPutsUserIntoAccountDomain() {
        XCTAssertEqual(SIPURIParser.destinationURI("bob", domain: "example.com"), "sip:bob@example.com")
    }

    func testNormalizesTelephoneNumber() {
        XCTAssertEqual(SIPURIParser.destinationURI("+1 (555) 123-4567", domain: "example.com"), "sip:+15551234567@example.com")
        XCTAssertEqual(SIPURIParser.destinationURI("tel:5551234", domain: "example.com"), "sip:5551234@example.com")
    }

    func testAddsTransportParameter() {
        XCTAssertEqual(SIPURIParser.destinationURI("bob", domain: "example.com", transport: .tcp), "sip:bob@example.com;transport=tcp")
    }

    func testDirectIPCallWithoutDomain() {
        XCTAssertEqual(SIPURIParser.destinationURI("192.168.1.10:5070", domain: ""), "sip:192.168.1.10:5070")
        XCTAssertNil(SIPURIParser.destinationURI("bob", domain: ""))
    }

    func testRejectsInvalidInput() {
        XCTAssertNil(SIPURIParser.destinationURI("   ", domain: "example.com"))
        XCTAssertNil(SIPURIParser.destinationURI("bob smith", domain: "example.com"))
    }

    func testParsesRemoteInfoWithDisplayName() {
        let uri = SIPURIParser.uri(from: "\"Bob Smith\" <sip:bob@example.com:5070;transport=udp>")
        XCTAssertEqual(uri.displayName, "Bob Smith")
        XCTAssertEqual(uri.user, "bob")
        XCTAssertEqual(uri.host, "example.com")
        XCTAssertEqual(uri.port, "5070")
        XCTAssertEqual(uri.displayString, "Bob Smith")
        XCTAssertEqual(uri.addressString, "bob@example.com:5070")
    }

    func testParsesBareURI() {
        let uri = SIPURIParser.uri(from: "sip:alice@127.0.0.1;ob")
        XCTAssertEqual(uri.user, "alice")
        XCTAssertEqual(uri.host, "127.0.0.1")
        XCTAssertEqual(uri.displayString, "alice")
    }
}
