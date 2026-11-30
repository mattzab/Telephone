//
//  MainWindow.swift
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
import UseCases

/// The main window: account/registration status, an address field with a dial pad, and recent calls.
@MainActor
final class MainWindow {
    let window: Widget
    private let controller: TelephoneController
    private let statusDot: Widget
    private let statusLabel: Widget
    private let setUpButton: Widget
    private let destination: Widget
    private let callButton: Widget
    private let errorLabel: Widget
    private let historyList: Widget
    private let emptyHistory: Widget
    private var records: [CallHistoryRecord] = []
    var onCall: ((String) -> Void)?
    var onShowAccount: (() -> Void)?
    var onShowAudio: (() -> Void)?

    init(controller: TelephoneController, application: UnsafeMutablePointer<GtkApplication>) {
        self.controller = controller
        window = TelephoneLinux.window(title: "Telephone", width: 400, height: 720, application: application)
        statusDot = label("●", classes: ["status-dot"])
        statusLabel = label("", classes: ["status-text"], xalign: 0)
        gtk_label_set_ellipsize(gcast(raw(statusLabel)), PANGO_ELLIPSIZE_END)
        setUpButton = gtk_button_new_with_label("Set Up…")!
        destination = entry(placeholder: "SIP address or number")
        callButton = gtk_button_new_with_label("Call")!
        errorLabel = label("", classes: ["error"], xalign: 0)
        gtk_label_set_wrap(gcast(raw(errorLabel)), gTrue)
        historyList = gtk_list_box_new()!
        emptyHistory = label("No recent calls", classes: ["dim-label"])
        build()
    }

    private func build() {
        let accountButton = button("Account") { [weak self] in self?.onShowAccount?() }
        gtk_widget_set_tooltip_text(accountButton, "SIP account settings")
        let audioButton = button("Audio") { [weak self] in self?.onShowAudio?() }
        gtk_widget_set_tooltip_text(audioButton, "Microphone and speaker")
        setTitlebar(window, headerBar(title: "Telephone", start: [accountButton], end: [audioButton]))

        gtk_widget_add_css_class(setUpButton, "flat")
        onSignal(raw(setUpButton), "clicked") { [weak self] in self?.onShowAccount?() }
        let status = hbox(spacing: 8, [statusDot, expand(statusLabel), setUpButton], classes: ["status-bar"])

        gtk_widget_add_css_class(callButton, "suggested-action")
        gtk_widget_add_css_class(callButton, "call")
        onSignal(raw(callButton), "clicked") { [weak self] in self?.callDestination() }
        onSignal(raw(destination), "activate") { [weak self] in self?.callDestination() }
        let dialRow = hbox(spacing: 6, [expand(destination), callButton])

        let keypad = makeKeypad { [weak self] digit in
            guard let self else { return }
            let current = text(of: self.destination)
            setEditableText(self.destination, current + digit)
            gtk_editable_set_position(gcast(raw(self.destination)), -1)
        }
        gtk_widget_add_css_class(keypad, "dialpad")

        let clear = button("Clear", classes: ["flat", "small"]) { [weak self] in self?.controller.clearHistory() }
        let historyHeader = hbox(spacing: 6, [expand(label("Recent Calls", classes: ["heading"], xalign: 0)), clear])

        gtk_list_box_set_selection_mode(gcast(raw(historyList)), GTK_SELECTION_NONE)
        gtk_widget_add_css_class(historyList, "boxed-list")
        onSignal1(raw(historyList), "row-activated") { [weak self] row in
            guard let self, let row else { return }
            let index = Int(gtk_list_box_row_get_index(gcast(row)))
            guard index >= 0 && index < self.records.count else { return }
            self.call(self.records[index])
        }
        let scroller = gtk_scrolled_window_new()!
        gtk_scrolled_window_set_policy(gcast(raw(scroller)), GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC)
        gtk_scrolled_window_set_child(gcast(raw(scroller)), historyList)
        gtk_widget_set_vexpand(scroller, gTrue)
        gtk_scrolled_window_set_min_content_height(gcast(raw(scroller)), 120)

        setMargins(emptyHistory, 18)
        let content = vbox(spacing: 12, [status, dialRow, errorLabel, keypad, historyHeader, emptyHistory, scroller])
        setMargins(content, 16)
        setChild(window, content)
        setVisible(errorLabel, false)
        updateHistory([])
    }

    func present() {
        TelephoneLinux.present(window)
    }

    private func callDestination() {
        let target = text(of: destination).trimmingCharacters(in: .whitespaces)
        guard !target.isEmpty else { return }
        onCall?(target)
    }

    private func call(_ record: CallHistoryRecord) {
        let target = record.uri.host.isEmpty ? record.uri.user : "sip:\(record.uri.addressString)"
        setEditableText(destination, target)
        onCall?(target)
    }

