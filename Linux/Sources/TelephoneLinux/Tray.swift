//
//  Tray.swift
//  Telephone
//
//  This program is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//

import CTelephoneTray
import Foundation

/// The tray icon (StatusNotifierItem). `isAvailable` is true once a tray host has accepted the icon; until then,
/// or on desktops without a tray, closing the main window quits as usual.
@MainActor
final class Tray {
    enum Event { case activate, show, toggleOnline, toggleAutostart, quit }

    var onEvent: ((Event) -> Void)?
    var onAvailabilityChange: ((Bool) -> Void)?
    private(set) var isAvailable = false

    func start() {
        let resources = Tray.iconResources()
        let context = Unmanaged.passUnretained(self).toOpaque()
        let started = withOptionalCString(resources.themePath) { themePath in
            withOptionalCString(resources.file) { file in
                "com.tlphn.Telephone".withCString { id in
                    "Telephone".withCString { title in
                        Tray.iconName.withCString { iconName in
                        var config = ttray_config(
                            id: id, title: title, icon_name: iconName, icon_theme_path: themePath, icon_file: file,
                            on_event: { event, data in
                                let tray = Unmanaged<Tray>.fromOpaque(data!).takeUnretainedValue()
                                MainActor.assumeIsolated { tray.handle(Int(event)) }
                            },
                            on_host: { available, data in
                                let tray = Unmanaged<Tray>.fromOpaque(data!).takeUnretainedValue()
                                MainActor.assumeIsolated {
                                    tray.isAvailable = available
                                    tray.onAvailabilityChange?(available)
                                }
                            },
                            user_data: context
                        )
                        return ttray_start(&config)
                        }
                    }
                }
            }
        }
        if !started { fputs("Telephone: no D-Bus session bus; running without a tray icon\n", stderr) }
    }

    func update(status: String, showsOnlineItem: Bool, isOnline: Bool, autostart: Bool) {
        ttray_set_state(status, showsOnlineItem, isOnline, autostart)
    }

    func stop() {
        ttray_stop()
        isAvailable = false
    }

    private func handle(_ event: Int) {
        switch event {
        case Int(TTRAY_ACTIVATE.rawValue): onEvent?(.activate)
        case Int(TTRAY_ITEM_SHOW.rawValue): onEvent?(.show)
        case Int(TTRAY_ITEM_ONLINE.rawValue): onEvent?(.toggleOnline)
        case Int(TTRAY_ITEM_AUTOSTART.rawValue): onEvent?(.toggleAutostart)
        case Int(TTRAY_ITEM_QUIT.rawValue): onEvent?(.quit)
        default: break
        }
    }

    /// Tray icon: a white handset on a green disc, readable on light and dark panels.
    static let iconName = "com.tlphn.Telephone-tray"

    /// Where the tray icon lives: next to the executable (installed and AppImage layouts) or in the source tree.
    /// The themed name is for hosts that look icons up (with IconThemePath); the PNG is sent as IconPixmap for
    /// hosts that don't.
    static func iconResources() -> (themePath: String?, file: String?) {
        let exe = URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath()
        let prefix = exe.deletingLastPathComponent().deletingLastPathComponent()
        var candidates = [prefix.appendingPathComponent("share/icons")]
        if let appDir = ProcessInfo.processInfo.environment["APPDIR"] {
            candidates.insert(URL(fileURLWithPath: appDir).appendingPathComponent("usr/share/icons"), at: 0)
        }
        let png = "hicolor/64x64/apps/\(iconName).png"
        for icons in candidates where FileManager.default.fileExists(atPath: icons.appendingPathComponent(png).path) {
            return (icons.path, icons.appendingPathComponent(png).path)
        }
        // Development build (.build/.../telephone): use Linux/Resources/tray-icons from the source tree.
        var dir = exe.deletingLastPathComponent()
        for _ in 0..<8 {
            let file = dir.appendingPathComponent("Linux/Resources/tray-icons/\(iconName)-64.png")
            if FileManager.default.fileExists(atPath: file.path) { return (nil, file.path) }
            dir = dir.deletingLastPathComponent()
        }
        return (nil, nil)
    }
}

private func withOptionalCString<R>(_ string: String?, _ body: (UnsafePointer<CChar>?) -> R) -> R {
    guard let string else { return body(nil) }
    return string.withCString { body($0) }
}

/// "Start at Login": an XDG autostart entry that launches Telephone in the tray.
enum Autostart {
    static var file: URL {
        let env = ProcessInfo.processInfo.environment
        if let dir = env["TELEPHONE_AUTOSTART_DIR"], !dir.isEmpty {
            return URL(fileURLWithPath: dir).appendingPathComponent("com.tlphn.Telephone.desktop")
        }
        let config = env["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
        return config.appendingPathComponent("autostart/com.tlphn.Telephone.desktop")
    }

    static var isEnabled: Bool { FileManager.default.fileExists(atPath: file.path) }

    /// The command to put in the entry: the installer's launcher next to the AppImage (it handles missing FUSE),
    /// else the AppImage itself when running from one, else this executable.
    static var executable: String {
        if let appImage = ProcessInfo.processInfo.environment["APPIMAGE"], !appImage.isEmpty {
            let launcher = URL(fileURLWithPath: appImage).deletingLastPathComponent().appendingPathComponent("telephone")
            if FileManager.default.isExecutableFile(atPath: launcher.path) { return launcher.path }
            return appImage
        }
        return URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath().path
    }

    static func setEnabled(_ enabled: Bool) throws {
        if !enabled {
            if isEnabled { try FileManager.default.removeItem(at: file) }
            return
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let quoted = "\"" + executable.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        let entry = """
        [Desktop Entry]
        Type=Application
        Name=Telephone
        Comment=SIP softphone, started in the system tray
        Exec=\(quoted) --hidden
        Icon=com.tlphn.Telephone
        Terminal=false
        X-GNOME-Autostart-enabled=true
        X-GNOME-Autostart-Delay=5

        """
        try entry.write(to: file, atomically: true, encoding: .utf8)
    }
}
