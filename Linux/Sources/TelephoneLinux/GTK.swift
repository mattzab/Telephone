//
//  GTK.swift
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

// Thin helpers over the GTK 4 C API. GTK casting macros (GTK_WINDOW() etc.) and g_signal_connect() are not
// available to Swift, so these wrap the underlying functions.

typealias Widget = UnsafeMutablePointer<GtkWidget>

let gTrue: gboolean = 1
let gFalse: gboolean = 0

@inline(__always)
func gcast<T>(_ widget: UnsafeMutableRawPointer?) -> UnsafeMutablePointer<T> {
    return widget!.assumingMemoryBound(to: T.self)
}

@inline(__always)
func gcast(_ widget: UnsafeMutableRawPointer?) -> OpaquePointer {
    return OpaquePointer(widget!)
}

@inline(__always)
func raw<T>(_ pointer: UnsafeMutablePointer<T>) -> UnsafeMutableRawPointer {
    return UnsafeMutableRawPointer(pointer)
}

// MARK: - Signals

private final class Handler {
    let action: (UnsafeMutableRawPointer?) -> Void
    init(_ action: @escaping (UnsafeMutableRawPointer?) -> Void) { self.action = action }
}

private final class BoolHandler {
    let action: () -> Bool
    init(_ action: @escaping () -> Bool) { self.action = action }
}

private let releaseHandler: @convention(c) (gpointer?, UnsafeMutablePointer<GClosure>?) -> Void = { data, _ in
    Unmanaged<AnyObject>.fromOpaque(data!).release()
}

/// Connects a signal whose handler takes only the emitting instance (e.g. "clicked", "activate", "toggled").
@discardableResult
func onSignal(_ instance: UnsafeMutableRawPointer, _ signal: String, _ action: @escaping () -> Void) -> gulong {
    let handler = Handler { _ in action() }
    let trampoline: @convention(c) (gpointer?, gpointer?) -> Void = { _, data in
        let handler = Unmanaged<Handler>.fromOpaque(data!).takeUnretainedValue()
        MainActor.assumeIsolated { handler.action(nil) }
    }
    return g_signal_connect_data(
        instance, signal, unsafeBitCast(trampoline, to: GCallback.self),
        Unmanaged.passRetained(handler as AnyObject).toOpaque(), releaseHandler, GConnectFlags(rawValue: 0)
    )
}

/// Connects a signal with one pointer argument after the instance (e.g. "row-activated", "notify::selected").
@discardableResult
func onSignal1(_ instance: UnsafeMutableRawPointer, _ signal: String, _ action: @escaping (UnsafeMutableRawPointer?) -> Void) -> gulong {
    let handler = Handler(action)
    let trampoline: @convention(c) (gpointer?, gpointer?, gpointer?) -> Void = { _, argument, data in
        let handler = Unmanaged<Handler>.fromOpaque(data!).takeUnretainedValue()
        MainActor.assumeIsolated { handler.action(argument) }
    }
    return g_signal_connect_data(
        instance, signal, unsafeBitCast(trampoline, to: GCallback.self),
        Unmanaged.passRetained(handler as AnyObject).toOpaque(), releaseHandler, GConnectFlags(rawValue: 0)
    )
}

/// Connects a signal whose handler returns a gboolean (e.g. "close-request"; return true to stop the default).
@discardableResult
func onBoolSignal(_ instance: UnsafeMutableRawPointer, _ signal: String, _ action: @escaping () -> Bool) -> gulong {
    let handler = BoolHandler(action)
    let trampoline: @convention(c) (gpointer?, gpointer?) -> gboolean = { _, data in
        let handler = Unmanaged<BoolHandler>.fromOpaque(data!).takeUnretainedValue()
        return MainActor.assumeIsolated { handler.action() } ? gTrue : gFalse
    }
    return g_signal_connect_data(
        instance, signal, unsafeBitCast(trampoline, to: GCallback.self),
        Unmanaged.passRetained(handler as AnyObject).toOpaque(), releaseHandler, GConnectFlags(rawValue: 0)
    )
}

// MARK: - Main loop

private final class Work {
    let action: () -> Bool
    init(_ action: @escaping () -> Bool) { self.action = action }
}

private let releaseWork: @convention(c) (gpointer?) -> Void = { data in
    Unmanaged<Work>.fromOpaque(data!).release()
}

/// Runs `action` on the GLib main loop. Safe to call from any thread.
func idle(_ action: @escaping () -> Void) {
    let work = Work { action(); return false }
    g_idle_add_full(
        0, { data in
            let work = Unmanaged<Work>.fromOpaque(data!).takeUnretainedValue()
            return work.action() ? gTrue : gFalse
        }, Unmanaged.passRetained(work).toOpaque(), releaseWork
    )
}

