//
//  main.swift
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

struct Options {
    var port: UInt32 = 0
    var nullAudio = false
    var autoAnswerDelay: Double?
    var callOnStart: String?
    var hangUpAfter: Double?
    var logLevel: UInt32 = 4
    var consoleLogLevel: UInt32 = 0

    static func parse(_ arguments: [String]) -> Options {
        var options = Options()
        var iterator = arguments.dropFirst().makeIterator()
        while let argument = iterator.next() {
            switch argument {
            case "--port":
                options.port = iterator.next().flatMap(UInt32.init) ?? 0
            case "--null-audio":
                options.nullAudio = true
            case "--auto-answer":
                options.autoAnswerDelay = 1
            case "--call":
                options.callOnStart = iterator.next()
            case "--hang-up-after":
                options.hangUpAfter = iterator.next().flatMap(Double.init)
            case "--config-dir":
                if let dir = iterator.next() { setenv("TELEPHONE_CONFIG_DIR", dir, 1) }
            case "--log-level":
                options.logLevel = iterator.next().flatMap(UInt32.init) ?? 4
            case "--verbose":
                options.consoleLogLevel = 4
            case "--version":
                print("Telephone for Linux \(telephoneLinuxVersion)")
                exit(0)
            case "-h", "--help":
                print("""
                Usage: telephone [options] [sip:URI | tel:NUMBER]

                  --port N           Local SIP port (default 5060, or the next free port)
                  --null-audio       Do not use sound hardware
                  --config-dir DIR   Keep accounts, settings and history in DIR
                  --call URI         Place a call after starting
                  --auto-answer      Answer incoming calls automatically after one second
                  --hang-up-after S  Hang up outgoing calls S seconds after they are answered
                  --log-level N      PJSIP log file level, 1-6 (default 4: includes SIP messages)
                  --verbose          Also print the PJSIP log, with SIP messages, to stderr
                  --version          Print the version
                """)
                exit(0)
            case let uri where ["sip:", "sips:", "tel:"].contains(where: { uri.lowercased().hasPrefix($0) }):
                options.callOnStart = uri
            default:
                fputs("telephone: ignoring unknown option \(argument)\n", stderr)
            }
        }
        return options
    }
}

@MainActor
final class TelephoneApplication {
    let application: UnsafeMutablePointer<GtkApplication>
    let options: Options
    private var controller: TelephoneController!
    private var mainWindow: MainWindow?
    private var callWindows: [CallWindow] = []
    private var accountWindow: AccountWindow?
    private var audioWindow: AudioWindow?

    init(options: Options) {
        self.options = options
        application = gtk_application_new("com.tlphn.Telephone", G_APPLICATION_NON_UNIQUE)!
        onSignal(raw(application), "activate") { [weak self] in self?.activate() }
        onSignal(raw(application), "shutdown") { [weak self] in self?.controller?.stop() }
    }

    func run() -> Int32 {
        return g_application_run(gcast(raw(application)), 0, nil)
    }

    private func activate() {
        if let mainWindow {
            mainWindow.present()
            return
        }
        installMainLoopIntegration()
        loadCSS(styleSheet)

        var configuration = SIPUserAgentConfiguration()
        configuration.port = options.port
        configuration.usesNullAudio = options.nullAudio
        configuration.logLevel = options.logLevel
        configuration.consoleLogLevel = options.consoleLogLevel
        controller = TelephoneController(paths: .standard(), agentConfiguration: configuration)

        let window = MainWindow(controller: controller, application: application)
        mainWindow = window
        window.onCall = { [weak self] destination in self?.call(destination) }
        window.onShowAccount = { [weak self] in self?.showAccount() }
        window.onShowAudio = { [weak self] in self?.showAudio() }

        controller.onAccountsChange = { [weak self] in self?.mainWindow?.updateAccountStatus() }
        controller.onHistoryChange = { [weak self] records in self?.mainWindow?.updateHistory(records) }
        controller.onIncomingCall = { [weak self] call in self?.showIncoming(call) }

        do {
            try controller.start()
            if controller.agent.localPort > 0 {
                print("Telephone: SIP listening on UDP port \(controller.agent.localPort)")
            }
        } catch {
            window.showError("\(error)")
        }
        window.updateAccountStatus()
        window.present()

        if controller.primaryConfiguration == nil && options.callOnStart == nil {
            after(300) { [weak self] in self?.showAccount() }
        }
        if let destination = options.callOnStart {
            window.setDestination(destination)
            after(500) { [weak self] in self?.call(destination) }
        }
    }

