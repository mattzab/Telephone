//
//  FileKeyValueSettings.swift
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

/// A `KeyValueSettings` stored in a JSON file. It plays the role `UserDefaults` plays on macOS.
@MainActor
public final class FileKeyValueSettings {
    private let url: URL
    private var values: [String: Any]
    private var defaults: [String: Any] = [:]

    public init(url: URL) {
        self.url = url
        if let data = try? Data(contentsOf: url),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            values = object
        } else {
            values = [:]
        }
    }

    private func value(forKey key: String) -> Any? {
        return values[key] ?? defaults[key]
    }

    private func store(_ value: Any?, forKey key: String) {
        values[key] = value
        save()
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: url, options: .atomic)
        } catch {
            print("Could not save settings: \(error)")
        }
    }
}

extension FileKeyValueSettings: KeyValueSettings {
    public subscript(key: String) -> String? {
        get { string(forKey: key) }
        set { store(newValue, forKey: key) }
    }

    public func string(forKey key: String) -> String? {
        return value(forKey: key) as? String
    }

    public func set(_ value: Bool, forKey key: String) {
        store(value, forKey: key)
    }

    public func bool(forKey key: String) -> Bool {
        switch value(forKey: key) {
        case let b as Bool: return b
        case let n as NSNumber: return n.boolValue
        case let s as String: return s == "1" || s.lowercased() == "true" || s.lowercased() == "yes"
        default: return false
        }
    }

    public func set(_ value: Int, forKey key: String) {
        store(value, forKey: key)
    }

    public func integer(forKey key: String) -> Int {
        switch value(forKey: key) {
        case let i as Int: return i
        case let n as NSNumber: return n.intValue
        case let s as String: return Int(s) ?? 0
        default: return 0
        }
    }

    public func set(_ array: [Any], forKey key: String) {
        store(array, forKey: key)
    }

    public func array(forKey key: String) -> [Any]? {
        return value(forKey: key) as? [Any]
    }

    public func exists(forKey key: String) -> Bool {
        return value(forKey: key) != nil
    }

    public func register(defaults: [String: Any]) {
        self.defaults.merge(defaults) { _, new in new }
    }
}
