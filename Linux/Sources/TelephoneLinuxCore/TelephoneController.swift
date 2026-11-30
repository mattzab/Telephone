//
//  TelephoneController.swift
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

import Domain
import Foundation
import UseCases

/// Application model shared by the GTK front end and the integration tests. It owns the SIP user agent, the account
/// configuration, call history and sound device selection, and wires them to the use cases from UseCases.
@MainActor
public final class TelephoneController {
    public let paths: ApplicationPaths
    public let agent: SIPUserAgent
    public let settings: FileKeyValueSettings
    private let accountStore: AccountConfigurationStore

    public private(set) var accountConfigurations: [AccountConfiguration]
    public private(set) var lastError: String?

    public var onAccountsChange: (() -> Void)?
    public var onIncomingCall: ((SIPCall) -> Void)?
    public var onCallEnd: ((SIPCall) -> Void)?
    public var onHistoryChange: (([CallHistoryRecord]) -> Void)?

    /// Most recent first.
    public private(set) var historyRecords: [CallHistoryRecord] = []
    private var histories: [String: CallHistory] = [:]

    public init(paths: ApplicationPaths = .standard(), agentConfiguration: SIPUserAgentConfiguration = SIPUserAgentConfiguration()) {
        self.paths = paths
        self.agent = SIPUserAgent.shared
        agent.configuration = agentConfiguration
        settings = FileKeyValueSettings(url: paths.settingsFile)
        accountStore = AccountConfigurationStore(url: paths.accountsFile)
        accountConfigurations = accountStore.load()
    }

    // MARK: Lifecycle

    public func start() throws {
        try? paths.createDirectories()
        if agent.configuration.logFile == nil {
            agent.configuration.logFile = paths.logFile.path
        }
        try agent.startAgent()
        agent.onIncomingCall = { [weak self] call in self?.onIncomingCall?(call) }
        agent.onCallEnd = { [weak self] call in self?.callDidEnd(call) }
        selectSoundIO()
        for configuration in accountConfigurations where configuration.isEnabled {
            addToAgent(configuration)
        }
        loadHistory()
    }

    public func stop() {
        agent.hangUpAllCalls()
        agent.stop()
    }

    // MARK: Accounts

    public var account: SIPAccount? { agent.accounts.first { !$0.isLocal } }

    public var primaryConfiguration: AccountConfiguration? { accountConfigurations.first }

    /// Saves the account, replacing the one with the same UUID, and re-registers it.
    public func save(_ configuration: AccountConfiguration) throws {
        guard configuration.isValid else { throw SIPError(message: "Enter a SIP address like alice@example.com") }
        if let existing = agent.accounts.first(where: { $0.configuration.uuid == configuration.uuid }) {
            agent.remove(existing)
        }
        if let index = accountConfigurations.firstIndex(where: { $0.uuid == configuration.uuid }) {
            accountConfigurations[index] = configuration
        } else {
            accountConfigurations.append(configuration)
        }
        try accountStore.save(accountConfigurations)
        if configuration.isEnabled {
            addToAgent(configuration)
        }
        loadHistory()
        onAccountsChange?()
    }

    public func removeAccount(uuid: String) throws {
        if let existing = agent.accounts.first(where: { $0.configuration.uuid == uuid }) {
            agent.remove(existing)
        }
        accountConfigurations.removeAll { $0.uuid == uuid }
        try accountStore.save(accountConfigurations)
        onAccountsChange?()
    }

    private func addToAgent(_ configuration: AccountConfiguration) {
        do {
            let account = try agent.add(configuration)
            account.onRegistrationChange = { [weak self] _ in self?.onAccountsChange?() }
            lastError = nil
        } catch {
            lastError = "\(error)"
            print("\(error)")
        }
    }

    /// Account used for outgoing calls: the configured account, or a local account for direct IP calls.
    public func callingAccount() throws -> SIPAccount {
        if let account { return account }
        if let local = agent.accounts.first(where: \.isLocal) { return local }
        return try agent.addLocalAccount()
    }

    @discardableResult
    public func makeCall(to destination: String) throws -> SIPCall {
        return try callingAccount().makeCall(to: destination)
    }

    // MARK: Call history

    private var historyUUID: String { account?.uuid ?? primaryConfiguration?.uuid ?? "local" }

