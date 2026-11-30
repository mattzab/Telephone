//
//  SIPCall.swift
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
import Foundation
import UseCases

/// A PJSUA call. Counterpart of AKSIPCall.
public final class SIPCall: @unchecked Sendable {
    public enum State: Int32, Sendable {
        case null = 0, calling, incoming, early, connecting, confirmed, disconnected
    }

    public enum MediaStatus: Int32, Sendable {
        case none = 0, active, localHold, remoteHold, error
    }

    public let identifier: Int32
    public let sipAccount: SIPAccount
    public let remote: URI
    public let date: Date
    public let isIncoming: Bool
    public private(set) var state: State
    public private(set) var mediaStatus: MediaStatus = .none
    public private(set) var lastStatusCode = 0
    public private(set) var lastStatusText = ""
    public private(set) var isMuted = false
    public private(set) var connectedDate: Date?
    public private(set) var endDate: Date?

    private var observers: [UUID: (SIPCall) -> Void] = [:]

    init(identifier: Int32, account: SIPAccount, remote: URI, isIncoming: Bool, date: Date = Date()) {
        self.identifier = identifier
        self.sipAccount = account
        self.remote = remote
        self.isIncoming = isIncoming
        self.date = date
        state = isIncoming ? .incoming : .calling
    }

    @discardableResult
    public func observe(_ block: @escaping (SIPCall) -> Void) -> UUID {
        let token = UUID()
        observers[token] = block
        return token
    }

    public func removeObserver(_ token: UUID) {
        observers[token] = nil
    }

    private func notify() {
        observers.values.forEach { $0(self) }
    }

    public var isActive: Bool { state != .disconnected && state != .null }
    public var isConnected: Bool { state == .confirmed }
    public var isOnLocalHold: Bool { mediaStatus == .localHold }
    public var isOnRemoteHold: Bool { mediaStatus == .remoteHold }
    public var isRinging: Bool { isIncoming && (state == .incoming || state == .early) }

    /// Seconds since the call was answered.
    public var connectedDuration: Int {
        guard let connectedDate else { return 0 }
        return max(0, Int((endDate ?? Date()).timeIntervalSince(connectedDate)))
    }

    // MARK: Actions

    /// Why the last answer or hang-up attempt failed, shown in the call window instead of the status.
    public private(set) var failureText: String?

    public func answer() {
        guard isRinging else { return }
        let status = tsip_call_answer(identifier, 200)
        if status != TSIP_SUCCESS {
            fail(SIPError(status, "Could not answer"))
        }
    }

    public func hangUp() {
        guard isActive else { return }
        report(tsip_call_hangup(identifier), "hang up")
    }

    public func hold() {
        guard isConnected, !isOnLocalHold else { return }
        report(tsip_call_hold(identifier), "hold")
    }

    public func unhold() {
        guard isConnected, isOnLocalHold else { return }
        report(tsip_call_unhold(identifier), "resume")
    }

    public func toggleHold() {
        isOnLocalHold ? unhold() : hold()
    }

    public func setMuted(_ muted: Bool) {
        guard isActive else { return }
        if tsip_call_set_muted(identifier, muted ? 1 : 0) == TSIP_SUCCESS {
            isMuted = muted
            notify()
        }
    }

    public func toggleMute() {
        setMuted(!isMuted)
    }

    public func sendDTMF(_ digits: String) {
        guard isConnected else { return }
        report(tsip_call_send_dtmf(identifier, digits), "send DTMF")
    }

    private func report(_ status: Int32, _ action: String) {
        if status != TSIP_SUCCESS {
            fail(SIPError(status, "Could not \(action)"))
        }
    }

    private func fail(_ error: SIPError) {
        tsip_log(1, error.message)
        FileHandle.standardError.write(Data("Telephone: \(error.message)\n".utf8))
        failureText = error.message
        notify()
    }

    // MARK: Events

    func stateDidChange(_ state: State, code: Int, text: String) {
        self.state = state
        lastStatusCode = code
        lastStatusText = text
        if state == .confirmed && connectedDate == nil {
            connectedDate = Date()
        }
        if state == .disconnected && endDate == nil {
            endDate = Date()
        }
        notify()
    }

    func mediaDidChange(_ status: MediaStatus) {
        mediaStatus = status
        notify()
    }

    /// A short status line for the call window.
    public var statusText: String {
        if let failureText, state != .disconnected, state != .confirmed {
            return failureText
        }
        switch state {
        case .null, .calling:
            return "Calling…"
        case .incoming:
            return "Incoming call"
        case .early:
            return isIncoming ? "Incoming call" : (lastStatusCode == 180 || lastStatusCode == 183 ? "Ringing…" : "Calling…")
        case .connecting:
            return "Connecting…"
        case .confirmed:
            if isOnLocalHold { return "On hold" }
            if isOnRemoteHold { return "On remote hold" }
            return formatDuration(connectedDuration)
        case .disconnected:
            if connectedDate != nil || lastStatusCode / 100 == 2 || lastStatusCode == 0 {
                return "Call ended"
            }
            return lastStatusText.isEmpty ? "Call failed" : "\(lastStatusText) (\(lastStatusCode))"
        }
    }
}

extension SIPCall: Call {
    public var account: Account { sipAccount }
    public var duration: Int { connectedDuration }
    public var isMissed: Bool { isIncoming && connectedDate == nil }
}

public func formatDuration(_ seconds: Int) -> String {
    let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
}