    func showError(_ message: String?) {
        setText(errorLabel, message ?? "")
        setVisible(errorLabel, message != nil)
    }

    func clearDestination() {
        setEditableText(destination, "")
    }

    func setDestination(_ text: String) {
        setEditableText(destination, text)
    }

    // MARK: Account status

    func updateAccountStatus() {
        let (color, text, showSetUp): (String, String, Bool)
        if !controller.agent.isStarted {
            (color, text, showSetUp) = ("#c01c28", "SIP is not running" + (controller.lastError.map { ": \($0)" } ?? ""), false)
        } else if let account = controller.account {
            let address = account.sipAddress
            switch account.registration {
            case .registered:
                (color, text, showSetUp) = ("#2ec27e", "\(address) — Registered", false)
            case .registering:
                (color, text, showSetUp) = ("#e5a50a", "\(address) — Registering…", false)
            case let .failed(code, reason):
                (color, text, showSetUp) = ("#c01c28", "\(address) — \(reason.isEmpty ? "Failed" : reason) (\(code))", false)
            case .unregistered:
                (color, text, showSetUp) = (
                    account.configuration.registers ? "#9a9996" : "#3584e4",
                    account.configuration.registers ? "\(address) — Not registered" : "\(address) — Ready",
                    false
                )
            }
        } else if let config = controller.primaryConfiguration, !config.isEnabled {
            (color, text, showSetUp) = ("#9a9996", "\(config.sipAddress) — Disabled", false)
        } else if let error = controller.lastError {
            (color, text, showSetUp) = ("#c01c28", error, true)
        } else {
            (color, text, showSetUp) = ("#9a9996", "No account — direct IP calls only", true)
        }
        setMarkup(statusDot, "<span foreground=\"\(color)\">●</span>")
        setText(statusLabel, text)
        gtk_widget_set_tooltip_text(statusLabel, text)
        setVisible(setUpButton, showSetUp)
    }

    // MARK: History

    func updateHistory(_ records: [CallHistoryRecord]) {
        self.records = records
        setVisible(emptyHistory, records.isEmpty)
        setVisible(historyList, !records.isEmpty)
        gtk_list_box_remove_all(gcast(raw(historyList)))
        for record in records {
            gtk_list_box_append(gcast(raw(historyList)), row(for: record))
        }
    }

    private func row(for record: CallHistoryRecord) -> Widget {
        let symbol: String
        let symbolClass: String
        if record.isMissed {
            (symbol, symbolClass) = ("↙", "missed")
        } else if record.isIncoming {
            (symbol, symbolClass) = ("↙", "incoming")
        } else {
            (symbol, symbolClass) = ("↗", "outgoing")
        }
        let name = record.uri.displayString.isEmpty ? record.uri.addressString : record.uri.displayString
        let title = label(name, classes: record.isMissed ? ["row-title", "missed"] : ["row-title"], xalign: 0)
        gtk_label_set_ellipsize(gcast(raw(title)), PANGO_ELLIPSIZE_END)
        var details = [record.uri.addressString, relativeDate(record.date)]
        if record.duration > 0 { details.append(formatDuration(record.duration)) }
        if record.isMissed { details.append("Missed") }
        let subtitle = label(details.filter { !$0.isEmpty }.joined(separator: " · "), classes: ["dim-label", "caption"], xalign: 0)
        gtk_label_set_ellipsize(gcast(raw(subtitle)), PANGO_ELLIPSIZE_END)
        let icon = label(symbol, classes: ["direction", symbolClass])
        let text = vbox(spacing: 2, [title, subtitle])
        let callButton = button("Call", classes: ["flat"]) { [weak self] in self?.call(record) }
        gtk_widget_set_valign(callButton, GTK_ALIGN_CENTER)
        let remove = button("✕", classes: ["flat", "dim-label"]) { [weak self] in self?.controller.removeHistoryRecord(record) }
        gtk_widget_set_tooltip_text(remove, "Remove from recent calls")
        gtk_widget_set_valign(remove, GTK_ALIGN_CENTER)
        let row = hbox(spacing: 10, [icon, expand(text), callButton, remove])
        setMargins(row, 8)
        return row
    }
}

private let timeFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateStyle = .none
    formatter.timeStyle = .short
    return formatter
}()

private let dateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateStyle = .short
    formatter.timeStyle = .short
    return formatter
}()

func relativeDate(_ date: Date) -> String {
    if Calendar.current.isDateInToday(date) {
        return timeFormatter.string(from: date)
    }
    if Calendar.current.isDateInYesterday(date) {
        return "Yesterday " + timeFormatter.string(from: date)
    }
    return dateFormatter.string(from: date)
}
