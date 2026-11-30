//
//  SIPUserAgent.swift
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

import CTelephoneSIP
import Domain
import Foundation
import UseCases

public struct SIPUserAgentConfiguration: Sendable {
    public var port: UInt32 = 0
    public var maxCalls: Int = 4
    public var logFile: String?
    public var logLevel: UInt32 = 3
    public var consoleLogLevel: UInt32 = 0
    public var stunServer: String?
    public var outboundProxy: String?
    public var usesICE = false
    public var detectsVoiceActivity = false
    public var usesNullAudio = false
    public var loopbackOnly = false
    public var enablesTCPAndTLS = true
    public var playsTones = true

    public init() {}
}

public struct SIPError: Error, CustomStringConvertible, Sendable {
    public let status: Int32
    public let message: String

    init(_ status: Int32, _ context: String) {
        var buffer = [CChar](repeating: 0, count: 256)
        tsip_error_string(status, &buffer, buffer.count)
        self.status = status
        self.message = "\(context): \(String(cString: buffer)) (\(status))"
    }

    public init(message: String) {
        self.status = -1
        self.message = message
    }

    public var description: String { message }
}

@inline(__always)
func check(_ status: Int32, _ context: String) throws {
    if status != TSIP_SUCCESS {
        throw SIPError(status, context)
    }
}

/// The Linux SIP user agent. It plays the role of AKSIPUserAgent on macOS and implements the `UserAgent` protocol the
/// use cases depend on. PJSUA is a process-wide singleton, so is this class.
///
/// All public members must be used on the main (UI) thread. PJSIP events are delivered there via `MainThread`.
public final class SIPUserAgent: @unchecked Sendable {
    public static let shared = SIPUserAgent()

    public var configuration = SIPUserAgentConfiguration()
    public private(set) var isStarted = false
    public private(set) var accounts: [SIPAccount] = []
    public private(set) var calls: [SIPCall] = []
    public var maxCalls: Int {
        get { configuration.maxCalls }
        set { configuration.maxCalls = newValue }
    }

    /// Called when a new incoming call arrives.
    public var onIncomingCall: ((SIPCall) -> Void)?
    /// Called when a call ends, after its final state change.
    public var onCallEnd: ((SIPCall) -> Void)?
    public weak var eventTarget: UserAgentEventTarget?

    private var callsByIdentifier: [Int32: SIPCall] = [:]
    private var accountsByIdentifier: [Int32: SIPAccount] = [:]

    private init() {}

    public func startAgent() throws {
        guard !isStarted else { return }
        var config = tsip_config()
        tsip_config_default(&config)
        config.port = configuration.port
        config.max_calls = UInt32(max(1, configuration.maxCalls))
        config.log_level = configuration.logLevel
        config.console_log_level = configuration.consoleLogLevel
        config.use_ice = configuration.usesICE ? 1 : 0
        config.detect_voice_activity = configuration.detectsVoiceActivity ? 1 : 0
        config.null_audio = configuration.usesNullAudio ? 1 : 0
        config.loopback_only = configuration.loopbackOnly ? 1 : 0
        config.enable_tcp_tls = configuration.enablesTCPAndTLS ? 1 : 0
        config.play_tones = configuration.playsTones ? 1 : 0

        var callbacks = tsip_callbacks()
        callbacks.context = Unmanaged.passUnretained(self).toOpaque()
        callbacks.on_registration_state = { _, account, code, reason, expires in
            let text = reason.map { String(cString: $0) } ?? ""
            MainThread.async { SIPUserAgent.shared.registrationDidChange(account: account, code: code, text: text, expires: expires) }
        }
        callbacks.on_incoming_call = { _, account, call, remote in
            let remoteInfo = remote.map { String(cString: $0) } ?? ""
            MainThread.async { SIPUserAgent.shared.didReceiveCall(call, account: account, remoteInfo: remoteInfo) }
        }
        callbacks.on_call_state = { _, call, state, code, text in
            let statusText = text.map { String(cString: $0) } ?? ""
            MainThread.async { SIPUserAgent.shared.callStateDidChange(call, state: state, code: code, text: statusText) }
        }
        callbacks.on_call_media_state = { _, call, media in
            MainThread.async { SIPUserAgent.shared.callMediaDidChange(call, status: media) }
        }

        let status: Int32 = withOptionalCString(configuration.logFile) { log in
            withOptionalCString(configuration.stunServer) { stun in
                withOptionalCString(configuration.outboundProxy) { proxy in
                    config.log_file = log
                    config.stun_server = stun
                    config.outbound_proxy = proxy
                    return tsip_start(&config, &callbacks)
                }
            }
        }
        try check(status, "Could not start SIP user agent")
        isStarted = true
        eventTarget?.didFinishStarting(self)
    }

