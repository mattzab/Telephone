//
//  CallWindow.swift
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

/// Window for one call, the Linux counterpart of the macOS call window: shows the remote party and call state and
/// offers answer, hang up, mute, hold and a DTMF keypad.
@MainActor
final class CallWindow {
    let call: SIPCall
    let window: Widget
    private let nameLabel: Widget
    private let addressLabel: Widget
    private let statusLabel: Widget
    private var answerButton: Widget!
    private var hangUpButton: Widget!
    private var muteButton: Widget!
    private var holdButton: Widget!
    private var keypadButton: Widget!
    private var keypad: Widget!
    private var observer: UUID?
    private var isUpdatingToggles = false
    private var isClosed = false
    var onClose: ((CallWindow) -> Void)?

    init(call: SIPCall, application: UnsafeMutablePointer<GtkApplication>?) {
        self.call = call
        window = TelephoneLinux.window(
            title: call.isIncoming ? "Incoming Call" : "Call", width: 320, height: 440, application: nil
        )
        if let application {
            gtk_window_set_application(gcast(raw(window)), application)
        }
        nameLabel = label(call.remote.displayString, classes: ["call-name"])
        gtk_label_set_ellipsize(gcast(raw(nameLabel)), PANGO_ELLIPSIZE_END)
        addressLabel = label(call.remote.addressString, classes: ["dim-label"])
        gtk_label_set_selectable(gcast(raw(addressLabel)), gTrue)
        statusLabel = label("", classes: ["call-status"])
        build()
        observer = call.observe { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        every(500) { [weak self] in
            guard let self, !self.isClosed else { return false }
            self.update()
            return self.call.isActive
        }
        update()
    }

    private func build() {
        let avatar = label(String(call.remote.displayString.prefix(1)).uppercased(), classes: ["avatar"])
        gtk_widget_set_halign(avatar, GTK_ALIGN_CENTER)

        answerButton = button("Answer", classes: ["call-button", "answer"]) { [weak self] in self?.call.answer() }
        hangUpButton = button(call.isIncoming ? "Decline" : "Hang Up", classes: ["call-button", "hangup"]) { [weak self] in
            self?.call.hangUp()
        }
        muteButton = toggleButton("Mute", classes: ["circular-toggle"]) { [weak self] active in
            guard let self, !self.isUpdatingToggles else { return }
            self.call.setMuted(active)
        }
        holdButton = toggleButton("Hold", classes: ["circular-toggle"]) { [weak self] active in
            guard let self, !self.isUpdatingToggles else { return }
            active ? self.call.hold() : self.call.unhold()
        }
        keypadButton = toggleButton("Keypad", classes: ["circular-toggle"]) { [weak self] active in
            guard let self else { return }
            setVisible(self.keypad, active)
        }
        let controls = hbox(spacing: 8, [muteButton, holdButton, keypadButton])
        gtk_widget_set_halign(controls, GTK_ALIGN_CENTER)

        keypad = makeKeypad { [weak self] digit in self?.call.sendDTMF(digit) }
        setVisible(keypad, false)

        let actions = hbox(spacing: 12, [expand(answerButton), expand(hangUpButton)], classes: [])
        gtk_box_set_homogeneous(gcast(raw(actions)), gTrue)

        let spacer = expand(vbox(), horizontal: true, vertical: true)
        let content = vbox(spacing: 10, [avatar, nameLabel, addressLabel, statusLabel, controls, keypad, spacer, actions])
        setMargins(content, 18)
        setChild(window, content)

        onBoolSignal(raw(window), "close-request") { [weak self] in
            guard let self else { return false }
            self.call.hangUp()
            self.closed()
            return false
        }
    }

    func present() {
        TelephoneLinux.present(window)
    }

    private func update() {
        guard !isClosed else { return }
        setText(statusLabel, call.statusText)
        setVisible(answerButton, call.isRinging)
        gtk_button_set_label(gcast(raw(hangUpButton)), call.isRinging ? "Decline" : "Hang Up")
        let connected = call.isConnected
        setSensitive(muteButton, call.isActive)
        setSensitive(holdButton, connected)
        setSensitive(keypadButton, connected)
        setSensitive(hangUpButton, call.isActive)
        isUpdatingToggles = true
        setActive(muteButton, call.isMuted)
        setActive(holdButton, call.isOnLocalHold)
        isUpdatingToggles = false
        if call.state == .disconnected {
            setVisible(keypad, false)
            setSensitive(keypadButton, false)
            after(2500) { [weak self] in self?.close() }
        }
    }

    func close() {
        guard !isClosed else { return }
        closed()
        destroyWindow(window)
    }

    private func closed() {
        guard !isClosed else { return }
        isClosed = true
        if let observer { call.removeObserver(observer) }
        onClose?(self)
    }
}

/// A 4×3 telephone keypad.
@MainActor
func makeKeypad(_ action: @escaping (String) -> Void) -> Widget {
    let keys: [(String, String)] = [
        ("1", ""), ("2", "ABC"), ("3", "DEF"),
        ("4", "GHI"), ("5", "JKL"), ("6", "MNO"),
        ("7", "PQRS"), ("8", "TUV"), ("9", "WXYZ"),
        ("*", ""), ("0", "+"), ("#", ""),
    ]
    let keypad = grid(rowSpacing: 6, columnSpacing: 6)
    gtk_grid_set_column_homogeneous(gcast(raw(keypad)), gTrue)
    gtk_grid_set_row_homogeneous(gcast(raw(keypad)), gTrue)
    for (index, key) in keys.enumerated() {
        let content = vbox(spacing: 0, [
            label(key.0, classes: ["key-digit"]),
            label(key.1.isEmpty ? " " : key.1, classes: ["key-letters"]),
        ])
        let keyButton = gtk_button_new()!
        gtk_button_set_child(gcast(raw(keyButton)), content)
        gtk_widget_add_css_class(keyButton, "key")
        onSignal(raw(keyButton), "clicked") { action(key.0) }
        attach(keypad, expand(keyButton), column: Int32(index % 3), row: Int32(index / 3))
    }
    return keypad
}
