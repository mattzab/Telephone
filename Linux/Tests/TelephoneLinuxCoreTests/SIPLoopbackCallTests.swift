//
//  SIPLoopbackCallTests.swift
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

@testable import TelephoneLinuxCore
import UseCases
import XCTest

/// End-to-end test of the PJSIP adapter: the user agent calls itself over UDP on the loopback interface with the
/// null sound device, answers, holds, resumes, mutes, sends DTMF, hangs up, and records call history.
@MainActor
final class SIPLoopbackCallTests: XCTestCase {
    private var directory: URL!
    private var controller: TelephoneController!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        MainThread.executor = { work in DispatchQueue.main.async(execute: work) }
        var config = SIPUserAgentConfiguration()
        config.port = 25060
        config.usesNullAudio = true
        config.loopbackOnly = true
        config.enablesTCPAndTLS = false
        config.playsTones = false
        controller = TelephoneController(
            paths: ApplicationPaths(configDirectory: directory, dataDirectory: directory.appendingPathComponent("data")),
            agentConfiguration: config
        )
        try controller.start()
    }

    override func tearDown() async throws {
        controller.stop()
        try? FileManager.default.removeItem(at: directory)
    }

    private func spin(until condition: () -> Bool, timeout: TimeInterval = 10, _ message: String) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertTrue(condition(), message)
    }

    func testCallsItselfAndControlsTheCall() throws {
        XCTAssertTrue(controller.agent.isStarted)
        let port = controller.agent.localPort
        XCTAssertGreaterThan(port, 0)

        var incoming: SIPCall?
        controller.onIncomingCall = { call in incoming = call }
        var historyUpdates: [[CallHistoryRecord]] = []
        controller.onHistoryChange = { historyUpdates.append($0) }

        let outgoing = try controller.makeCall(to: "sip:bob@127.0.0.1:\(port)")
        XCTAssertFalse(outgoing.isIncoming)

        spin(until: { incoming != nil }, "Receives the incoming call")
        guard let incoming else { return }
        XCTAssertTrue(incoming.isIncoming)
        spin(until: { incoming.isRinging && outgoing.statusText == "Ringing…" }, "Outgoing side hears 180 Ringing")

        incoming.answer()
        spin(until: { outgoing.isConnected && incoming.isConnected }, "Both sides are connected")
        spin(until: { outgoing.mediaStatus == .active && incoming.mediaStatus == .active }, "Media is active")

        outgoing.hold()
        spin(until: { outgoing.isOnLocalHold && incoming.isOnRemoteHold }, "Hold is signalled to the remote side")
        XCTAssertEqual(outgoing.statusText, "On hold")
        outgoing.unhold()
        spin(until: { outgoing.mediaStatus == .active && incoming.mediaStatus == .active }, "Call resumes")

        outgoing.setMuted(true)
        XCTAssertTrue(outgoing.isMuted)
        outgoing.setMuted(false)
        XCTAssertFalse(outgoing.isMuted)
        outgoing.sendDTMF("123#")

        RunLoop.main.run(until: Date().addingTimeInterval(1.1))
        XCTAssertGreaterThanOrEqual(outgoing.connectedDuration, 1)

        outgoing.hangUp()
        spin(until: { outgoing.state == .disconnected && incoming.state == .disconnected }, "Both sides hang up")
        XCTAssertFalse(controller.agent.hasActiveCalls)
        XCTAssertFalse(incoming.isMissed)

        spin(until: { (historyUpdates.last?.count ?? 0) == 2 }, "Records both calls in call history")
        let records = controller.historyRecords
        XCTAssertEqual(Set(records.map(\.isIncoming)), [true, false])
        XCTAssertTrue(records.allSatisfy { $0.uri.user == "bob" || $0.uri.host == "127.0.0.1" })

        let files = try FileManager.default.contentsOfDirectory(atPath: controller.paths.callHistoriesDirectory.path)
        XCTAssertEqual(files, ["local.plist"])
    }

    func testDecliningAnIncomingCallMarksItMissed() throws {
        let port = controller.agent.localPort
        var incoming: SIPCall?
        controller.onIncomingCall = { incoming = $0 }

        let outgoing = try controller.makeCall(to: "sip:carol@127.0.0.1:\(port)")
        spin(until: { incoming?.isRinging == true }, "Incoming call rings")
        incoming?.hangUp()

        spin(until: { outgoing.state == .disconnected }, "Caller sees the call end")
        XCTAssertEqual(incoming?.isMissed, true)
        XCTAssertNotEqual(outgoing.lastStatusCode / 100, 2)
        XCTAssertNotEqual(outgoing.statusText, "Call ended")
    }

    func testUserAgentReportsAudioDevicesAndAcceptsNullDevice() throws {
        XCTAssertNoThrow(try controller.agent.audioDevices())
        XCTAssertNoThrow(try controller.agent.useNullAudioDevice())
        XCTAssertNoThrow(try controller.soundSelection())
    }
}