    public func stop() {
        guard isStarted else { return }
        tsip_stop()
        isStarted = false
        accounts.removeAll()
        accountsByIdentifier.removeAll()
        calls.removeAll()
        callsByIdentifier.removeAll()
        eventTarget?.didFinishStopping(self)
    }

    public var localPort: UInt32 { tsip_local_port() }

    // MARK: Accounts

    @discardableResult
    public func add(_ configuration: AccountConfiguration) throws -> SIPAccount {
        guard isStarted else { throw SIPError(message: "SIP user agent is not started") }
        guard configuration.isValid else { throw SIPError(message: "Account SIP address must look like user@domain") }
        var config = tsip_account_config()
        tsip_account_config_default(&config)
        config.transport = Int32(configuration.transport.transport.rawValue)
        config.reregistration_time = UInt32(max(0, configuration.reregistrationTime))
        config.register_with_registrar = configuration.registers ? 1 : 0
        var identifier: Int32 = TSIP_INVALID_ID
        let status: Int32 = withCStrings([
            configuration.fullName, configuration.user, configuration.domain, configuration.registrar,
            configuration.username, configuration.password, configuration.proxy,
        ]) { p in
            config.display_name = p[0]
            config.user = p[1]
            config.domain = p[2]
            config.registrar = p[3]
            config.username = p[4]
            config.password = p[5]
            config.proxy = p[6]
            return tsip_account_add(&config, &identifier)
        }
        try check(status, "Could not add account \(configuration.sipAddress)")
        let account = SIPAccount(identifier: identifier, configuration: configuration, agent: self)
        accounts.append(account)
        accountsByIdentifier[identifier] = account
        return account
    }

    /// Adds an account that is not registered anywhere and makes direct IP calls (sip:user@host:port).
    @discardableResult
    public func addLocalAccount() throws -> SIPAccount {
        guard isStarted else { throw SIPError(message: "SIP user agent is not started") }
        var identifier: Int32 = TSIP_INVALID_ID
        try check(tsip_account_add_local(&identifier), "Could not add local account")
        let config = AccountConfiguration(
            uuid: "local", fullName: "", sipAddress: "local@127.0.0.1", registers: false
        )
        let account = SIPAccount(identifier: identifier, configuration: config, agent: self, isLocal: true)
        accounts.append(account)
        accountsByIdentifier[identifier] = account
        return account
    }

    public func remove(_ account: SIPAccount) {
        for call in calls where call.sipAccount === account {
            call.hangUp()
        }
        _ = tsip_account_remove(account.identifier)
        accounts.removeAll { $0 === account }
        accountsByIdentifier[account.identifier] = nil
    }

    // MARK: Calls

    func makeCall(from account: SIPAccount, to destination: String) throws -> SIPCall {
        guard isStarted else { throw SIPError(message: "SIP user agent is not started") }
        var identifier: Int32 = TSIP_INVALID_ID
        try check(tsip_call_make(account.identifier, destination, &identifier), "Could not call \(destination)")
        let call = SIPCall(
            identifier: identifier, account: account, remote: SIPURIParser.uri(from: destination), isIncoming: false
        )
        register(call)
        eventTarget?.didMakeCall(self)
        return call
    }

    public func hangUpAllCalls() {
        tsip_call_hangup_all()
    }

