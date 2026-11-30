//
//  AccountWindow.swift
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

import CGtk
import Foundation
import TelephoneLinuxCore

/// SIP account setup: registrar, user name, password, transport and so on.
@MainActor
final class AccountWindow {
    let window: Widget
    private let controller: TelephoneController
    private var configuration: AccountConfiguration
    private let fullName: Widget
    private let sipAddress: Widget
    private let password: Widget
    private let username: Widget
    private let registrar: Widget
    private let proxy: Widget
    private let transport: Widget
    private let registers: Widget
    private let enabled: Widget
    private let errorLabel: Widget
    var onClose: (() -> Void)?

    init(controller: TelephoneController, parent: Widget?) {
        self.controller = controller
        configuration = controller.primaryConfiguration ?? AccountConfiguration()
        window = TelephoneLinux.window(title: "SIP Account", width: 440, height: 0)
        if let parent {
            gtk_window_set_transient_for(gcast(raw(window)), gcast(raw(parent)))
        }
        gtk_window_set_modal(gcast(raw(window)), gTrue)

        fullName = entry(placeholder: "Jane Appleseed", text: configuration.fullName)
        sipAddress = entry(placeholder: "jane@sip.example.com", text: configuration.sipAddress)
        password = passwordEntry(text: configuration.password)
        username = entry(placeholder: "Same as user part of SIP address", text: configuration.username)
        registrar = entry(placeholder: "Same as domain of SIP address", text: configuration.registrar)
        proxy = entry(placeholder: "Optional, defaults to registrar", text: configuration.proxy)
        let kinds = AccountConfiguration.TransportKind.allCases
        transport = dropDown(kinds.map { $0.rawValue.uppercased() }, selected: kinds.firstIndex(of: configuration.transport) ?? 0)
        registers = checkButton("Register with registrar", active: configuration.registers)
        enabled = checkButton("Use this account", active: configuration.isEnabled)
        errorLabel = label("", classes: ["error"], xalign: 0)
        gtk_label_set_wrap(gcast(raw(errorLabel)), gTrue)
        build()
    }

    private func build() {
        let form = grid(rowSpacing: 8, columnSpacing: 12)
        let rows: [(String, Widget)] = [
            ("Full Name", fullName),
            ("SIP Address", sipAddress),
            ("Password", password),
            ("User Name", username),
            ("Registrar", registrar),
            ("Proxy", proxy),
            ("Transport", transport),
        ]
        for (index, row) in rows.enumerated() {
            attach(form, label(row.0, classes: ["dim-label"], xalign: 1), column: 0, row: Int32(index))
            attach(form, expand(row.1), column: 1, row: Int32(index))
        }
        attach(form, registers, column: 1, row: Int32(rows.count))
        attach(form, enabled, column: 1, row: Int32(rows.count + 1))

        let hint = label(
            "User name and registrar are only needed when they differ from the SIP address.",
            classes: ["dim-label", "caption"], xalign: 0
        )
        gtk_label_set_wrap(gcast(raw(hint)), gTrue)

        let cancel = button("Cancel") { [weak self] in self?.close() }
        let save = button("Save", classes: ["suggested-action"]) { [weak self] in self?.save() }
        let actions = hbox(spacing: 8, [expand(label("")), cancel, save])

        let content = vbox(spacing: 12, [form, hint, errorLabel, actions])
        setMargins(content, 18)
        setChild(window, content)
        for field in [fullName, sipAddress, password, username, registrar, proxy] {
            onSignal(raw(field), "activate") { [weak self] in self?.save() }
        }
        onBoolSignal(raw(window), "close-request") { [weak self] in
            self?.onClose?()
            return false
        }
    }

    func present() {
        TelephoneLinux.present(window)
    }

    private func save() {
        configuration.fullName = text(of: fullName).trimmingCharacters(in: .whitespaces)
        configuration.sipAddress = text(of: sipAddress).trimmingCharacters(in: .whitespaces)
        configuration.password = text(of: password)
        configuration.username = text(of: username).trimmingCharacters(in: .whitespaces)
        configuration.registrar = text(of: registrar).trimmingCharacters(in: .whitespaces)
        configuration.proxy = text(of: proxy).trimmingCharacters(in: .whitespaces)
        configuration.transport = AccountConfiguration.TransportKind.allCases[selectedIndex(transport)]
        configuration.registers = isChecked(registers)
        configuration.isEnabled = isChecked(enabled)
        do {
            try controller.save(configuration)
            close()
        } catch {
            setText(errorLabel, "\(error)")
        }
    }

    private func close() {
        onClose?()
        destroyWindow(window)
    }
}