    private func history(for uuid: String) -> CallHistory {
        if let history = histories[uuid] { return history }
        let storage = FilePropertyListStorage(url: paths.callHistoriesDirectory.appendingPathComponent("\(uuid).plist"))
        let history = CallHistoryActor.assumeIsolatedOrSync {
            ReversedCallHistory(origin: PersistentCallHistory(origin: TruncatingCallHistory(limit: 100), storage: storage))
        }
        histories[uuid] = history
        return history
    }

    private func loadHistory() {
        let history = history(for: historyUUID)
        let deliver = self.deliver
        Task { @CallHistoryActor in
            let records = history.allRecords
            deliver(records)
        }
    }

    private var deliver: @Sendable ([CallHistoryRecord]) -> Void {
        let controller = WeakReference(self)
        return { records in
            MainThread.async {
                MainActor.assumeIsolated { controller.value?.updateHistory(records) }
            }
        }
    }

    private func updateHistory(_ records: [CallHistoryRecord]) {
        historyRecords = records
        onHistoryChange?(records)
    }

    private func callDidEnd(_ call: SIPCall) {
        let history = history(for: call.sipAccount.isLocal ? "local" : call.sipAccount.uuid)
        let record = CallHistoryRecord(call: call)
        let isCurrent = (call.sipAccount.isLocal ? "local" : call.sipAccount.uuid) == historyUUID
        let deliver = self.deliver
        Task { @CallHistoryActor in
            history.add(record)
            let records = history.allRecords
            if isCurrent {
                deliver(records)
            }
        }
        onCallEnd?(call)
    }

    public func removeHistoryRecord(_ record: CallHistoryRecord) {
        let history = history(for: historyUUID)
        let deliver = self.deliver
        Task { @CallHistoryActor in
            history.remove(record)
            let records = history.allRecords
            deliver(records)
        }
    }

    public func clearHistory() {
        let history = history(for: historyUUID)
        let deliver = self.deliver
        Task { @CallHistoryActor in
            history.removeAll()
            deliver([])
        }
    }

    // MARK: Sound IO

    public struct SoundSelection {
        public let devices: SystemAudioDevices
        public let soundIO: SystemDefaultingSoundIO
    }

    private final class SoundIOOutput: SettingsSoundIOLoadUseCaseOutput {
        var selection: SoundSelection?
        func update(soundIO: SystemDefaultingSoundIO, devices: SystemAudioDevices) {
            selection = SoundSelection(devices: devices, soundIO: soundIO)
        }
    }

    /// Devices and the saved selection (`.systemDefault` when nothing is saved).
    public func soundSelection() throws -> SoundSelection {
        agent.updateAudioDevices()
        let output = SoundIOOutput()
        try SettingsSoundIOLoadUseCase(
            factory: PJSIPSystemAudioDevicesFactory(agent: agent), settings: settings, output: output
        ).execute()
        return output.selection!
    }

    public func saveSoundIO(_ soundIO: SystemDefaultingSoundIO) {
        SettingsSoundIOSaveUseCase(soundIO: soundIO, settings: settings).execute()
        selectSoundIO()
    }

    /// Applies the saved (or preferred) devices to the user agent.
    public func selectSoundIO() {
        guard !agent.configuration.usesNullAudio else { return }
        let devicesFactory = PJSIPSystemAudioDevicesFactory(agent: agent)
        do {
            guard try !devicesFactory.make().all.isEmpty else { return }
            try UserAgentSoundIOSelectionUseCase(
                devicesFactory: devicesFactory,
                soundIOFactory: PreferredSoundIOFactory(
                    devicesFactory: devicesFactory,
                    defaultIOFactory: PJSIPDefaultSoundIOFactory(agent: agent),
                    settings: settings
                ),
                agent: agent
            ).execute()
        } catch {
            print("Could not select sound devices: \(error)")
        }
    }
}

private final class WeakReference<T: AnyObject>: @unchecked Sendable {
    weak var value: T?
    init(_ value: T) { self.value = value }
}

extension CallHistoryActor {
    /// Runs `body` isolated to the call history actor from synchronous code. Construction of call histories does
    /// not suspend, so blocking on a semaphore here is short and cannot deadlock with the main thread.
    static func assumeIsolatedOrSync<T>(_ body: @escaping @CallHistoryActor @Sendable () -> T) -> T {
        let semaphore = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: T?
        Task.detached { @CallHistoryActor in
            result = body()
            semaphore.signal()
        }
        semaphore.wait()
        return result!
    }
}