    public var hasActiveCalls: Bool { !calls.isEmpty }

    private func register(_ call: SIPCall) {
        callsByIdentifier[call.identifier] = call
        calls.append(call)
    }

    // MARK: Events

    private func registrationDidChange(account identifier: Int32, code: Int32, text: String, expires: Int32) {
        accountsByIdentifier[identifier]?.registrationDidChange(code: Int(code), text: text, expires: Int(expires))
    }

    private func didReceiveCall(_ identifier: Int32, account: Int32, remoteInfo: String) {
        guard let account = accountsByIdentifier[account] ?? accounts.first else {
            _ = tsip_call_hangup(identifier)
            return
        }
        let call = SIPCall(
            identifier: identifier, account: account, remote: SIPURIParser.uri(from: remoteInfo), isIncoming: true
        )
        register(call)
        eventTarget?.didReceiveCall(self)
        onIncomingCall?(call)
    }

    private func callStateDidChange(_ identifier: Int32, state: Int32, code: Int32, text: String) {
        guard let call = callsByIdentifier[identifier] else { return }
        call.stateDidChange(SIPCall.State(rawValue: state) ?? .null, code: Int(code), text: text)
        if call.state == .disconnected {
            callsByIdentifier[identifier] = nil
            calls.removeAll { $0 === call }
            onCallEnd?(call)
        }
    }

    private func callMediaDidChange(_ identifier: Int32, status: Int32) {
        callsByIdentifier[identifier]?.mediaDidChange(SIPCall.MediaStatus(rawValue: status) ?? .none)
    }

    // MARK: Audio devices

    public struct AudioDevice: Equatable, Sendable {
        public let identifier: Int
        public let name: String
        public let driver: String
        public let inputs: Int
        public let outputs: Int
    }

    public func rawAudioDevices() -> [AudioDevice] {
        guard isStarted else { return [] }
        var result: [AudioDevice] = []
        for index in 0..<tsip_audio_device_count() {
            var device = tsip_audio_device()
            guard tsip_audio_device_get(index, &device) == TSIP_SUCCESS else { continue }
            let name = withUnsafeBytes(of: &device.name) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            let driver = withUnsafeBytes(of: &device.driver) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            result.append(
                AudioDevice(
                    identifier: Int(device.identifier), name: name, driver: driver,
                    inputs: Int(device.inputs), outputs: Int(device.outputs)
                )
            )
        }
        return result
    }

    public func useNullAudioDevice() throws {
        try check(tsip_audio_set_null_device(), "Could not select the null sound device")
    }
}

extension SIPUserAgent: UserAgent {
    public func start() {
        do {
            try startAgent()
        } catch {
            print("\(error)")
        }
    }

    public func audioDevices() throws -> [UserAgentAudioDevice] {
        return rawAudioDevices().map {
            SimpleUserAgentAudioDevice(identifier: $0.identifier, name: $0.name, inputs: $0.inputs, outputs: $0.outputs)
        }
    }

    public func updateAudioDevices() {
        guard isStarted else { return }
        _ = tsip_audio_device_refresh()
    }

    public func selectSoundIODeviceIDs(input: Int, output: Int) throws {
        guard isStarted else { throw SIPError(message: "SIP user agent is not started") }
        if configuration.usesNullAudio { return }
        try check(tsip_audio_set_devices(Int32(input), Int32(output)), "Could not select sound devices")
    }
}

// MARK: - C string helpers

func withOptionalCString<R>(_ string: String?, _ body: (UnsafePointer<CChar>?) -> R) -> R {
    guard let string, !string.isEmpty else { return body(nil) }
    return string.withCString { body($0) }
}

func withCStrings<R>(_ strings: [String], _ body: ([UnsafePointer<CChar>?]) -> R) -> R {
    let duplicates = strings.map { $0.isEmpty ? nil : strdup($0) }
    defer { duplicates.forEach { free($0) } }
    return body(duplicates.map { $0.map { UnsafePointer($0) } })
}
