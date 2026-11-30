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
    private var avatar: Widget!
    private var controls: Widget!
    private var content: Widget!
    /// Widgets hidden in the compact layout.
    private var fullOnly: [Widget] = []
    private(set) var isCompact = false
    private var lastSize: (Int32, Int32) = (0, 0)
    private var observer: UUID?
    private var isUpdatingToggles = false
    private var isClosed = false
    private var isClosing = false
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
        avatar = label(String(call.remote.displayString.prefix(1)).uppercased(), classes: ["avatar"])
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
            setVisible(self.keypad, active && !self.isCompact)
        }
        controls = hbox(spacing: 8, [muteButton, holdButton, keypadButton])
        gtk_widget_set_halign(controls, GTK_ALIGN_CENTER)

        keypad = makeKeypad { [weak self] digit in self?.call.sendDTMF(digit) }
        setVisible(keypad, false)

        let actions = hbox(spacing: 12, [expand(answerButton), expand(hangUpButton)], classes: [])
        gtk_box_set_homogeneous(gcast(raw(actions)), gTrue)

        let spacer = expand(vbox(), horizontal: true, vertical: true)
        content = vbox(spacing: 10, [avatar, nameLabel, addressLabel, statusLabel, controls, keypad, spacer, actions])
        setMargins(content, 18)
        fullOnly = [avatar, nameLabel, addressLabel, statusLabel, controls]

        // The scrolled window (with external scrolling policies, so no scroll bars) lets the window shrink below the
        // full layout's minimum size; the layout then switches to compact (see `updateLayout`).
        let scroller = gtk_scrolled_window_new()!
        gtk_scrolled_window_set_policy(gcast(raw(scroller)), GTK_POLICY_EXTERNAL, GTK_POLICY_EXTERNAL)
        gtk_scrolled_window_set_propagate_natural_width(gcast(raw(scroller)), gTrue)
        gtk_scrolled_window_set_propagate_natural_height(gcast(raw(scroller)), gTrue)
        gtk_scrolled_window_set_child(gcast(raw(scroller)), content)
        setChild(window, scroller)
        gtk_widget_set_size_request(window, CallWindow.minimumWidth, CallWindow.minimumHeight)
        onSignal1(raw(window), "notify::default-width") { [weak self] _ in self?.updateLayout() }
        onSignal1(raw(window), "notify::default-height") { [weak self] _ in self?.updateLayout() }
        every(150) { [weak self] in
            guard let self, !self.isClosed else { return false }
            self.updateLayout()
            return true
        }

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

    // MARK: Compact layout

    /// Smallest window size: room for just the Hang Up (or Answer/Decline) button.
    static let minimumWidth: Int32 = 120
    static let minimumHeight: Int32 = 56
    /// Below either of these the window switches to the compact, button-only layout.
    static let compactWidth: Int32 = 250
    static let compactHeight: Int32 = 330

    private var currentSize: (Int32, Int32) {
        var width: Int32 = 0, height: Int32 = 0
        gtk_window_get_default_size(gcast(raw(window)), &width, &height)
        let allocatedWidth = gtk_widget_get_width(window), allocatedHeight = gtk_widget_get_height(window)
        return (allocatedWidth > 0 ? allocatedWidth : width, allocatedHeight > 0 ? allocatedHeight : height)
    }

    private func updateLayout() {
        let size = currentSize
        guard size != lastSize else { return }
        lastSize = size
        let compact = size.0 < CallWindow.compactWidth || size.1 < CallWindow.compactHeight
        setCompact(compact)
        // Drop the avatar first when the window is short but not yet compact.
        if !compact { setVisible(avatar, size.1 >= 400) }
    }

    func setCompact(_ compact: Bool) {
        guard compact != isCompact else { return }
        isCompact = compact
        fullOnly.forEach { setVisible($0, !compact) }
        setVisible(keypad, !compact && isActive(keypadButton) && call.isConnected)
        setMargins(content, compact ? 4 : 18)
        gtk_box_set_spacing(gcast(raw(content)), compact ? 0 : 10)
        for button in [answerButton!, hangUpButton!] {
            gtk_widget_set_vexpand(button, compact ? gTrue : gFalse)
            if compact {
                gtk_widget_add_css_class(button, "compact")
            } else {
                gtk_widget_remove_css_class(button, "compact")
            }
        }
        updateTitle()
    }

    /// In the compact layout the remote party and call status move to the title bar.
    private func updateTitle() {
        let base = call.isIncoming ? "Incoming Call" : "Call"
        let title = isCompact ? "\(call.remote.displayString) — \(call.statusText)" : base
        gtk_window_set_title(gcast(raw(window)), title)
    }

    private func update() {
        guard !isClosed else { return }
        setText(statusLabel, call.statusText)
        if isCompact { updateTitle() }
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
            guard !isClosing else { return }
            isClosing = true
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
