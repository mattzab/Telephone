//
//  AccountConfigurationTests.swift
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
import XCTest

final class AccountConfigurationTests: XCTestCase {
    func testSplitsSIPAddress() {
        let config = AccountConfiguration(sipAddress: "sip:alice@example.com")
        XCTAssertEqual(config.user, "alice")
        XCTAssertEqual(config.domain, "example.com")
        XCTAssertTrue(config.isValid)
    }

    func testInvalidWithoutDomain() {
        XCTAssertFalse(AccountConfiguration(sipAddress: "alice").isValid)
        XCTAssertFalse(AccountConfiguration(sipAddress: "").isValid)
    }

    func testStoreRoundTripsAndRestrictsPermissions() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("accounts.json")
        let store = AccountConfigurationStore(url: url)
        let accounts = [AccountConfiguration(fullName: "Alice", sipAddress: "alice@example.com", password: "secret", transport: .tls)]

        try store.save(accounts)

        XCTAssertEqual(store.load(), accounts)
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
    }
}

@MainActor
final class FileKeyValueSettingsTests: XCTestCase {
    func testPersistsValues() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let settings = FileKeyValueSettings(url: url)
        settings["SoundInput"] = "default"
        settings.set(true, forKey: "Flag")
        settings.set(42, forKey: "Number")
        settings.set(["a", "b"], forKey: "List")

        let reloaded = FileKeyValueSettings(url: url)

        XCTAssertEqual(reloaded["SoundInput"], "default")
        XCTAssertTrue(reloaded.bool(forKey: "Flag"))
        XCTAssertEqual(reloaded.integer(forKey: "Number"), 42)
        XCTAssertEqual(reloaded.array(forKey: "List") as? [String], ["a", "b"])
        XCTAssertFalse(reloaded.exists(forKey: "Missing"))
    }

    func testFallsBackToRegisteredDefaults() {
        let settings = FileKeyValueSettings(url: FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).json"))
        settings.register(defaults: ["Length": 7])
        XCTAssertEqual(settings.integer(forKey: "Length"), 7)
        XCTAssertTrue(settings.exists(forKey: "Length"))
    }
}