/// Calls `action` every `milliseconds` while it returns true.
@discardableResult
func every(_ milliseconds: UInt32, _ action: @escaping () -> Bool) -> guint {
    let work = Work(action)
    return g_timeout_add_full(
        0, milliseconds, { data in
            let work = Unmanaged<Work>.fromOpaque(data!).takeUnretainedValue()
            return MainActor.assumeIsolated { work.action() } ? gTrue : gFalse
        }, Unmanaged.passRetained(work).toOpaque(), releaseWork
    )
}

func after(_ milliseconds: UInt32, _ action: @escaping () -> Void) {
    every(milliseconds) { action(); return false }
}

/// Routes PJSIP events to the GLib main loop and keeps the Foundation main queue/run loop serviced so that
/// MainActor and DispatchQueue.main work keeps flowing while GTK owns the main thread.
func installMainLoopIntegration() {
    MainThread.executor = { work in
        idle { MainActor.assumeIsolated { work() } }
    }
    every(30) {
        _ = RunLoop.main.run(mode: .default, before: Date())
        return true
    }
}

// MARK: - Widgets

func label(_ text: String, classes: [String] = [], xalign: Float = 0.5) -> Widget {
    let widget = gtk_label_new(text)!
    gtk_label_set_xalign(gcast(raw(widget)), xalign)
    classes.forEach { gtk_widget_add_css_class(widget, $0) }
    return widget
}

func setText(_ widget: Widget, _ text: String) {
    gtk_label_set_text(gcast(raw(widget)), text)
}

func setMarkup(_ widget: Widget, _ markup: String) {
    gtk_label_set_markup(gcast(raw(widget)), markup)
}

func escapeMarkup(_ text: String) -> String {
    guard let escaped = g_markup_escape_text(text, -1) else { return text }
    defer { g_free(escaped) }
    return String(cString: escaped)
}

func button(_ title: String, classes: [String] = [], action: @escaping () -> Void) -> Widget {
    let widget = gtk_button_new_with_label(title)!
    classes.forEach { gtk_widget_add_css_class(widget, $0) }
    onSignal(raw(widget), "clicked", action)
    return widget
}

func iconButton(_ icon: String, tooltip: String, action: @escaping () -> Void) -> Widget {
    let widget = gtk_button_new_from_icon_name(icon)!
    gtk_widget_set_tooltip_text(widget, tooltip)
    onSignal(raw(widget), "clicked", action)
    return widget
}

func toggleButton(_ title: String, classes: [String] = [], action: @escaping (Bool) -> Void) -> Widget {
    let widget = gtk_toggle_button_new_with_label(title)!
    classes.forEach { gtk_widget_add_css_class(widget, $0) }
    onSignal(raw(widget), "toggled") {
        action(gtk_toggle_button_get_active(gcast(raw(widget))) != 0)
    }
    return widget
}

func setActive(_ toggle: Widget, _ active: Bool) {
    gtk_toggle_button_set_active(gcast(raw(toggle)), active ? gTrue : gFalse)
}

func isActive(_ toggle: Widget) -> Bool {
    return gtk_toggle_button_get_active(gcast(raw(toggle))) != 0
}

func box(_ orientation: GtkOrientation, spacing: Int32 = 6, _ children: [Widget] = [], classes: [String] = []) -> Widget {
    let widget = gtk_box_new(orientation, spacing)!
    children.forEach { gtk_box_append(gcast(raw(widget)), $0) }
    classes.forEach { gtk_widget_add_css_class(widget, $0) }
    return widget
}

func vbox(spacing: Int32 = 6, _ children: [Widget] = [], classes: [String] = []) -> Widget {
    return box(GTK_ORIENTATION_VERTICAL, spacing: spacing, children, classes: classes)
}

func hbox(spacing: Int32 = 6, _ children: [Widget] = [], classes: [String] = []) -> Widget {
    return box(GTK_ORIENTATION_HORIZONTAL, spacing: spacing, children, classes: classes)
}

func append(_ container: Widget, _ child: Widget) {
    gtk_box_append(gcast(raw(container)), child)
}

func setMargins(_ widget: Widget, _ margin: Int32) {
    gtk_widget_set_margin_top(widget, margin)
    gtk_widget_set_margin_bottom(widget, margin)
    gtk_widget_set_margin_start(widget, margin)
    gtk_widget_set_margin_end(widget, margin)
}

