//
//  ApplicationPaths.swift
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

/// XDG locations for configuration and data. `TELEPHONE_CONFIG_DIR` overrides both (handy for tests and for running
/// several instances side by side).
public struct ApplicationPaths: Sendable {
    public let configDirectory: URL
    public let dataDirectory: URL

    public init(configDirectory: URL, dataDirectory: URL) {
        self.configDirectory = configDirectory
        self.dataDirectory = dataDirectory
    }

    public static func standard(environment: [String: String] = ProcessInfo.processInfo.environment) -> ApplicationPaths {
        if let override = environment["TELEPHONE_CONFIG_DIR"], !override.isEmpty {
            let url = URL(fileURLWithPath: override, isDirectory: true)
            return ApplicationPaths(configDirectory: url, dataDirectory: url.appendingPathComponent("data", isDirectory: true))
        }
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        let config = environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
            ?? home.appendingPathComponent(".config", isDirectory: true)
        let data = environment["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
            ?? home.appendingPathComponent(".local/share", isDirectory: true)
        return ApplicationPaths(
            configDirectory: config.appendingPathComponent("telephone", isDirectory: true),
            dataDirectory: data.appendingPathComponent("telephone", isDirectory: true)
        )
    }

    public var accountsFile: URL { configDirectory.appendingPathComponent("accounts.json") }
    public var settingsFile: URL { configDirectory.appendingPathComponent("settings.json") }
    public var logFile: URL { dataDirectory.appendingPathComponent("telephone.log") }
    public var callHistoriesDirectory: URL { dataDirectory.appendingPathComponent("CallHistories", isDirectory: true) }

    public func createDirectories() throws {
        let manager = FileManager.default
        for url in [configDirectory, dataDirectory, callHistoriesDirectory] {
            try manager.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
    }
}