    private func call(_ destination: String) {
        do {
            let call = try controller.makeCall(to: destination)
            mainWindow?.showError(nil)
            mainWindow?.clearDestination()
            showWindow(for: call)
            if let seconds = options.hangUpAfter {
                var scheduled = false
                call.observe { call in
                    guard call.isConnected, !scheduled else { return }
                    scheduled = true
                    after(UInt32(seconds * 1000)) { call.hangUp() }
                }
            }
        } catch {
            mainWindow?.showError("\(error)")
        }
    }

    private func showIncoming(_ call: SIPCall) {
        showWindow(for: call)
        if let delay = options.autoAnswerDelay {
            after(UInt32(delay * 1000)) { call.answer() }
        }
    }

    private func showWindow(for call: SIPCall) {
        let window = CallWindow(call: call, application: application)
        window.onClose = { [weak self] closed in self?.callWindows.removeAll { $0 === closed } }
        callWindows.append(window)
        window.present()
    }

    private func showAccount() {
        if let accountWindow {
            accountWindow.present()
            return
        }
        let window = AccountWindow(controller: controller, parent: mainWindow?.window)
        window.onClose = { [weak self] in
            self?.accountWindow = nil
            self?.mainWindow?.updateAccountStatus()
        }
        accountWindow = window
        window.present()
    }

    private func showAudio() {
        if let audioWindow {
            audioWindow.present()
            return
        }
        let window = AudioWindow(controller: controller, parent: mainWindow?.window)
        window.onClose = { [weak self] in self?.audioWindow = nil }
        audioWindow = window
        window.present()
    }
}

private let styleSheet = """
.status-bar { padding: 8px 10px; border-radius: 10px; background: alpha(currentColor, 0.06); }
.status-dot { font-size: 14px; }
.status-text { font-weight: 600; }
entry { min-height: 38px; font-size: 15px; }
button.call { min-width: 72px; font-weight: bold; }
button.suggested-action.call, button.answer { background: #2ec27e; color: white; }
button.hangup { background: #e01b24; color: white; }
button.call-button { min-height: 44px; font-weight: bold; border-radius: 22px; }
button.call-button.compact { min-height: 32px; min-width: 0; padding: 4px 8px; border-radius: 10px; }
button.key { min-height: 52px; border-radius: 12px; padding: 2px; }
.key-digit { font-size: 20px; font-weight: 600; }
.key-letters { font-size: 9px; letter-spacing: 1px; opacity: 0.6; }
button.circular-toggle:checked { background: #3584e4; color: white; }
.heading { font-weight: bold; }
.caption { font-size: 11px; }
.row-title { font-weight: 600; }
.missed { color: #e01b24; }
.direction { font-size: 16px; min-width: 18px; }
.direction.outgoing { color: #3584e4; }
.direction.incoming { color: #2ec27e; }
.error { color: #e01b24; }
.avatar { font-size: 34px; font-weight: bold; color: white; background: #3584e4; border-radius: 40px;
          min-width: 80px; min-height: 80px; margin-top: 12px; }
.call-name { font-size: 22px; font-weight: bold; }
.call-status { font-size: 15px; opacity: 0.8; }
"""

setlocale(LC_ALL, "")
let options = Options.parse(CommandLine.arguments)
let exitCode = MainActor.assumeIsolated {
    TelephoneApplication(options: options).run()
}
exit(exitCode)