func expand(_ widget: Widget, horizontal: Bool = true, vertical: Bool = false) -> Widget {
    gtk_widget_set_hexpand(widget, horizontal ? gTrue : gFalse)
    gtk_widget_set_vexpand(widget, vertical ? gTrue : gFalse)
    return widget
}

func setVisible(_ widget: Widget, _ visible: Bool) {
    gtk_widget_set_visible(widget, visible ? gTrue : gFalse)
}

func setSensitive(_ widget: Widget, _ sensitive: Bool) {
    gtk_widget_set_sensitive(widget, sensitive ? gTrue : gFalse)
}

func entry(placeholder: String = "", text: String = "") -> Widget {
    let widget = gtk_entry_new()!
    gtk_entry_set_placeholder_text(gcast(raw(widget)), placeholder)
    gtk_editable_set_text(gcast(raw(widget)), text)
    return widget
}

func passwordEntry(text: String = "") -> Widget {
    let widget = gtk_password_entry_new()!
    gtk_password_entry_set_show_peek_icon(gcast(raw(widget)), gTrue)
    gtk_editable_set_text(gcast(raw(widget)), text)
    return widget
}

func text(of editable: Widget) -> String {
    guard let cString = gtk_editable_get_text(gcast(raw(editable))) else { return "" }
    return String(cString: cString)
}

func setEditableText(_ editable: Widget, _ text: String) {
    gtk_editable_set_text(gcast(raw(editable)), text)
}

func checkButton(_ title: String, active: Bool) -> Widget {
    let widget = gtk_check_button_new_with_label(title)!
    gtk_check_button_set_active(gcast(raw(widget)), active ? gTrue : gFalse)
    return widget
}

func isChecked(_ check: Widget) -> Bool {
    return gtk_check_button_get_active(gcast(raw(check))) != 0
}

func dropDown(_ items: [String], selected: Int) -> Widget {
    let cStrings = items.map { strdup($0) } + [nil]
    defer { cStrings.forEach { free($0) } }
    let widget: Widget = cStrings.withUnsafeBufferPointer { buffer in
        buffer.baseAddress!.withMemoryRebound(to: UnsafePointer<CChar>?.self, capacity: buffer.count) {
            gtk_drop_down_new_from_strings($0)
        }
    }
    gtk_drop_down_set_selected(gcast(raw(widget)), guint(max(0, selected)))
    return widget
}

func selectedIndex(_ dropDown: Widget) -> Int {
    return Int(gtk_drop_down_get_selected(gcast(raw(dropDown))))
}

func window(title: String, width: Int32, height: Int32, application: UnsafeMutablePointer<GtkApplication>? = nil) -> Widget {
    let widget = application.map { gtk_application_window_new($0)! } ?? gtk_window_new()!
    gtk_window_set_title(gcast(raw(widget)), title)
    gtk_window_set_default_size(gcast(raw(widget)), width, height)
    return widget
}

func setChild(_ window: Widget, _ child: Widget) {
    gtk_window_set_child(gcast(raw(window)), child)
}

func present(_ window: Widget) {
    gtk_window_present(gcast(raw(window)))
}

func destroyWindow(_ window: Widget) {
    gtk_window_destroy(gcast(raw(window)))
}

func headerBar(title: String? = nil, start: [Widget] = [], end: [Widget] = []) -> Widget {
    let bar = gtk_header_bar_new()!
    if let title {
        gtk_header_bar_set_title_widget(gcast(raw(bar)), label(title, classes: ["title"]))
    }
    start.forEach { gtk_header_bar_pack_start(gcast(raw(bar)), $0) }
    end.forEach { gtk_header_bar_pack_end(gcast(raw(bar)), $0) }
    return bar
}

func setTitlebar(_ window: Widget, _ bar: Widget) {
    gtk_window_set_titlebar(gcast(raw(window)), bar)
}

func grid(rowSpacing: UInt32 = 6, columnSpacing: UInt32 = 6) -> Widget {
    let widget = gtk_grid_new()!
    gtk_grid_set_row_spacing(gcast(raw(widget)), rowSpacing)
    gtk_grid_set_column_spacing(gcast(raw(widget)), columnSpacing)
    return widget
}

func attach(_ grid: Widget, _ child: Widget, column: Int32, row: Int32, width: Int32 = 1, height: Int32 = 1) {
    gtk_grid_attach(gcast(raw(grid)), child, column, row, width, height)
}

func loadCSS(_ css: String) {
    let provider = gtk_css_provider_new()!
    gtk_css_provider_load_from_string(provider, css)
    gtk_style_context_add_provider_for_display(
        gdk_display_get_default(), gcast(raw(provider)), guint(GTK_STYLE_PROVIDER_PRIORITY_APPLICATION)
    )
}
